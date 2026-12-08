{
  flake.modules.homeManager.pi =
    { config, pkgs, ... }:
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
        };

        appendSystem = ''
          Keep the context small. For searches, multi-file reads or anything that returns a lot of output, use codemode: run the calls in one script, in parallel where possible, and print only what you need. MCP tools are reached only from codemode; find them with searchTools().
        '';
      };

      home.file."${config.programs.pi-coding-agent.configDir}/mcp.json".text = builtins.toJSON {
        mcpServers = {
          nixos = {
            command = "${pkgs.mcp-nixos}/bin/mcp-nixos";
            description = "Search nixpkgs packages and NixOS, Home Manager and nix-darwin options";
          };
          gitea = {
            command = "${pkgs.gitea-mcp-server}/bin/gitea-mcp";
            args = [
              "-t"
              "stdio"
              "--host"
              "https://git.victorbuch.com"
            ];
            env.GITEA_ACCESS_TOKEN = "\${GITEA_ACCESS_TOKEN}";
            description = "Repositories, issues and pull requests on git.victorbuch.com";
          };
          dart = {
            command = "dart";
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
