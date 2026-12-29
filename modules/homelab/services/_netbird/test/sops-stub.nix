# Just enough of sops-nix's options for the modules under test; the test writes the
# files itself.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.sops = {
    secrets = mkOption {
      type = types.attrsOf (
        types.submodule (
          { name, ... }:
          {
            options.owner = mkOption { default = "root"; };
            options.path = mkOption { default = "/run/secrets/${name}"; };
          }
        )
      );
    };
    templates = mkOption {
      type = types.attrsOf (
        types.submodule (
          { name, ... }:
          {
            freeformType = types.anything;
            options.path = mkOption { default = "/run/secrets/${name}"; };
          }
        )
      );
    };
    placeholder = mkOption {
      type = types.attrsOf types.str;
      default = { };
    };
  };
  config.sops.placeholder = lib.genAttrs [
    "cloudflare/api_token"
    "netbird/cookie_key"
    "netbird/proxy_token"
    "netbird/relay_secret"
    "netbird/store_key"
    "radarr_api_key"
    "sonarr_api_key"
  ] (_: "placeholder");
}
