# The option homelab.netbird.state: the Mesh State (see CONTEXT.md), as sync.py reads it.
# Only fields in use are declared; a new one needs a line here first. Unset fields are
# left out, and mean what DEFAULTS in sync.py says.
{ lib }:
let
  inherit (lib) mkOption types;

  required = type: mkOption { inherit type; };
  optional =
    type:
    mkOption {
      type = types.nullOr type;
      default = null;
    };
  record = options: types.submodule { inherit options; };
  records = options: types.attrsOf (record options);

  set =
    value:
    if lib.isAttrs value then
      lib.mapAttrs (_: set) (lib.filterAttrs (_: v: v != null) value)
    else
      value;

  peer = types.enum [ "self" ];

  state = types.submodule (
    { config, ... }:
    let
      groupNames = lib.attrNames config.groups;
      group = types.enum groupNames;
    in
    {
      options = {
        url = required types.str;
        account = required (record {
          range = required types.str;
          ipv6Groups = required (types.listOf group);
        });
        groups = required (records {
          peers = optional (types.listOf peer);
        });
        networks = required (records {
          routers = optional (records {
            peer = required peer;
          });
          resources = optional (records {
            address = required types.str;
            groups = required (types.listOf group);
          });
        });
        policies = required (records {
          rule = required (record {
            action = optional (
              types.enum [
                "accept"
                "drop"
              ]
            );
            protocol = optional (
              types.enum [
                "all"
                "tcp"
                "udp"
                "icmp"
                "netbird-ssh"
              ]
            );
            ports = optional (types.listOf types.str);
            sources = required (types.nonEmptyListOf group);
            destinations = required (types.nonEmptyListOf group);
            # Which accounts on the machine each group may use.
            authorized_groups = optional (
              record (lib.genAttrs groupNames (_: optional (types.listOf types.str)))
            );
          });
        });
        nameservers = required (records {
          primary = optional types.bool;
          nameservers = required (types.nonEmptyListOf types.str);
          domains = optional (types.listOf types.str);
          groups = required (types.listOf group);
        });
        routes = optional (records {
          peer = required peer;
          network = required types.str;
          groups = required (types.nonEmptyListOf group);
          skip_auto_apply = optional types.bool;
        });
        # Left out, the sync does not look at public sites; empty, it deletes them.
        services = optional (records {
          domain = required types.str;
          port = required types.port;
          login = optional (types.listOf group);
          countries = optional (types.listOf types.str);
        });
      };
    }
  );
in
mkOption {
  type = state;
  readOnly = true;
  description = "Input of netbird-sync. Names get the prefix nix-, and \"self\" is mal's own peer.";
  apply =
    value:
    let
      useless = lib.filterAttrs (
        _: ns:
        ns.primary != true
        && lib.elem ns.domains [
          null
          [ ]
        ]
      ) value.nameservers;
    in
    lib.throwIf (useless != { })
      "homelab.netbird.state.nameservers: ${lib.concatStringsSep ", " (lib.attrNames useless)} needs `primary` or `domains`"
      (set value);
}
