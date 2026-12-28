# The mesh, for devices with a screen. Log in once: open the app, or run
# `netbird up`. mal has its own setup in modules/homelab/services/netbird.nix.
{
  flake.modules.nixos.netbird.services.netbird = {
    enable = true;
    useRoutingFeatures = "client"; # for the exit node
    # Without this it dials NetBird's own cloud.
    clients.default.config.ManagementURL = {
      Scheme = "https";
      Host = "netbird.victorbuch.com:443";
    };
  };

  # Not nix-darwin's NetBird service: the app brings its own.
  flake.modules.darwin.netbird.homebrew.casks = [ "netbird-app" ];
}
