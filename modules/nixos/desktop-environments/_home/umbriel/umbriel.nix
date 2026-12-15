{
  config,
  osConfig,
  lib,
  ...
}:

let
  session = osConfig.desktop.session;
  apps = config.home.desktop.apps;

  autostart = [
    config.home.desktop.shell.start
  ]
  ++ session.autostart
  ++ map (name: [ apps.${name}.command ]) session.autostartApps
  ++ [
    [
      "handy"
      "--start-hidden"
    ]
    [
      "xwayland-satellite"
      ":12"
    ]
  ];

  axis = r: name: lib.optional (r.${name} != null) (lib.nameValuePair name r.${name});
  fractions = r: lib.listToAttrs (lib.filter (a: a.value <= 1) (axis r "width" ++ axis r "height"));
  pixels = r: lib.listToAttrs (lib.filter (a: a.value > 1) (axis r "width" ++ axis r "height"));

  windowRule =
    r:
    lib.filterAttrs (_: v: v != { }) {
      match = lib.filterAttrs (_: v: v != null) {
        app_id = r.appId;
        title = r.title;
      };
      default_floating = r.float;
    }
    // lib.optionalAttrs r.float (
      lib.filterAttrs (_: v: v != { }) {
        default_floating_size = fractions r;
        default_floating_size_px = pixels r;
      }
    );

in
{
  programs.umbriel = {
    enable = true;

    settings = {
      include.optional.files = [ "noctalia.toml" ];

      effects.preset.workspace_wipe = {
        kind = "animation";
        shader = "${./workspace-wipe.glsl}";
      };

      animation = {
        workspaces = {
          style = "reveal";
          effect = "workspace_wipe";
        };
        windows_drag.physics = true;
        dim_unfocused.dim = 0.2;
      };

      general.autostart = map lib.escapeShellArgs autostart;

      environment = {
        ELECTRON_OZONE_PLATFORM_HINT = "auto";
        QT_QPA_PLATFORM = "wayland";
        QT_QPA_PLATFORMTHEME = "qt6ct";
        QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";
        REAPER_DISPLAY = ":12";
      };

      input = {
        tiled_edge_resize = true;
        keyboard = {
          layout = lib.concatStringsSep "," session.input.layouts;
          repeat_delay = session.input.repeatDelay;
          repeat_rate = session.input.repeatRate;
        };
        touchpad = {
          tap = session.input.touchpad.tap;
          natural_scroll = session.input.touchpad.naturalScroll;
          sensitivity = session.input.touchpad.accelSpeed;
        };
      };

      output = lib.listToAttrs (
        map (
          o:
          lib.nameValuePair o.name {
            mode = "${toString o.width}x${toString o.height}@${toString o.refresh}";
            position = [
              o.x
              o.y
            ];
            scale = o.scale;
          }
        ) session.outputs
      );

      workspaces.back_and_forth = true;

      layout.extent_presets = [
        0.333
        0.5
        0.667
      ];

      window_rule =
        [ { blur = true; } ]
        ++ map windowRule (lib.filter (r: r.float != null) config.home.desktop.windowRules)
        ++ [
          {
            match.app_id = "^REAPER$|^reaper$";
            match.is_dialog = true;
            default_floating = true;
          }
          {
            match.app_id = "^dev\\.noctalia\\.Noctalia$";
            default_floating = true;
            default_floating_size_px = {
              width = 1020;
              height = 900;
            };
          }
          {
            match.app_id = "^dev\\.noctalia\\.UmbrielSharePicker$";
            default_floating = true;
            default_floating_size_px = {
              width = 800;
              height = 600;
            };
          }
          {
            match.app_id = "^dev\\.noctalia\\.UmbrielShortcuts$";
            default_floating = true;
            default_floating_size_px = {
              width = 940;
              height = 640;
            };
          }
          {
            match.title = "^Picture-in-Picture$";
            default_position = {
              x = 20;
              y = 20;
              anchor = "bottom_right";
            };
            default_pinned = true;
            default_focused = false;
          }
          {
            match.title = "^notificationtoasts_.+_desktop";
            default_position = {
              x = 0;
              y = 0;
              anchor = "bottom_right";
            };
            default_pinned = true;
            default_focused = false;
          }
          {
            match.is_floating = true;
            blur_optimized = false;
          }
        ];

      layer_rule = [
        {
          match.namespace = "^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd)$";
          blur = true;
          blur_ignore_alpha = 0.4;
          blur_popups = true;
        }
        {
          match.namespace = "^noctalia-(notification|dock|panel|attached-panel|osd)$";
          blur_optimized = false;
        }
      ];
    };
  };
}
