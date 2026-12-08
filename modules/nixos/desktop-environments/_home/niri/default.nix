{ lib, ... }:

{
  imports = [
    ../common/apps.nix
    ./niri.nix
    ../common/noctalia.nix
    ../common/davinci-convert.nix
  ];

  home.desktop = {
    shell.noctalia.enable = lib.mkDefault true;
  };
}
