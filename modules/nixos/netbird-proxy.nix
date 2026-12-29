# NetBird's reverse proxy: the public way in to mal's Caddy (docs/netbird-migration.md,
# Phase 4). It joins the mesh by itself, ends TLS, and applies the country rules and
# logins that mal's netbird-sync writes. Banned addresses never get here: the CrowdSec
# firewall bouncer drops them in the kernel.
#
# It serves every `public` and `sso` record from the start, but sees no traffic until a
# hostname is listed in `homelab.netbirdProxy.moved`.
{ self, ... }:
{
  flake.modules.nixos.netbird-proxy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.homelab.netbirdProxy;
      host = "netbird.${config.homelab.domain}";
      address = "127.0.0.1:8445"; # Pangolin's Gerbil has 8443
      websecure = "127.0.0.1:8447"; # Traefik's own sites, once something has moved
      cert = "netbird-proxy";
    in
    {
      options.homelab.netbirdProxy = {
        hosts = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default =
            let
              hl = self.nixosConfigurations.mal.config.homelab;
            in
            map (r: "${r.subdomain}.${r.domain}") (
              lib.filter (r: lib.elem r.exposure hl.netbird.publicExposures) (lib.attrValues hl.records)
            );
          defaultText = "every public and sso record of mal";
          description = "Hostnames the proxy can serve; each is named in its certificate";
        };
        moved = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "tools.victorbuch.com" ];
          description = "Hostnames whose visitors go to NetBird instead of Pangolin. Remove one to undo.";
        };
      };

      config = {
        assertions = [
          {
            assertion = lib.subtractLists cfg.hosts cfg.moved == [ ];
            message = "homelab.netbirdProxy.moved: not a public or sso record of mal: ${lib.concatStringsSep ", " (lib.subtractLists cfg.hosts cfg.moved)}";
          }
        ];

        sops.secrets."netbird/proxy_token" = { };
        sops.templates."netbird-proxy.env" = {
          content = "NB_PROXY_TOKEN=${config.sops.placeholder."netbird/proxy_token"}";
          restartUnits = [ "netbird-proxy.service" ];
        };
        sops.templates."acme-cloudflare.env".content = "CLOUDFLARE_DNS_API_TOKEN=${
          config.sops.placeholder."cloudflare/api_token"
        }";

        # Every name written out, and no wildcard. Browsers reuse one connection for all
        # names its certificate covers, so with a wildcard a login at netbird.* would
        # arrive here, where nobody knows that name. netbird-server.nix has the other half.
        security.acme = {
          acceptTerms = true;
          defaults.email = "victorbuch@protonmail.com";
          certs.${cert} = {
            domain = lib.head cfg.hosts;
            extraDomainNames = lib.tail cfg.hosts;
            dnsProvider = "cloudflare";
            dnsResolver = "1.1.1.1:53";
            environmentFile = config.sops.templates."acme-cloudflare.env".path;
            group = "netbird-proxy";
          };
        };

        users.groups.netbird-proxy = { };
        users.users.netbird-proxy = {
          isSystemUser = true;
          group = "netbird-proxy";
        };

        systemd.services.netbird-proxy = {
          description = "NetBird reverse proxy";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "netbird-server.service"
            "acme-${cert}.service"
          ];
          environment = {
            NB_PROXY_DOMAIN = host;
            NB_PROXY_MANAGEMENT_ADDRESS = "http://127.0.0.1:8081";
            NB_PROXY_ALLOW_INSECURE = "true"; # that address is this machine
            NB_PROXY_ADDRESS = address;
            NB_PROXY_HEALTH_ADDRESS = "127.0.0.1:8084";
            NB_PROXY_WG_PORT = "51821"; # 51820 is Pangolin's
            # Reread when renewed.
            NB_PROXY_CERTIFICATE_DIRECTORY = "/var/lib/acme/${cert}";
            NB_PROXY_CERTIFICATE_FILE = "fullchain.pem";
            NB_PROXY_CERTIFICATE_KEY_FILE = "key.pem";
            # The visitor's address, handed over by Traefik.
            NB_PROXY_PROXY_PROTOCOL = "true";
            NB_PROXY_TRUSTED_PROXIES = "127.0.0.1/32";
            NB_PROXY_FORWARDED_PROTO = "https";
            # Only finds files with a City name, but reads nothing except the country.
            NB_PROXY_GEO_DATA_DIR = "${pkgs.linkFarm "netbird-geo" {
              "GeoLite2-City_country.mmdb" = pkgs.callPackage ../../packages/geolite2-country { };
            }}";
            # Without both, netbird-server cannot start while mal is unreachable: it asks
            # Pocket-ID for its settings, through this proxy, and waits forever.
            NB_PROXY_MAX_DIAL_TIMEOUT = "5s";
            # WannaShare may take 40 s to read a receipt.
            NB_PROXY_RESPONSE_HEADER_TIMEOUT = "60s";
            # One line per request, for CrowdSec below; there is no smaller level that
            # has them. As text, a line break in a URL would start a line of the
            # visitor's own making, and so get any address banned.
            NB_PROXY_LOG_LEVEL = "debug";
            NB_LOG_FORMAT = "json";
          };
          serviceConfig = {
            ExecStart = "${pkgs.netbird-proxy}/bin/netbird-proxy";
            EnvironmentFile = config.sops.templates."netbird-proxy.env".path;
            User = "netbird-proxy";
            Group = "netbird-proxy";
            StateDirectory = "netbird-proxy";
            StateDirectoryMode = "0700";
            WorkingDirectory = "/var/lib/netbird-proxy";
            Restart = "always";
            RestartSec = 5;
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
          };
        };

        networking.firewall.allowedUDPPorts = [ 51821 ]; # a direct path to mal

        # Scans of moved sites, seen here instead of in Traefik's log.
        services.crowdsec.settings = {
          acquisitions = [
            {
              source = "journalctl";
              journalctl_filter = [
                "--all" # else a line with an odd character in its URL is left out
                "_SYSTEMD_UNIT=netbird-proxy.service"
              ];
              labels.type = "syslog"; # journalctl puts date, host and program first
            }
          ];
          # Same fields as CrowdSec's own parsers for web servers, so its rules apply.
          parsers.s01Parse = [
            {
              name = "serenity/netbird-proxy-logs";
              description = "Requests to NetBird's reverse proxy";
              filter = "evt.Parsed.program == 'netbird-proxy' && UnmarshalJSON(evt.Parsed.message, evt.Unmarshaled, 'netbird') in ['', nil] && evt.Unmarshaled.netbird.msg startsWith 'response: request_id='";
              onsuccess = "next_stage";
              # The path is the visitor's text and may imitate the fields after it. It
              # takes all it can and the end is fixed, so only the real ones are left.
              pattern_syntax.NB_PATH = "(?s:.*)";
              grok = {
                expression = "evt.Unmarshaled.netbird.msg";
                pattern = "^response: request_id=%{NOTSPACE} method=%{NOTSPACE:verb} host=%{NOTSPACE:target_fqdn} path=%{NB_PATH:request} status=%{INT:status} duration=%{INT}ms source=%{IP:remote_addr} origin=%{WORD} service=%{DATA} account=%{NOTSPACE}?$";
              };
              statics = [
                {
                  meta = "service";
                  value = "http";
                }
                {
                  meta = "log_type";
                  value = "http_access-log";
                }
                {
                  target = "evt.StrTime";
                  expression = "evt.Unmarshaled.netbird.time";
                }
              ]
              ++
                lib.mapAttrsToList
                  (meta: field: {
                    inherit meta;
                    expression = "evt.Parsed.${field}";
                  })
                  {
                    source_ip = "remote_addr";
                    http_status = "status";
                    http_path = "request";
                    http_verb = "verb";
                    target_fqdn = "target_fqdn";
                  };
            }
          ];
        };

        # Port 443 gets an entry point of its own that only sorts by name and opens
        # nothing: moved sites go to NetBird, the rest to `websecure`, now behind it.
        # Side by side on one entry point does not work: Traefik prefers any HTTP route
        # for a hostname over a passthrough one, whatever the priority, and Pangolin
        # keeps its routes. Both hops carry the visitor's address in the PROXY protocol.
        services.traefik = lib.mkIf (cfg.moved != [ ]) {
          staticConfigOptions.entryPoints = {
            edge.address = ":443";
            websecure = {
              address = lib.mkForce websecure;
              proxyProtocol.trustedIPs = [ "127.0.0.1/32" ];
            };
          };
          dynamicConfigOptions.tcp = {
            routers = {
              netbird-proxy = {
                entryPoints = [ "edge" ];
                rule = lib.concatMapStringsSep " || " (h: "HostSNI(`${h}`)") cfg.moved;
                service = "netbird-proxy";
                tls.passthrough = true;
              };
              websecure = {
                entryPoints = [ "edge" ];
                rule = "HostSNI(`*`)";
                service = "websecure";
                tls.passthrough = true;
              };
            };
            services =
              lib.mapAttrs
                (_: address: {
                  loadBalancer = {
                    servers = [ { inherit address; } ];
                    serversTransport = "visitor-address";
                  };
                })
                {
                  netbird-proxy = address;
                  inherit websecure;
                };
            serversTransports.visitor-address.proxyProtocol.version = 2;
          };
        };
      };
    };
}
