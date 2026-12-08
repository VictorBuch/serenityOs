{
  flake.modules.nixos.homelab =
    { config, pkgs, ... }:
    {
      networking.firewall.trustedInterfaces = [ "docker0" ];

      virtualisation = {
        docker = {
          enable = true;
          autoPrune = {
            enable = true;
            dates = "weekly";
            flags = [ "--all" ];
            allVolumes.enable = true;
          };
          rootless = {
            enable = true;
            setSocketVariable = true;
          };
        };
        oci-containers.backend = "docker";
      };

      users.users.${config.user.userName}.extraGroups = [ "docker" ];

      environment.systemPackages = [ pkgs.docker-compose ];
    };
}
