{ inputs, ... }:
{
  flake.modules.nixos.luciole =
    { config, ... }:
    {
      imports = [ inputs.luciole.nixosModules.default ];
      programs.luciole.enable = true;

      xdg.portal = {
        extraPortals = [ config.programs.luciole.package ];
        config.niri."org.freedesktop.impl.portal.FileChooser" = [
          "luciole"
          "gtk"
        ];
      };
    };
  flake.modules.homeManager.luciole.theme.noctalia.builtin = [ "luciole" ];
}
