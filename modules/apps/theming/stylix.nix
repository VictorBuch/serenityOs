{ inputs, ... }:
{
  flake.modules.nixos.stylix =
    { config, pkgs, ... }:
    let
      # Single source for the pointer cursor. Consumed twice below: by stylix inside
      # home-manager, and by environment.sessionVariables at the system level.
      cursor = {
        package = pkgs.colloid-cursors;
        name = "Colloid-cursors";
        size = 24;
      };

      icons = {
        enable = true;
        package = pkgs.colloid-icon-theme;
        dark = "Colloid-Dark";
      };
    in
    {
      # Inject stylix HM module and config via sharedModules
      # home.sessionVariables only reaches interactive shells (hm-session-vars.sh);
      # it never reaches a compositor launched by the display manager, which then
      # falls back to the default cursor theme. These have to be session-level.
      environment.sessionVariables = {
        XCURSOR_THEME = cursor.name;
        XCURSOR_SIZE = toString cursor.size;
      };

      home-manager.sharedModules = [
        inputs.stylix.homeModules.stylix
        (
          {
            config,
            pkgs,
            lib,
            osConfig ? { },
            ...
          }:
          {
            stylix = {
              enable = true;
              autoEnable = false;
              # HM uses useGlobalPkgs; disable overlays to avoid nixpkgs.overlays conflict
              overlays.enable = false;
              polarity = "dark";
              base16Scheme = "${pkgs.base16-schemes}/share/themes/tokyo-night-storm.yaml";

              inherit cursor;

              inherit icons;

              fonts = {
                monospace = {
                  package = osConfig.fonts.mono.package;
                  name = osConfig.fonts.mono.familyMono;
                };
                sansSerif = {
                  package = pkgs.inter;
                  name = "Inter";
                };
                serif = {
                  package = pkgs.dejavu_fonts;
                  name = "DejaVu Serif";
                };
              };

              targets = {
                font-packages.enable = true;
                fontconfig.enable = true;
              };
            };

            home.packages = [ icons.package ];

            home.pointerCursor.x11.enable = true;

            dconf.settings."org/gnome/desktop/interface" = with config.stylix.fonts; {
              icon-theme = icons.dark;
              cursor-theme = cursor.name;
              cursor-size = cursor.size;
              font-name = "${sansSerif.name} ${toString sizes.applications}";
              document-font-name = "${serif.name} ${toString (sizes.applications - 1)}";
              monospace-font-name = "${monospace.name} ${toString sizes.applications}";
            };
          }
        )
      ];
    };
}
