let
  module =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.chromium ];
    };
in
{
  flake.modules.nixos.figma = module;
  flake.modules.darwin.figma = module;
  flake.modules.homeManager.figma =
    { lib, ... }:
    {
      home.desktop.apps.figma = {
        command = "chromium --app=https://www.figma.com";
        windowIds = [
          "chrome-www.figma.com__-Default"
          "Chromium-browser"
        ];
      };
    };
}