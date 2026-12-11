{ lib, inputs, ... }:

{
  imports = [
    ../common/apps.nix
    inputs.umbriel.homeModules.default
    ./umbriel.nix
    ./keybinds.nix
    ../common/noctalia.nix
    ../common/davinci-convert.nix
  ];

  home.desktop = {
    shell.noctalia.enable = lib.mkDefault true;
  };
}
