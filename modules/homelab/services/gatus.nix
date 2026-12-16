{
  flake.modules.nixos.homelab =
    { config, lib, ... }:
    let
      hl = config.homelab;
      record = hl.records.gatus;

      monitored = lib.filterAttrs (
        name: r: name != "gatus" && r.port != null && (r.tile == null || r.tile.check)
      ) hl.records;

      mkEndpoint = name: r: {
        name = if r.tile != null then r.tile.title else name;
        group = if r.tile != null then r.tile.group else "other";
        url = if name == "figcraft" then "tcp://${r.host}:${toString r.port}" else r.upstream;
        interval = "2m";
        # Status 0 (no connection) passes `< 500` on its own.
        conditions = [
          "[CONNECTED] == true"
          "[STATUS] < 500"
        ];
        client.insecure = r.scheme == "https";
        alerts = [ { type = "ntfy"; } ];
      };
    in
    {
      homelab.records.gatus = {
        subdomain = "status";
        port = 3001;
        tile = {
          title = "Gatus";
          icon = "sh:gatus";
          group = "infrastructure";
        };
      };

      services.gatus = {
        enable = true;
        settings = {
          web.port = record.port;
          storage = {
            type = "sqlite";
            path = "/var/lib/gatus/data.db";
          };
          alerting.ntfy = {
            url = "http://localhost:${toString hl.records.ntfy.port}";
            topic = "mal-uptime";
            priority = 4;
            default-alert = {
              failure-threshold = 3;
              success-threshold = 2;
              send-on-resolved = true;
            };
          };
          endpoints = lib.mapAttrsToList mkEndpoint monitored;
        };
      };
    };
}
