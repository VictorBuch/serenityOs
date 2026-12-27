{ inputs, ... }:
{
  flake.modules.nixos.homelab =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.homelab.sparkyfitness;
      sf = config.services.sparkyfitness;
      record = config.homelab.records.sparkyfitness;
      expiring = import ../../../overlays/expiring.nix { inherit lib; };
      upstreamBackend =
        inputs.sparkyfitness.packages.${pkgs.stdenv.hostPlatform.system}.sparkyfitness-server;
    in
    {

      config = {
        homelab.records.sparkyfitness = {
          subdomain = "fitness";
          kind = "static";
          root = "${sf.frontendPackage}";
          inherit (sf) port;
          exposure = "public";
          caddy.extraRoutes = ''
            handle /health-data* {
              rewrite * /api{uri}
              reverse_proxy ${record.upstream}
            }
            @sparkyBackend path /api/* /uploads/* /mcp*
            handle @sparkyBackend {
              reverse_proxy ${record.upstream}
            }
          '';
          tile = {
            title = "SparkyFitness";
            icon = "sh:sparkyfitness";
            group = "productivity";
          };
        };

        sops.secrets = {
          "sparkyfitness/db_password" = { };
          "sparkyfitness/app_db_password" = { };
          "sparkyfitness/api_encryption_key" = { };
          "sparkyfitness/better_auth_secret" = { };
        };

        sops.templates."sparkyfitness.env" = {
          content = ''
            SPARKY_FITNESS_DB_PASSWORD=${config.sops.placeholder."sparkyfitness/db_password"}
            SPARKY_FITNESS_APP_DB_PASSWORD=${config.sops.placeholder."sparkyfitness/app_db_password"}
            SPARKY_FITNESS_API_ENCRYPTION_KEY=${config.sops.placeholder."sparkyfitness/api_encryption_key"}
            BETTER_AUTH_SECRET=${config.sops.placeholder."sparkyfitness/better_auth_secret"}
          '';
          mode = "0400";
          restartUnits = [
            "sparkyfitness-db-init.service"
            "sparkyfitness.service"
          ];
        };

        services.sparkyfitness = {
          enable = true;
          frontendUrl = record.url;
          environmentFile = config.sops.templates."sparkyfitness.env".path;
          database.package = pkgs.postgresql_17;
          nginx.enable = false;
          extraEnvironment.SPARKY_FITNESS_DISABLE_SIGNUP = "true";

          # One brute-force vitest case (truncateJsonRecords: 2 x 1600 sets x 1501
          # paddings) hardcodes a 30s timeout and times out when mal is busy, failing
          # the build. Give it 5 minutes; the rest of the suite still runs.
          backendPackage = lib.mkForce (
            expiring.onBump upstreamBackend "1.14.1"
              "check whether toolResultTruncation.test.ts still needs the longer timeout"
              (
                upstreamBackend.overrideAttrs (old: {
                  postPatch = (old.postPatch or "") + ''
                    substituteInPlace SparkyFitnessServer/tests/toolResultTruncation.test.ts \
                      --replace-fail "    30_000" "    300_000"
                  '';
                })
              )
          );
        };

        services.postgresql.package = lib.mkForce sf.database.package;
      };
    };
}
