let
  module =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.sone ];
    };
in
{
  flake.modules.nixos.sone = module;
  flake.modules.darwin.sone = module;
  flake.modules.homeManager.sone.theme.noctalia.community = [ "sone" ];
}
