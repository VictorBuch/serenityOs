{
  flake.modules.homeManager.claude =
    { lib, inputs, ... }:
    let
      # One dir per account: default, claudew, claudep (see nushell.nix).
      configDirs = [
        ".claude"
        ".claude-work"
        ".claude-personal"
      ];
      skills = builtins.attrNames (builtins.readDir ./claude/skills);
    in
    {
      theme.noctalia.user = lib.listToAttrs (
        map (dir: {
          name = "claude-code-${lib.removePrefix "." dir}";
          value = {
            input_path = "${inputs.noctalia-templates}/claude-code/claude-code.json";
            output_path = "~/${dir}/themes/noctalia.json";
          };
        }) configDirs
      );

      home.file = {
        ".claude/CLAUDE.md".source = ./claude/CLAUDE.md;
      }
      // lib.listToAttrs (
        lib.concatMap (
          dir:
          map (
            skill: lib.nameValuePair "${dir}/skills/${skill}" { source = ./claude/skills/${skill}; }
          ) skills
        ) configDirs
      );
    };
}
