# AGENTS.md

NixOS/nix-darwin flake for hosts jayne, mal, wash (NixOS) and inara (darwin). Full guide: `CLAUDE.md`.

- Version control is Jujutsu: use `jj`, never `git commit`. Run `jj st` after creating files so the flake sees them.
- Verify with `nix flake check --no-build`; it must stay green.
- Leave rebuilds (`nixos-rebuild`, `darwin-rebuild`, `nh`) to the user: they need sudo.
- Apps: `modules/apps/<category>/<name>.nix`, then add `"<name>"` to host `features` in `modules/flake/hosts.nix`.
- Homelab services (mal): one file per service in `modules/homelab/`. Secrets via sops in `secrets/secrets.yaml`.
- Package overrides go in `overlays/default.nix`.
- Write code without explanatory comments; explain in chat.
