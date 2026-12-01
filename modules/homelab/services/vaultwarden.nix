{
  flake.modules.nixos.homelab =
    { config, ... }:
    let
      r = config.homelab.records.vaultwarden;
    in
    {
      homelab.records.vaultwarden = {
        subdomain = "vault";
        port = 8222;
        exposure = "private";
        tile = {
          title = "Vaultwarden";
          icon = "sh:vaultwarden";
          group = "infrastructure";
        };
      };

      systemd.tmpfiles.rules = [
        "d /mnt/pool/backups/vaultwarden 0700 vaultwarden vaultwarden -"
      ];

      services.vaultwarden = {
        enable = true;
        backupDir = "/mnt/pool/backups/vaultwarden";
        config = {
          DOMAIN = r.url;
          ROCKET_ADDRESS = "127.0.0.1";
          ROCKET_PORT = r.port;
          SIGNUPS_ALLOWED = false;
          INVITATIONS_ALLOWED = false;
          SHOW_PASSWORD_HINT = false;
        };
      };
    };
}
