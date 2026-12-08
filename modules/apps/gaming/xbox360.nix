{
  flake.modules.nixos.xbox360 =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.xenia-canary ];
    };
}
