# Umbriel & Noctalia — experience improvements

Ideas found by reading both projects' user docs, packaged example configs, and
source at the revisions this flake locks (noctalia `ff89abd` / 5.8.0, umbriel
`f95340d` / 1.1.0 — same as docs.noctalia.dev). Refer back to this when
tweaking the desktop; check items off as they land.

Decided up front:

- No dock.
- `Virtual-1` output removed from jayne (VM dead) — workspace-move-to-output
  binds and per-monitor overrides are pointless until a second monitor exists.
- `Mod+Shift+Escape` stays lock-and-suspend/hibernate, so
  `shortcuts-inhibit-toggle` needs another key or gets skipped.

## Batch 1 — trying now

Implemented, awaiting rebuild (`nixos-rebuild` / relogin for Umbriel changes;
the Noctalia config is a live seam and hot-reloads).

- [x] **Blur** (`_home/umbriel/umbriel.nix`)
  - `[[window_rule]] blur = true` for all windows (optimized: samples cached
    wallpaper blur, cheap).
  - Layer rules blur Noctalia surfaces: bar, notifications, dock, panels, OSD.
    Panels/notifications/OSD get `blur_optimized = false` so they blur the live
    windows behind them instead of the wallpaper. This is what Noctalia's own
    Umbriel integration doc recommends; without it none of the shell surfaces
    were blurred.
- [x] **Noctalia settings window** floats at 1020×900 (window rule, from their
  example config).
- **Title bars on floating windows**: tried, disliked, removed. Floating windows
  now use `blur_optimized = false` so they blur the windows behind them, not
  the wallpaper.
- [x] **Keybinds** (`_home/umbriel/keybinds.nix`)
  - `Mod+Alt+Tab` → `noctalia msg window-switcher hold`: Noctalia's Alt+Tab
    overlay with live window previews, minimized-window tracking and
    hover-to-close. `hold` handles quick taps (activates previous window).
  - `Mod+Alt+Left/Right` → `column-focus-tab-previous/next`: move between tabs
    in a tab group (`Mod+W` created groups but there was no way through them).
  - `Mod+Minus/Equal` (+`Ctrl`) → `window-modify-primary/secondary-extent
    ±0.02`: fine-tune extents beyond the 1/3–1/2–2/3 presets.
- [x] **Bar dead-zone actions** (`dotfiles/.config/noctalia/config.toml`):
  click the empty bar margin — left = launcher, right = control center.
  Note: the bar is named `default` (defined in the app-managed
  `~/.local/state/noctalia/settings.toml`), not `main` as in upstream examples.
  A first attempt targeting `bar.main` defined a second bar — noctalia merges
  every TOML layer, so any `[bar.<name>]` you write creates that bar.

## Batch 2 — trying now

Umbriel parts need a rebuild; the Noctalia parts are live.

- [x] **Workspace wipe**: `workspace_wipe` preset + `style = "reveal"`, replaces
  the slide. Own copy of the shader (`workspace-wipe.glsl`) with the direction
  flipped: next enters from the bottom, previous from the top.
- [x] **Drag physics**: windows bend while dragged, default tuning.
- [x] **Dim unfocused** at 0.2.
- [x] **Tiled edge resize**: drag tile edges, no modifier.
- [x] **Wallpaper transitions** limited to vortex, honeycomb, golden, melt.
- [x] **Lockscreen**: blurred desktop as background, same transition pool.

Already defaults at this revision, nothing to set: `windows_minimize` scale 0.5,
overview `titles` and `close_buttons`, `overview.spread.all_workspaces`.

## Batch 3 — trying now

Window rules need a rebuild; the bar widgets are live.

- [x] **Bar widgets**: `keyboard_layout` (click cycles), `privacy` (only visible
  while mic, camera or screen is captured), `cpu` gauge (hover lists the other
  stats). Widget settings are in `config.toml`; placement is in the app-managed
  `settings.toml`, set with `noctalia msg config-set bar.default.end "[...]"`.
- [x] **Picture-in-picture**: bottom-right, pinned, does not take focus.
- [x] **Steam notification toasts**: bottom-right corner, pinned, no focus.
- [x] **Umbriel share picker and shortcut editor** float at a fixed size.
- [x] **Panel opacity** 0.8: `transparency_mode = "soft"` (`glass` is 0.55).

## Umbriel — ideas not tried yet

### Motion & feel

- [ ] `[input.focus] follows_mouse = "sloppy"` (+ `hover_raise_delay_ms`) —
  focus follows the pointer.
- [ ] Touchpad gestures: defaults are 3-finger workspaces, 4-finger up/down =
  overview/spread. Try `overview_spread` (live window overview with workspace
  miniatures; drop cards to move them). Per-direction customizable; `"none"`
  everywhere passes swipes to the app.

### Input & windows

- [x] Scratchpads: `capture_launches = false` (apps launched while a pad is open
  no longer join it) and `hide_when_empty = true`. Skipped `sticky`,
  `modal = false` and `proportional_size`.

## Noctalia — ideas not tried yet

Live seam: `dotfiles/.config/noctalia/config.toml` (hot-reloads).

### Visual

- [ ] Lockscreen `grace_period_seconds` for passwordless wake.
- [ ] `[theme] pure_black_dark = true`; or try `wallpaper_scheme` variants
      (`m3-content`, `vibrant`, …) — theme is wallpaper-generated, so this
      shifts every palette.

### Functionality

- [ ] Idle behavior: `[idle.behavior.lock] timeout = 600, enabled = true` and
      `screen-off`; `pre_action_fade_seconds` for a fade-out warning overlay.
- [ ] Night light + location: `[location] auto_locate = true` (or address) →
      `[nightlight]` on sunset/sunrise; optionally `[theme] mode = "auto"`.
- [ ] Weather: `[weather] enabled = true` (+ bar widget, `effects = true`).
- [ ] Audio: `enable_overdrive = true` (up to 150%), `enable_sounds = true`.
- [ ] More bar widgets: `caffeine` (already a control-center shortcut),
      `color-picker`, `power-profile`.
- [ ] Clipboard: `clipboard_history_max_entries`, `clipboard_auto_paste =
      "auto"`. Caveat: `clipboard_keep_from_closed_apps = true` (default) keeps
      items pasteable after the source app exits — can retain password-manager
      secrets.
- [ ] Launcher: `pinned = [...]`, `default_view = "recent"`,
      `readline_shortcuts = true`, `password_style = "random"` for polkit
      prompts (polkit agent is on).
- [ ] Hooks (`[hooks]`): `wallpaper_changed`, `battery_percentage_changed`,
      `session_locked/unlocked`, `theme_mode_changed`.

## Conflicts & skips

- Zoom (`zoom-in/out`, example uses `Mod+Ctrl+Wheel`) conflicts with the
  column-move-to-workspace wheel binds — needs another modifier or a skip.
- Dock: not wanted.
- Offered 2026-12-15 and turned down: audio-reactive border, other bundled
  effects, cursor trail, audio visualizer, hot corners, mouse scroll button,
  shortcut-inhibit key, capsule bar and rounder panels, desktop widgets, screen
  recorder plugin, calendar, ddcutil brightness, windowed fullscreen video,
  `block_capture`.
- Workspace-move-to-output / per-monitor bar overrides: single output until a
  second monitor appears.
- `niri` seam still references Virtual-1 (`dotfiles/.config/niri/cfg/display.kdl`)
  — left alone since niri is only a fallback session now.