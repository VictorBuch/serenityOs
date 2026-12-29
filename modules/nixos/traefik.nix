# Traefik holds ports 80 and 443 on wash. It ends TLS for netbird.<domain> only
# (netbird-server.nix) and passes every other site on unopened (netbird-proxy.nix).
{
  flake.modules.nixos.netbird-edge =
    {
      lib,
      ...
    }:
    {
      networking.firewall.allowedTCPPorts = [
        80
        443
      ];

      services.traefik = {
        enable = true;
        staticConfigOptions = {
          entryPoints = {
            web = {
              address = ":80";
              http.redirections.entryPoint = {
                to = "websecure";
                scheme = "https";
              };
            };
            websecure = {
              address = ":443";
              transport.respondingTimeouts.readTimeout = "30m"; # large uploads
            };
          };
          accessLog.format = "json"; # to the journal, for CrowdSec
        };
      };

      # nixpkgs allows 5 starts per 24 hours, after which 80 and 443 stay closed for the
      # rest of the day (12 hours on 2026-08-29).
      systemd.services.traefik = {
        # Restart once the new units are loaded, instead of stopping first: Pangolin's
        # Gerbil started it again in between, with its old settings.
        stopIfChanged = false;
        startLimitIntervalSec = lib.mkForce 60;
        startLimitBurst = lib.mkForce 10;
        serviceConfig.RestartSec = 5;
      };

      services.crowdsec.settings.acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [
            "--all"
            "_SYSTEMD_UNIT=traefik.service"
          ];
          labels.type = "syslog"; # journalctl puts date, host and program first
        }
      ];
    };
}
