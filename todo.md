# TODO

- [x] SMART tests on Mal - send summary to ntfy
- [ ] Migrate auth to Authentik (single user store for friends)
      Pangolin is an OIDC _consumer_ only — its users just gate the proxy, they
      can't log into apps. Pocket ID is passkey-only, so it stays admin-only:
      non-technical friends will not enrol a passkey.

  Authentik gives one username+password per person, plus an LDAP outpost —
  and LDAP is the only thing that makes Jellyfin work on native TV clients
  (Android TV / Roku / Infuse can't run any browser redirect flow, so OIDC
  alone never fixes them). Collapses the per-user-per-app credentials
  currently kept in Bitwarden.
- [ ] Niri keybind usage trial: wrap binds in a script that logs the bind
      name, then runs `niri msg action <x>`. After a few weeks, drop the binds
      that never appear in the log. Today only `spawn` binds leave a trace
      (systemd scopes in the user journal); the ~90 focus/move/resize binds
      leave none.
- [ ] Emulator saves stay on Syncthing (decided 2026-12-14)
      Folders via mal: `retroarch-saves`, `retroarch-states`, `ps2-memcards`
      (jayne `~/.config/PCSX2/memcards`, oppo `/sdcard/Emulation/saves/ps2`).
      oppo moves to `/sdcard/Emulation/{saves,states}/retroarch`, sort by core
      on, same core per system on both devices (N64 is split today). Merge the
      two PS2 `.ps2` cards by hand before the first sync. No PS2 save states.

  RomM stays on 5.4.1 until nixpkgs packages 5.5: 5.5.x needs rq 3, `rq cron`
  instead of rqscheduler, and a new worker layout. After the next flake update
  (nixpkgs PR 594877), drop the `scans` worker override in romm.nix.
