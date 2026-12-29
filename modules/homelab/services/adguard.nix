{
  flake.modules.nixos.homelab =
    {
      pkgs,
      lib,
      options,
      config,
      ...
    }:
    let
      hl = config.homelab;
    in
    {

      config = {
        homelab.records.adguard = {
          subdomain = "ad";
          port = 3000;
          exposure = "admins";
          openFirewall = true;
          tile = {
            title = "AdGuard Home";
            icon = "sh:adguard-home";
            group = "infrastructure";
          };
        };
        homelab.ports.adguard = [
          53
          5335
        ];

        # Configure Unbound as the recursive DNS resolver
        services.unbound = {
          enable = true;
          # Unbound sits behind AdGuard on :5335, so it is not the local resolver.
          # Left on, this sets resolvconf's `name_servers='127.0.0.1 ::1'`, which
          # replaces networking.nameservers and drops mal's 1.1.1.1 fallback: one
          # AdGuard crash then takes out all of mal's DNS.
          resolveLocalQueries = false;
          settings = {
            server = {
              interface = [ "127.0.0.1" ];
              port = 5335;
              access-control = [
                "127.0.0.0/8 allow"
              ];
              hide-identity = true;
              hide-version = true;
              prefetch = true;
              prefetch-key = true;
              cache-min-ttl = 3600;
              cache-max-ttl = 86400;
              serve-expired = true;
              serve-expired-ttl = 3600;
              num-threads = 2;
              msg-cache-slabs = 4;
              rrset-cache-slabs = 4;
              infra-cache-slabs = 4;
              key-cache-slabs = 4;
              rrset-cache-size = "64m";
              msg-cache-size = "32m";
              so-rcvbuf = "4m";
              so-sndbuf = "4m";
              unwanted-reply-threshold = 10000;
            };
          };
        };

        # Configure AdGuard Home to use Unbound
        services.adguardhome = {
          enable = true;
          settings = {
            http.address = "0.0.0.0:${toString hl.records.adguard.port}";
            dns = {
              bind_hosts = [ "0.0.0.0" ];
              port = 53;
              # Point to local Unbound instance instead of external resolvers
              upstream_dns = [
                "127.0.0.1:5335"
              ];
              # Keep external DNS for bootstrap and fallback
              bootstrap_dns = [
                "9.9.9.9"
                "149.112.112.112"
              ];
              fallback_dns = [
                "1.1.1.1"
                "8.8.8.8"
              ];
              # Enable parallel requests for better performance
              all_servers = false;
              fastest_addr = true;
            };
            filtering = {
              protection_enabled = true;
              filtering_enabled = true;
              parental_enabled = false;
              safebrowsing_enabled = true;
              # LAN fast-path: hit Caddy on mal directly instead of hairpinning
              # through the Pangolin VPS. Exact rewrites beat the wildcard, so the
              # Pangolin dashboard (no vhost on mal) still resolves to wash.
              #
              # `enabled` is mandatory: AdGuard's rewrite record carries the field,
              # and an absent key unmarshals to false, so the rewrite gets stored
              # disabled and silently ignored. mutableSettings = true merges this
              # list into the state file on every start, so leaving it out also
              # re-disables anything toggled on in the AdGuard UI.
              #
              # Keep BOTH entries enabled together: caddy.nix's wildcard vhost ends
              # in `handle { abort }` and there is no `pangolin` entry in
              # the Service Records, so the wildcard on its own would point the
              # Pangolin dashboard at mal and get the connection dropped.
              rewrites = [
                {
                  domain = "*.${hl.domain}";
                  answer = hl.nixosIp;
                  enabled = true;
                }
                {
                  domain = "pangolin.${hl.domain}";
                  answer = hl.washIp;
                  enabled = true;
                }
                {
                  # Runs on wash. Devices must find it even though the rest of
                  # the domain is on mal.
                  domain = "netbird.${hl.domain}";
                  answer = hl.washIp;
                  enabled = true;
                }
                {
                  # The portfolio is on GitHub Pages, not mal. Without this the
                  # wildcard above sends www.victorbuch.com to Caddy, which has no
                  # www vhost, so the site is broken on the LAN and fine everywhere
                  # else. Answering with the Pages hostname rather than an IP keeps
                  # it correct if GitHub renumbers.
                  domain = "www.${hl.domain}";
                  answer = "victorbuch.github.io";
                  enabled = true;
                }
              ]
              # Only admins have a route to that address (netbird.nix).
              ++ lib.mapAttrsToList (_: r: {
                domain = "${r.subdomain}.${r.domain}";
                answer = hl.netbird.adminsIp;
                enabled = true;
              }) (lib.filterAttrs (_: r: r.exposure == "admins") hl.records);
            };
            filters = [
              {
                enabled = true;
                url = "https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt";
                name = "AdGuard DNS filter";
                id = 1;
              }
              {
                enabled = true;
                url = "https://someonewhocares.org/hosts/zero/hosts";
                name = "Dan Pollock's List";
                id = 2;
              }
            ];
          };
        };

        # Disable systemd-resolved to prevent DNS conflicts
        services.resolved.enable = false;

        # Increase socket buffer limits for better DNS performance
        boot.kernel.sysctl = {
          "net.core.rmem_max" = 16777216; # 16MB
          "net.core.wmem_max" = 16777216; # 16MB
        };

        # Open firewall ports
        networking.firewall.allowedTCPPorts = [ 53 ];
        networking.firewall.allowedUDPPorts = [ 53 ];

        # Ensure Unbound starts before AdGuard Home
        systemd.services.adguardhome = {
          after = [ "unbound.service" ];
          wants = [ "unbound.service" ];
        };
      };
    };
}
