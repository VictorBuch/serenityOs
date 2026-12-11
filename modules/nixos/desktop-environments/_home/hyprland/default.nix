{
  lib,
  ...
}:
{
  imports = [
    ../common/apps.nix
    ./hyprland.nix
    ../common/davinci-convert.nix
    ../common/rofi.nix
    ../common/noctalia.nix
  ];

  theme.noctalia.builtin = [ "hyprland" ];

  home.desktop = {
    shell.noctalia.enable = lib.mkDefault true;
    common = {
      rofi.enable = lib.mkDefault true;
    };
  };
}
