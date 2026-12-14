{
  flake.modules.nixos.homelab =
    { config, ... }:
    {
      # Fine-grained PAT scoped to serenityOs: Contents, Pull requests and Workflows read/write.
      sops.secrets."renovate/github_token" = { };

      services.renovate = {
        enable = true;
        schedule = "Sat 05:00";
        credentials.RENOVATE_TOKEN = config.sops.secrets."renovate/github_token".path;
        settings = {
          platform = "github";
          repositories = [ "VictorBuch/serenityOs" ];
          onboarding = false;
          gitAuthor = "Renovate Bot <renovate@mal>";
        };
      };
    };
}
