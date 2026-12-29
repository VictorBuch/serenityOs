# The public way in to the homelab, on wash. One aspect in several files:
#   traefik.nix         ports 80 and 443
#   netbird-server.nix  NetBird's control plane and dashboard
#   netbird-proxy.nix   the public sites, passed on to mal
# This one has what their certificates share.
{
  flake.modules.nixos.netbird-edge =
    { config, ... }:
    {
      sops.secrets."cloudflare/api_token" = { };
      sops.templates."acme-cloudflare.env".content = "CLOUDFLARE_DNS_API_TOKEN=${
        config.sops.placeholder."cloudflare/api_token"
      }";

      security.acme = {
        acceptTerms = true;
        defaults = {
          email = "victorbuch@protonmail.com";
          dnsProvider = "cloudflare";
          dnsResolver = "1.1.1.1:53";
          environmentFile = config.sops.templates."acme-cloudflare.env".path;
        };
      };
    };
}
