# mal's place on the mesh, and everything NetBird should know, generated from the
# Service Records and written there by netbird-sync. To see what a sync would do:
# `sudo netbird-sync --dry-run`.
#
# NetBird ignores the NixOS firewall on its own interface, so the policies here
# are the only thing between a device on the mesh and every port on mal.
{
  perSystem =
    { pkgs, ... }:
    {
      checks.netbird-state = import ./_netbird/test/state.nix { inherit pkgs; };
    };

  flake.modules.nixos.homelab =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      hl = config.homelab;
      cfg = hl.netbird;
      inherit (lib) mkOption types;

      everyone = [
        "admins"
        "family"
      ];

      interface = "wt0";
      stateFile = (pkgs.formats.json { }).generate "netbird-sync.json" cfg.state;
      # Cannot be built, and so not deployed, unless it passes its checks with this state.
      script = pkgs.runCommand "netbird-sync.py" { nativeBuildInputs = [ pkgs.python3 ]; } ''
        python3 ${./_netbird/test/sync.py} ${./_netbird/sync.py} ${stateFile}
        cp ${./_netbird/sync.py} $out
      '';
      sync = pkgs.writeShellApplication {
        name = "netbird-sync";
        runtimeInputs = with pkgs; [
          iproute2
          jq
          python3
        ];
        # mal is recognised by its mesh address: any device may call itself "mal".
        # Options given by hand come last, so they win.
        text = ''
          ip=$(ip -4 -j addr show dev ${interface} 2>/dev/null | jq -r '.[0].addr_info[0].local // empty') || true
          exec python3 ${script} --state ${stateFile} \
            --token-file ${config.sops.secrets."netbird/sync_token".path} ''${ip:+--peer-ip "$ip"} "$@"
        '';
      };
    in
    {
      options.homelab.netbird = {
        range = mkOption {
          type = types.str;
          default = "10.77.0.0/16";
          description = "Mesh addresses. Set once in the dashboard; the sync refuses to run if they differ.";
        };
        routeLan = mkOption {
          type = types.str;
          default = "192.168.0.0/24";
          description = "Home network, reachable by admins and blocked for family";
        };
        adminsIp = mkOption {
          type = types.str;
          default = "10.78.0.1";
          description = ''
            Extra address of mal for records with exposure = admins. Its port 443 leads to
            `adminsPort`, which family may not use.
          '';
        };
        adminsPort = mkOption {
          type = types.port;
          default = 8446;
          description = "Where Caddy serves records with exposure = admins";
        };
        exitNode = mkOption {
          type = types.listOf (types.enum everyone);
          default = [ "admins" ];
          description = "Groups that may send all their traffic through mal. Devices still have to switch it on.";
        };
        publish = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Register the public and sso records with NetBird's proxy on wash. Needs the
            proxy running, both domains validated in the dashboard, and a sync token
            whose user has the role admin: network_admin may not touch services.
          '';
        };
        publicExposures = mkOption {
          type = types.listOf types.str;
          readOnly = true;
          default = [
            "public"
            "sso"
          ];
          description = "Exposures reachable from the internet";
        };
        proxyPort = mkOption {
          type = types.port;
          default = 8444;
          description = "Where Caddy listens for NetBird's proxy";
        };
        state = import ./_netbird/state.nix { inherit lib; };
      };

      config = {
        homelab.netbird.state = {
          url = "https://netbird.${hl.domain}";
          # Checked, never written: these are settings of the whole account.
          account = {
            inherit (cfg) range;
            # The drop policy below is IPv4 only, and the exit node is not.
            ipv6Groups = [ "admins" ];
          };

          # Who is in admins and family is decided per person in the dashboard
          # (the user's auto-assigned groups), so no names end up in this repo.
          groups = {
            admins = { };
            family = { };
            servers.peers = [ "self" ];
            res-caddy = { };
            res-lan = { };
            res-private = { };
          };

          networks.home = {
            routers.mal.peer = "self";
            resources = {
              # AdGuard answers with mal's LAN address, on the mesh too.
              caddy = {
                address = hl.nixosIp;
                groups = [ "res-caddy" ];
              };
              lan = {
                address = cfg.routeLan;
                groups = [
                  "res-lan"
                  "res-private"
                ];
              };
              admins = {
                address = "${cfg.adminsIp}/32";
                groups = [
                  "res-lan"
                  "res-private"
                ];
              };
              containers = {
                address = "172.16.0.0/12";
                groups = [ "res-private" ];
              };
            };
          };

          policies = {
            # The exit node accepts everything, the LAN and mal's containers included.
            family-no-private.rule = {
              action = "drop";
              sources = [ "family" ];
              destinations = [ "res-private" ];
            };
            admins-servers.rule = {
              sources = [ "admins" ];
              destinations = [ "servers" ];
            };
            admins-lan.rule = {
              sources = [ "admins" ];
              destinations = [
                "res-caddy"
                "res-lan"
              ];
            };
            # Without authorized_groups, every user could log in as any account.
            # It goes by the person's group in the dashboard, not the device's.
            admins-ssh.rule = {
              protocol = "netbird-ssh";
              ports = [ "22" ];
              sources = [ "admins" ];
              destinations = [ "servers" ];
              authorized_groups.admins = [ config.user.userName ];
            };
            family-caddy.rule = {
              protocol = "tcp";
              ports = [ "443" ];
              sources = [ "family" ];
              destinations = [ "servers" ];
            };
            family-caddy-lan.rule = {
              protocol = "tcp";
              ports = [ "443" ];
              sources = [ "family" ];
              destinations = [ "res-caddy" ];
            };
            family-dns.rule = {
              protocol = "udp";
              ports = [ "53" ];
              sources = [ "family" ];
              destinations = [ "servers" ];
            };
          };

          nameservers = {
            home = {
              nameservers = [ "self:53" ];
              domains = lib.unique (lib.mapAttrsToList (_: r: r.domain) hl.records);
              groups = everyone;
            };
            # No public resolver as fallback: NetBird asks both, so every lookup leaks.
            all-dns = {
              primary = true;
              nameservers = [ "self:53" ];
              groups = [ "admins" ];
            };
          };

          routes = lib.optionalAttrs (cfg.exitNode != [ ]) {
            exit-node = {
              peer = "self";
              network = "0.0.0.0/0";
              groups = cfg.exitNode;
              skip_auto_apply = true;
            };
          };
        }
        // lib.optionalAttrs cfg.publish {
          services = lib.mapAttrs (_: r: {
            domain = "${r.subdomain}.${r.domain}";
            port = cfg.proxyPort;
            # Who may open it after logging in to NetBird; empty means no login.
            login = lib.optionals (r.exposure == "sso") everyone;
            countries = lib.optionals r.geoBlock r.geoAllow;
          }) (lib.filterAttrs (_: r: lib.elem r.exposure cfg.publicExposures) hl.records);
        };

        sops.secrets = {
          "netbird/setup_key" = { }; # used once, when mal joins
          "netbird/sync_token".owner = "netbird-sync";
        };

        networking.interfaces.lo.ipv4.addresses = [
          {
            address = cfg.adminsIp;
            prefixLength = 32;
          }
        ];

        # NetBird's rules for mal itself know ports, not addresses: family may use 443 on
        # all of them. Behind another port, its rules tell admins from family.
        networking.firewall =
          let
            redirect = "PREROUTING -i ${interface} -d ${cfg.adminsIp} -p tcp --dport 443 -j REDIRECT --to-ports ${toString cfg.adminsPort}";
          in
          {
            extraCommands = ''
              iptables -t nat -D ${redirect} 2>/dev/null || true
              iptables -t nat -A ${redirect}
            '';
            extraStopCommands = "iptables -t nat -D ${redirect} 2>/dev/null || true";
          };

        services.netbird = {
          enable = true;
          useRoutingFeatures = "both";
          clients.default = {
            inherit interface;
            # Unhardened: routing was only tested as root.
            login = {
              enable = true;
              setupKeyFile = config.sops.secrets."netbird/setup_key".path;
            };
            config = {
              # Without this it dials NetBird's own cloud.
              ManagementURL = {
                Scheme = "https";
                Host = "netbird.${hl.domain}:443";
              };
              # Its resolver takes port 53 on the mesh address. Started before
              # AdGuard, that would keep AdGuard, and the home's DNS, from starting.
              DisableDNS = true;
              # Takes over port 22 on the mesh address only. OpenSSH keeps the LAN
              # address, which admins reach over the mesh too.
              ServerSSHAllowed = true;
            };
          };
        };
        # NetBird's and Tailscale's modules both set these, and clash.
        boot.kernel.sysctl = {
          "net.ipv4.conf.all.forwarding" = lib.mkForce true;
          "net.ipv6.conf.all.forwarding" = lib.mkForce true;
        };
        homelab.ports.netbird = [
          config.services.netbird.clients.default.port
          cfg.proxyPort
          cfg.adminsPort
        ];
        # The client reads its settings only when it starts, and the module does not
        # restart it when they change.
        systemd.services.netbird.restartTriggers = [
          config.environment.etc."netbird/config.d/50-nixos.json".source
        ];
        # The module waits for the server without limit, which would hang a switch.
        systemd.services.netbird-login.serviceConfig.TimeoutStartSec = "3min";

        users.groups.netbird-sync = { };
        users.users.netbird-sync = {
          isSystemUser = true;
          group = "netbird-sync";
        };
        environment.systemPackages = [ sync ];

        # Runs on every switch and boot, and daily to undo changes made by hand
        # and to warn before the token expires.
        systemd.services.netbird-sync = {
          description = "Write groups, rules, routes and DNS to NetBird";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "netbird.service"
            "netbird-login.service"
          ];
          onSuccess = [ "ntfy-job@%n.service" ];
          onFailure = [ "ntfy-job@%n.service" ];
          path = [ pkgs.iproute2 ];
          script = ''
            # The address appears once mal is connected.
            for _ in $(seq 60); do
              ip -4 addr show dev ${interface} 2>/dev/null | grep -q inet && break
              sleep 1
            done
            exec ${lib.getExe sync}
          '';
          serviceConfig = {
            Type = "oneshot";
            User = "netbird-sync";
            TimeoutStartSec = "5min";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
          };
        };
        systemd.timers.netbird-sync = {
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = "06:30";
        };
      };
    };
}
