{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:

let
  apps = config.home.desktop.apps;
  shell = lib.mapAttrs (_: lib.escapeShellArgs) config.home.desktop.shell.actions;

  spawn = cmd: "spawn ${cmd}";
  once = action: {
    inherit action;
    repeat = false;
  };
  locked = action: {
    inherit action;
    allow_when_locked = true;
  };
  cooldown = action: {
    inherit action;
    cooldown_ms = 150;
  };
  digits = lib.range 1 9;

  umbrielrun = pkgs.writeShellApplication {
    name = "umbrielrun";
    runtimeInputs = [
      osConfig.programs.umbriel.package
      pkgs.jq
      pkgs.util-linux
    ];
    text = ''
      re=$1
      shift
      id=$(umbriel windows --json | jq -r --arg re "$re" \
        'first((if type == "object" then .ok else . end)[] | select(.app_id | test($re; "i")) | .id) // empty')
      if [ -n "$id" ]; then
        exec umbriel msg window-focus "$id"
      fi
      setsid "$@" >/dev/null 2>&1 &
    '';
  };
  raise = app: spawn "umbrielrun '${app.regex}' ${app.command}";

  pads = with apps; [
    sone
    discord
    slack
  ];
in
{
  home.packages = [ umbrielrun ];

  programs.umbriel.settings.scratchpad = map (app: {
    name = app.command;
    spawn_when_empty = app.command;
    capture_launches = false;
    hide_when_empty = true;
  }) pads;

  programs.umbriel.settings.window_rule = map (app: {
    match.app_id = app.regex;
    default_scratchpad = app.command;
  }) pads;

  programs.umbriel.settings.keybinds = {
    "Mod+Ctrl+Escape" = once "cheatsheet-toggle";

    "Mod+Y" = spawn "handy --toggle-transcription";

    "Mod+1" = raise apps.zen;
    "Mod+2" = raise {
      regex = "herdr-app";
      command = "herdr-app";
    };
    "Mod+3" = raise apps.obsidian;
    "Mod+4" = raise apps.android-studio;
    "Mod+5" = raise apps.reaper;
    "Mod+6" = raise apps.davinci-resolve;
    "Mod+7" = raise apps.steam;
    "Mod+E" = raise apps.luciole;

    "Mod+M" = once "scratchpad-toggle ${apps.sone.command}";
    "Mod+D" = once "scratchpad-toggle ${apps.discord.command}";
    "Mod+S" = once "scratchpad-toggle ${apps.slack.command}";

    "Mod+Shift+Return" = spawn "noctalia msg panel-toggle wallpaper";
    "Mod+Shift+W" = spawn "noctalia msg wallpaper-random";
    "Mod+Ctrl+S" = spawn "noctalia msg panel-toggle control-center";
    "Mod+Shift+S" = spawn shell.settings;
    "Mod+Ctrl+Return" = spawn shell.launcher;
    "Mod+G" = spawn shell.launcher-windows;
    "Mod+Alt+Tab" = spawn "noctalia msg window-switcher hold";
    "Mod+Escape" = spawn shell.lock;
    "Mod+Shift+Q" = spawn shell.session-menu;
    "Mod+Shift+Escape" = spawn shell.lock-and-suspend;

    "XF86AudioRaiseVolume" = locked (spawn shell.volume-up);
    "XF86AudioLowerVolume" = locked (spawn shell.volume-down);
    "XF86AudioMute" = locked (spawn shell.volume-mute);
    "XF86AudioMicMute" = locked (spawn "noctalia msg mic-mute");
    "XF86AudioNext" = locked (spawn "noctalia msg media next");
    "XF86AudioPrev" = locked (spawn "noctalia msg media previous");
    "XF86AudioPlay" = locked (spawn "noctalia msg media toggle");
    "XF86AudioPause" = locked (spawn "noctalia msg media toggle");
    "XF86MonBrightnessUp" = locked (spawn shell.brightness-up);
    "XF86MonBrightnessDown" = locked (spawn shell.brightness-down);

    "Mod+Q" = once "window-close";

    "Mod+Left" = "window-focus-left";
    "Mod+H" = "window-focus-left";
    "Mod+Right" = "window-focus-right";
    "Mod+L" = "window-focus-right";
    "Mod+Up" = "window-focus-up";
    "Mod+Down" = "window-focus-down";

    "Mod+Ctrl+Left" = "column-move-left";
    "Mod+Ctrl+H" = "column-move-left";
    "Mod+Ctrl+Right" = "column-move-right";
    "Mod+Ctrl+L" = "column-move-right";
    "Mod+Ctrl+Up" = "window-move-up";
    "Mod+Ctrl+Down" = "window-move-down";

    "Mod+Home" = "column-focus-first";
    "Mod+End" = "column-focus-last";
    "Mod+Ctrl+Home" = "column-move-to-first";
    "Mod+Ctrl+End" = "column-move-to-last";

    "Mod+Shift+Left" = "output-focus-left";
    "Mod+Shift+Right" = "output-focus-right";
    "Mod+Shift+Up" = "output-focus-up";
    "Mod+Shift+Down" = "output-focus-down";
    "Mod+Shift+Ctrl+Left" = "column-move-to-output-left";
    "Mod+Shift+Ctrl+Right" = "column-move-to-output-right";
    "Mod+Shift+Ctrl+Up" = "column-move-to-output-up";
    "Mod+Shift+Ctrl+Down" = "column-move-to-output-down";
    "Mod+Shift+V" = once "window-focus-switch-floating";

    "Mod+BracketLeft" = "window-consume-or-expel-left";
    "Mod+BracketRight" = "window-consume-or-expel-right";
    "Mod+Comma" = "window-consume-from-right";
    "Mod+Period" = "window-consume-or-expel-right";

    "Mod+R" = "window-cycle-primary-extent";
    "Mod+Shift+R" = "window-cycle-primary-extent-back";
    "Mod+Ctrl+Shift+R" = "window-cycle-secondary-extent";

    "Mod+Minus" = "window-modify-primary-extent -0.02";
    "Mod+Equal" = "window-modify-primary-extent +0.02";
    "Mod+Ctrl+Minus" = "window-modify-secondary-extent -0.02";
    "Mod+Ctrl+Equal" = "window-modify-secondary-extent +0.02";

    "Mod+WheelDown" = cooldown "workspace-next";
    "Mod+WheelUp" = cooldown "workspace-previous";
    "Mod+Ctrl+WheelDown" = cooldown "column-move-to-workspace-next";
    "Mod+Ctrl+WheelUp" = cooldown "column-move-to-workspace-previous";
    "Mod+WheelRight" = "window-focus-right";
    "Mod+WheelLeft" = "window-focus-left";
    "Mod+Ctrl+WheelRight" = "column-move-right";
    "Mod+Ctrl+WheelLeft" = "column-move-left";
    "Mod+Shift+WheelDown" = "window-focus-right";
    "Mod+Shift+WheelUp" = "window-focus-left";
    "Mod+Ctrl+Shift+WheelDown" = "column-move-right";
    "Mod+Ctrl+Shift+WheelUp" = "column-move-left";

    "Mod+K" = "workspace-previous";
    "Mod+J" = "workspace-next";
    "Mod+Ctrl+K" = "column-move-to-workspace-previous";
    "Mod+Ctrl+J" = "column-move-to-workspace-next";

    "Mod+Tab" = once "overview-toggle";

    "Mod+C" = "column-center";

    "Mod+T" = once "window-toggle-floating";
    "Mod+F" = once "window-toggle-maximize";
    "Mod+Shift+F" = once "window-toggle-fullscreen";
    "Mod+W" = once "column-toggle-tabbed";
    "Mod+Alt+Left" = "column-focus-tab-previous";
    "Mod+Alt+Right" = "column-focus-tab-next";
    "Mod+Shift+M" = once "window-toggle-maximize-to-edges";
    "Mod+P" = once "window-toggle-pinned";

    "Ctrl+Shift+1" = spawn shell.screenshot-region;
    "Ctrl+Shift+2" = spawn shell.screenshot-fullscreen;

    "Mod+Shift+Space" = "keyboard-layout-next";
  }
  // lib.listToAttrs (
    lib.concatMap (n: [
      (lib.nameValuePair "Mod+Shift+${toString n}" "workspace-switch --index ${toString n}")
      (lib.nameValuePair "Mod+Ctrl+${toString n}" "column-move-to-workspace --index ${toString n}")
    ]) digits
  );
}
