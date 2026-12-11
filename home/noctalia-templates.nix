{
  config,
  lib,
  inputs,
  ...
}:
let
  cfg = config.theme.noctalia;

  community =
    name:
    let
      dir = "${inputs.noctalia-templates}/${name}";
      atDir = builtins.replaceStrings [ "{{ config_dir }}" ] [ dir ];
      entry =
        e:
        e
        // {
          input_path = "${dir}/${e.input_path}";
        }
        // lib.mapAttrs (_: atDir) (
          lib.filterAttrs (
            k: _:
            lib.elem k [
              "post_hook"
              "undo_hook"
              "output_path_dynamic"
            ]
          ) e
        );
    in
    lib.mapAttrs (_: entry) (builtins.fromTOML (builtins.readFile "${dir}/template.toml")).templates;
in
{
  options.theme.noctalia = {
    builtin = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "noctalia builtin template ids to render.";
    };
    community = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Directories of the noctalia-templates input to render, by name.";
    };
    user = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      default = { };
      description = "noctalia user templates (theme.templates.user). Community entries land here too, so their fields can be overridden.";
    };
  };

  config.theme.noctalia.user = lib.mkMerge (map community cfg.community);
}
