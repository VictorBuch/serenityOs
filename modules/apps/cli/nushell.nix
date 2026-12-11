let
  aliases = {
    v = "sudo nvim ";
    vi = "sudo nvim ";
    lg = "lazygit";
    n = "nvim ~/serenityOs/ ";
    y = "yazi";
    s = "sesh connect (sesh list --icons | fzf --ansi)";
    nr = "pnpm run ";
    nrd = "pnpm run dev";
    ni = "pnpm install";
    dcu = "docker compose up -d";
    dcd = "docker compose down";
    nfu = "nix flake update";
    # Condition ~/Videos/convert_queue for DaVinci Resolve Studio. Takes
    # optional file arguments; with none it drains the queue folder.
    dvc = "davinci-convert";
  };
in
{
  flake.modules.homeManager.nushell =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      isLinux = pkgs.stdenv.hostPlatform.isLinux;
    in
    {
      home.packages = with pkgs; [
        nushell
        figlet
        lolcat
      ];
      programs = {

        nushell = {
          enable = true;
          loadSessionVariables = false;
          shellAliases = aliases;
          environmentVariables = {
            EDITOR = "nvim";
          };
          # herdr-core prepends /usr/local/sbin:...:/usr/bin:/bin to PATH. With envfs,
          # /usr/bin/<name> then shadows nix binaries, and node can't load scripts through
          # those envfs links (vtsls, tailwindcss-language-server fail to start in nvim).
          extraEnv = lib.optionalString isLinux ''
            $env.PATH = ($env.PATH | split row (char esep) | where {|p| $p not-in ["/usr/local/sbin" "/usr/local/bin" "/usr/sbin" "/usr/bin" "/sbin" "/bin"] })
          '';

          # Set up Nix environment for Darwin (nushell doesn't auto-source /etc/bashrc)
          # On NixOS, the system handles PATH correctly including /run/wrappers/bin
          envFile.text = lib.optionalString (!isLinux) ''
            # Add Nix paths to PATH
            $env.PATH = ($env.PATH | split row (char esep) | prepend [
              "${config.home.homeDirectory}/.nix-profile/bin"
              "/etc/profiles/per-user/${config.home.username}/bin"
              "/run/current-system/sw/bin"
              "/nix/var/nix/profiles/default/bin"
              "/opt/homebrew/bin"
            ])

            # Nix environment variables
            $env.NIX_PATH = "nixpkgs=flake:nixpkgs"
            $env.NIX_SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt"
          '';

          settings = {
            show_banner = false;
            completions.external = {
              enable = true;
              max_results = 200;
            };
          };
          extraConfig = ''
            figlet -tk ${config.home.username} | lolcat -p 3

            # Two Claude Code instances with separate accounts/config dirs.
            # CLAUDE_CONFIG_DIR isolates auth + settings per instance.
            # claudep = personal account, claudew = work account.
            def --wrapped ccp [...args] {
              with-env { CLAUDE_CONFIG_DIR: ($env.HOME | path join ".claude-personal") } {
                claude ...$args
              }
            }
            def --wrapped ccw [...args] {
              with-env { CLAUDE_CONFIG_DIR: ($env.HOME | path join ".claude-work") } {
                claude ...$args
              }
            }

            def nup [] {
              cd ($env.HOME | path join "serenityOs")
              let msg = "chore: update flake.lock and craft apps"
              if (jj log -r @ --no-graph -T 'empty') == "true" {
                jj desc -m $msg
              } else {
                jj new -m $msg
              }
              nix flake update
              ./packages/craft-apps/update.sh
            }

            def --wrapped rmal [...args] {
              nixos-rebuild switch --flake ($env.HOME | path join "serenityOs#mal") --target-host serenity@192.168.0.243 --ask-sudo-password ...$args
            }
            def --wrapped rwash [...args] {
              nixos-rebuild switch --flake ($env.HOME | path join "serenityOs#wash") --target-host wash@89.58.12.15 --sudo ...$args
            }
          '';
        };

        zoxide = {
          enable = true;
          enableNushellIntegration = true;
        };

        direnv = {
          enable = true;
          enableNushellIntegration = true;
          nix-direnv.enable = true;
          stdlib = ''
            # Source devenv's direnvrc for use_devenv function
            source <(${pkgs.devenv}/bin/devenv direnvrc)
          '';
        };
      };
    };
}
