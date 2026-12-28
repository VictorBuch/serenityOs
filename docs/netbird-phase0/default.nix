# PROTOTYPE, throwaway. Answers T1-T8 of docs/netbird-migration.md with fake
# hosts, a private CA and local DNS. Nothing here is meant for a real host.
{ pkgs, testScript }:
let
  inherit (pkgs) lib;
  d1 = "victorbuch.test";
  d2 = "smoothless.test";
  meshRange = "10.77.0.0/16";

  # Node numbers follow the alphabetical order of the machine names.
  ip = {
    family = "192.168.1.1";
    inet = "192.168.1.2";
    mal = "192.168.1.3";
    malLan = "192.168.2.3";
    nas = "192.168.2.4";
    owner = "192.168.1.5";
    wash = "192.168.1.6";
    website = "203.0.113.80"; # reachable only from mal: proves the exit node
  };

  certs = pkgs.runCommand "test-certs" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out; cd $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Phase0 CA" -keyout ca.key -out ca.crt
    mk() { # name, SANs
      openssl req -newkey rsa:2048 -nodes -subj "/CN=$1" -keyout $1.key -out $1.csr
      openssl x509 -req -in $1.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 \
        -extfile <(echo "subjectAltName=$2") -out $1.crt
    }
    mk one "DNS:*.${d1},DNS:${d1}"
    mk two "DNS:*.${d2},DNS:${d2}"
    mk both "DNS:*.${d1},DNS:${d1},DNS:*.${d2},DNS:${d2}"
    mkdir proxy; cp both.crt proxy/tls.crt; cp both.key proxy/tls.key
    chmod -R a+r .
  '';

  json = pkgs.formats.json { };

  client = {
    environment.etc."resolv.conf".text = lib.mkForce null;
    environment.etc."resolv.conf".source = lib.mkForce "/run/systemd/resolve/stub-resolv.conf";
    services.resolved.settings.Resolve.DNS = ip.inet;
    services.resolved.enable = true;
    services.netbird.clients.nb = {
      port = 51820;
      hardened = false;
      config.ManagementURL = {
        Scheme = "https";
        Host = "netbird.${d1}:443";
      };
    };
  };
in
pkgs.testers.runNixOSTest {
  name = "netbird-phase0";
  skipTypeCheck = true;
  skipLint = true;
  inherit testScript;

  containerDefaults = {
    security.pki.certificateFiles = [ "${certs}/ca.crt" ];
    networking.nameservers = lib.mkDefault [ ip.inet ];
    networking.resolvconf.enable = lib.mkDefault false;
    networking.useDHCP = false;
    networking.useHostResolvConf = false;
    networking.firewall.enable = lib.mkDefault false;
    virtualisation.vlans = lib.mkDefault [ 1 ];
    environment.etc."resolv.conf".text = lib.mkDefault "nameserver ${ip.inet}\n";
    virtualisation.systemd-nspawn.options = [
      "--capability=CAP_NET_ADMIN,CAP_NET_RAW,CAP_SYS_ADMIN"
      "--bind=/dev/net/tun"
    ];
    environment.systemPackages = with pkgs; [
      curl
      jq
      dig
      openssl
      nftables
      iptables
      netcat-openbsd
      wireguard-tools
    ];
  };

  containers = {
    # The public internet: DNS, and a website only mal can route to.
    inet = {
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = ip.website;
          prefixLength = 32;
        }
      ];
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          no-resolv = true;
          no-hosts = true;
          log-queries = true; # shows which machine asked for which name
          address = [
            "/${d1}/${ip.wash}"
            "/${d2}/${ip.wash}"
            "/example/${ip.website}"
          ];
          cname = [
            "validation.${d2},netbird.${d1}"
            "validation.${d1},netbird.${d1}"
          ];
          host-record = [ "netbird.${d1},${ip.wash}" ];
        };
      };
      services.caddy = {
        enable = true;
        virtualHosts."http://${ip.website}".extraConfig = ''respond "website sees {remote_host}"'';
      };
    };

    wash = {
      environment.systemPackages = [ pkgs.netbird-combined ];
      systemd.services.netbird-server = {
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment = {
          NB_SETUP_PAT_ENABLED = "true";
          NB_DISABLE_GEOLOCATION = "true";
          NB_AUTH_SECRET = "phase0-relay-secret";
          NB_STORE_ENCRYPTION_KEY = "MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=";
        };
        serviceConfig = {
          ExecStart = "${pkgs.netbird-combined}/bin/netbird-server --config /etc/netbird/config.yaml";
          StateDirectory = "netbird";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
      environment.etc."netbird/config.yaml".source = json.generate "config.yaml" {
        server = {
          listenAddress = "127.0.0.1:8081";
          exposedAddress = "https://netbird.${d1}:443";
          stunPorts = [ 3478 ];
          metricsPort = 9090;
          healthcheckAddress = "127.0.0.1:9000";
          logLevel = "info";
          logFile = "console";
          dataDir = "/var/lib/netbird/";
          disableAnonymousMetrics = true;
          disableGeoliteUpdate = true;
          auth = {
            issuer = "https://netbird.${d1}/oauth2";
            dashboardRedirectURIs = [ "https://netbird.${d1}/nb-auth" ];
            cliRedirectURIs = [ "http://localhost:53000/" ];
          };
          store.engine = "sqlite";
          reverseProxy.trustedHTTPProxies = [ "127.0.0.1/32" ];
        };
      };

      # Started by the script once a token exists.
      systemd.services.netbird-proxy = {
        environment = {
          NB_PROXY_DOMAIN = "netbird.${d1}";
          NB_PROXY_MANAGEMENT_ADDRESS = "http://127.0.0.1:8081";
          NB_PROXY_ALLOW_INSECURE = "true";
          NB_PROXY_ADDRESS = "127.0.0.1:8443";
          NB_PROXY_CERTIFICATE_DIRECTORY = "${certs}/proxy";
          NB_PROXY_FORWARDED_PROTO = "https";
          NB_PROXY_PROXY_PROTOCOL = "true";
          NB_PROXY_TRUSTED_PROXIES = "127.0.0.1/32";
          NB_PROXY_WG_PORT = "51821";
          NB_PROXY_HEALTH_ADDRESS = "127.0.0.1:8082";
          # Both are needed, or the server cannot start while mal is unreachable.
          NB_PROXY_MAX_DIAL_TIMEOUT = "5s";
          NB_PROXY_RESPONSE_HEADER_TIMEOUT = "30s";
        };
        serviceConfig = {
          EnvironmentFile = "/run/proxy.env";
          ExecStart = "${pkgs.netbird-proxy}/bin/netbird-proxy";
          StateDirectory = "netbird-proxy";
          WorkingDirectory = "/var/lib/netbird-proxy";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };

      services.traefik = {
        enable = true;
        staticConfigOptions.entryPoints.websecure.address = ":443";
        dynamicConfigOptions = {
          tls.certificates = [
            {
              certFile = "${certs}/one.crt";
              keyFile = "${certs}/one.key";
            }
          ];
          http.routers = {
            grpc = {
              entryPoints = [ "websecure" ];
              rule = "Host(`netbird.${d1}`) && (PathPrefix(`/signalexchange.SignalExchange/`) || PathPrefix(`/management.ManagementService/`) || PathPrefix(`/management.ProxyService/`))";
              service = "h2c";
              tls = { };
            };
            http = {
              entryPoints = [ "websecure" ];
              rule = "Host(`netbird.${d1}`)";
              service = "http";
              tls = { };
            };
          };
          http.services = {
            h2c.loadBalancer.servers = [ { url = "h2c://127.0.0.1:8081"; } ];
            http.loadBalancer.servers = [ { url = "http://127.0.0.1:8081"; } ];
          };
          tcp.routers.passthrough = {
            entryPoints = [ "websecure" ];
            rule = "HostSNI(`*`)";
            priority = 1;
            service = "proxy";
            tls.passthrough = true;
          };
          tcp.services.proxy.loadBalancer = {
            servers = [ { address = "127.0.0.1:8443"; } ];
            serversTransport = "pp";
          };
          tcp.serversTransports.pp.proxyProtocol.version = 2;
        };
      };
    };

    mal = {
      virtualisation.vlans = [
        1
        2
      ];
      networking.interfaces.eth1.ipv4.routes = [
        {
          address = "203.0.113.0";
          prefixLength = 24;
          via = ip.inet;
        }
      ];
      networking.interfaces.eth2.ipv4.routes = [
        {
          address = "172.18.0.0";
          prefixLength = 16;
          via = ip.nas;
        }
      ];
      environment.etc."resolv.conf".text = "nameserver 127.0.0.1\n";
      # eth1 stands in for the home router's WAN side: nothing gets in.
      networking.firewall = {
        enable = true;
        allowedTCPPorts = [
          22
          53
          80
          443
        ];
        allowedUDPPorts = [ 53 ];
        extraCommands = "iptables -I nixos-fw 1 -i eth1 -p tcp --syn -j DROP";
      };
      services.openssh.enable = true;
      services.netbird.useRoutingFeatures = "both";
      services.netbird.clients.nb = {
        port = 51820;
        hardened = false;
        config.ManagementURL = {
          Scheme = "https";
          Host = "netbird.${d1}:443";
        };
      };
      # AdGuard's part: wildcard rewrites to mal, except the NetBird server.
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          no-resolv = true;
          no-hosts = true;
          server = [ ip.inet ];
          address = [
            "/${d1}/${ip.malLan}"
            "/netbird.${d1}/${ip.wash}"
            "/${d2}/${ip.malLan}"
          ];
        };
      };
      services.caddy = {
        enable = true;
        enableReload = false;
        globalConfig = ''
          default_sni fallback.${d1}
          servers :8444 {
            trusted_proxies static ${meshRange}
          }
        '';
        virtualHosts =
          lib.genAttrs [ "*.${d1}" "*.${d2}" ] (
            h:
            let
              c = if h == "*.${d1}" then "one" else "two";
            in
            {
              # :8444 is for the proxy alone; only there are forwarded addresses believed.
              serverAliases = [ "${h}:8444" ];
              extraConfig = ''
                tls ${certs}/${c}.crt ${certs}/${c}.key
                @idp host id.${d1}
                handle @idp {
                  header Content-Type application/json
                  respond /.well-known/openid-configuration `{"issuer":"https://id.${d1}","authorization_endpoint":"https://id.${d1}/authorize","token_endpoint":"https://id.${d1}/token","jwks_uri":"https://id.${d1}/jwks","userinfo_endpoint":"https://id.${d1}/userinfo","response_types_supported":["code"],"subject_types_supported":["public"],"id_token_signing_alg_values_supported":["RS256"]}`
                  respond /jwks `{"keys":[]}`
                }
                handle {
                  respond "site=${c} host={host} sni={tls_server_name} peer={remote_host} client={client_ip} xff={header.X-Forwarded-For}
                "
                }
              '';
            }
          )
          // {
            # Without this, a handshake that carries no SNI matches no certificate.
            "https://".serverAliases = [ "https://:8444" ];
            "https://".extraConfig = ''
              tls ${certs}/one.crt ${certs}/one.key
              abort
            '';
          };
      };
    };

    nas = {
      virtualisation.vlans = [ 2 ];
      # Doubles as a Docker container on mal.
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "172.18.0.2";
          prefixLength = 32;
        }
      ];
      services.caddy = {
        enable = true;
        virtualHosts."http://".extraConfig = ''respond "nas sees {remote_host}"'';
      };
    };

    owner = client;
    family = client;
  };
}
