{ lib, ... }:

{
  imports = [
    ../common/apps.nix
    ./niri.nix
    ../common/noctalia.nix
    ../common/davinci-convert.nix
  ];

  theme.noctalia.builtin = [ "niri" ];

  home.desktop = {
    shell.noctalia.enable = lib.mkDefault true;
  };
}
