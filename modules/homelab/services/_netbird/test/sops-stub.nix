# Just enough of sops-nix's options for the module under test; the test writes the
# files itself.
{ lib, ... }:
{
  options.sops.secrets = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options.owner = lib.mkOption { default = "root"; };
          options.path = lib.mkOption { default = "/run/secrets/${name}"; };
        }
      )
    );
  };
}
