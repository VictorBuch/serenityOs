let
  module =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.chromium ];
    };
in
{
  flake.modules.nixos.linear = module;
  flake.modules.darwin.linear = module;
  flake.modules.homeManager.linear =
    { lib, ... }:
    {
      home.desktop.apps.linear = {
        command = "chromium --app=https://linear.app";
        windowIds = [
          "chrome-linear.app__-Default"
          "Chromium-browser"
        ];
      };
    };
}