{
  flake.modules.homeManager.pi =
    { config, pkgs, ... }:
    let
      subagent = "${pkgs.llm-agents.pi}/libexec/pi/examples/extensions/subagent";
      localAgents = pkgs.runCommand "pi-subagents" { } ''
        mkdir $out
        for f in ${subagent}/agents/*.md; do
          sed '/^model:/d' "$f" > $out/$(basename "$f")
        done
      '';
    in
    {
      programs.pi-coding-agent = {
        enable = true;
        package = pkgs.llm-agents.pi;

        mutableSettings = true;
        settings = {
          defaultTools = [ "+codemode" ];
          codemode.inlineBudget = 0;
          quietStartup = true;
          collapseChangelog = true;
          compaction.reserveTokens = 8192;
          extensions = [ subagent ];
        };

        appendSystem = ''
          Keep the context small. For searches, multi-file reads or anything that returns a lot of output, use codemode: run the calls in one script, in parallel where possible, and print only what you need. MCP tools are reached only from codemode; find them with searchTools().
        '';
      };

      home.file."${config.programs.pi-coding-agent.configDir}/agents".source = localAgents;
      home.file."${config.programs.pi-coding-agent.configDir}/prompts".source = "${subagent}/prompts";

      home.file."${config.programs.pi-coding-agent.configDir}/mcp.json".text = builtins.toJSON {
        mcpServers = {
          nixos = {
            command = "${pkgs.mcp-nixos}/bin/mcp-nixos";
            description = "Search nixpkgs packages and NixOS, Home Manager and nix-darwin options";
          };
          gitea = {
            command = "${pkgs.bashInteractive}/bin/bash";
            args = [
              "-c"
              ''
                token=$(sed -nE 's#^https://[^:]+:([^@]+)@git\\.victorbuch\\.com.*#\\1#p' "$HOME/.git-credentials" | head -n1)
                exec ${pkgs.gitea-mcp-server}/bin/gitea-mcp -t stdio --host https://git.victorbuch.com --token "$token"
              ''
            ];
            description = "Repositories, issues and pull requests on git.victorbuch.com";
          };
          dart = {
            command = "${pkgs.dart}/bin/dart";
            args = [
              "mcp-server"
              "--force-roots-fallback"
            ];
            description = "Dart and Flutter analysis, tests and pub";
          };
        };
      };
    };
}
