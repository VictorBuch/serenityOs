# serenityOs

A personal NixOS / nix-darwin flake managing several hosts. This glossary fixes
the vocabulary for the desktop side. Each term below names an option path, and
the option paths are the only names hosts should use.

## Language

**Compositor**:
The Wayland (or X11) program that owns windows, outputs, and input. `mango` and
`niri` are compositors. It draws no bar, launcher, or lock screen of its own,
and it states no Session facts: it is an adapter that renders the Session's
outputs, input, autostart and Window Rules in its own syntax, and keeps only
keybind placement, layout tuning, and where apps land.
_Aspect_: `<name>` in the host's `features` (listed = running; `sddm` must be listed too)
_Avoid_: window manager, WM, desktop environment

**Shell**:
The layer riding on top of a Compositor that supplies the bar, launcher,
notifications, lock screen, session menu, and wallpaper. `noctalia` is the
Shell today. Exactly one Shell is active per session.
_Option_: `home.desktop.shell.<name>.enable`
_Avoid_: bar, panel, widget system, status bar

**Shell Action**:
A verb the Shell performs on request -- open the launcher, lock, take a region
screenshot, raise the volume. The Shell states each as a command and how it
starts; Compositors bind keys to verbs and never name the Shell's binary. The
verb set is fixed, and a check rejects any verb whose command the Shell does not
accept.
_Option_: `home.desktop.shell.actions.<verb>`, `home.desktop.shell.start`
(`modules/nixos/desktop-environments/_home/common/shell.nix`)
_Avoid_: IPC call, shell command, keybind

**Desktop Environment**:
A prepackaged Compositor + Shell + application suite shipped as one unit —
`gnome`, `kde`. Mutually exclusive with running a standalone Compositor+Shell
pair.
_Aspect_: `<name>` in the host's `features`
_Avoid_: DE (when a Compositor is what is meant)

**Session**:
One selectable entry at the login manager. A Session names a Compositor and a
Shell, or names a Desktop Environment. Exactly one Session is preselected at
login; a second module claiming the default is an evaluation error.
_Option_: `desktop.session.*` for the standalone Wayland Session, whose module
carries everything a Session needs regardless of Compositor: the host's
outputs, input, autostart, default file manager, and the keyring and Wayland
environment.
_Avoid_: desktop, login option

**Theme Authority**:
The single component permitted to write a given app's appearance. Colors,
icons, fonts, and cursor each have exactly one Authority; a second writer for
the same aspect is a defect, not a fallback. Stated per app in one table, from
which stylix's disabled targets and noctalia's template ids are both derived.
_Option_: `theme.authority.*` (`modules/common/theme-authority.nix`)
_Avoid_: theming, styling

**Live Seam**:
A file the Shell or the user may write at runtime, referenced by `include` or
`source` from a file Nix owns. It is how a setting changes without a rebuild
while the surrounding config stays declarative. Declared, not hand-written:
the module creates the file and its header.
_Option_: `home.liveSeams.<name>` (`home/live-seams.nix`)
_Avoid_: override file, user config, dotfile

**Declarative Setting**:
A setting whose value is stated in Nix and reproduced on a fresh machine by a
rebuild. Contrasted with a **Runtime Setting**, which a GUI or CLI writes into
state that no rebuild reproduces.
_Avoid_: config (unqualified)

**App Slot**:
An application reachable by a dedicated keybind. What the app is called -- every
app_id or class it presents -- and how to launch it are stated once and read by
every Compositor. Which key the slot sits on stays with the Compositor, whose
modifier budget and tag model differ.
_Option_: `home.desktop.apps.<name>` (`modules/nixos/desktop-environments/_home/common/apps.nix`)
_Avoid_: launcher entry, shortcut

**Window Rule**:
How an app's windows open -- floating or tiled, and at what size -- matched by
app_id or title. Stated by the module that owns the app (REAPER's rules live in
`reaper.nix`), rendered by every Compositor. Where a window lands (tag,
workspace) is not a Window Rule; that stays with the Compositor.
_Option_: `home.desktop.windowRules` (`home/window-rules.nix`)
_Avoid_: windowrule, window-rule (the Compositors' own syntax)

**Service Record**:
One endpoint a homelab service exposes: its subdomain, domain, port, scheme,
exposure, and dashboard tile. Declared by the service's own module inside its
enable gate, so disabling or deleting the module removes its route, tile, and
firewall opening together. A module may declare several (streaming.nix does).
Keyed by service name (`sonarr`), not subdomain (`shows`). Caddy, the public
edge and the dashboard derive from Service Records; none restates a port.
_Option_: `homelab.records.<name>`
_Avoid_: edge service, route, vhost

**Exposure**:
Who can reach a Service Record from outside the house. `public` is open to the
internet, `sso` is on the internet behind the edge's login, `private` needs a
device on the mesh, `admins` needs an admin's device on the mesh, even at home,
and `lan` has no hostname at all. On the LAN, none of the others adds a login.
What a level means is defined once, in the table at the top of `records.nix`. Other
modules read the record's facts (`servedTo`, `onInternet`, `login`), not the level.
_Option_: `homelab.records.<name>.exposure`
_Avoid_: visibility, access level

**Port Reservation**:
A port a homelab module claims on mal, whether or not it is exposed. Every
Service Record reserves its port automatically; modules reserve internal ports
(Redis, hyperhdr's 8090/8092) by hand. Two owners of one port is an eval error.
_Option_: `homelab.ports.<owner>`
_Avoid_: port registry, port map

**Mesh State**:
Everything NetBird should know: groups, networks, policies, nameservers, routes and
public sites. Generated from the Service Records and written to NetBird by
`netbird-sync`. A field or group that does not exist is an eval error. What NetBird
holds right now is not the Mesh State; the sync makes the two match.
_Option_: `homelab.netbird.state` (`modules/homelab/services/_netbird/state.nix`)
_Avoid_: the state, NetBird config, desired state
