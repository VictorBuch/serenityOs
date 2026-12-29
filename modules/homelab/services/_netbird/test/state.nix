# Mistakes that ../state.nix must reject. All of it happens during evaluation.
{ pkgs }:
let
  inherit (pkgs) lib;

  accepted =
    state:
    let
      system = lib.evalModules {
        modules = [
          { options.state = import ../state.nix { inherit lib; }; }
          { inherit state; }
        ];
      };
    in
    (builtins.tryEval (builtins.deepSeq system.config.state (system.config.state == state))).value;

  valid = {
    url = "https://netbird.example";
    account = {
      range = "10.0.0.0/16";
      ipv6Groups = [ "admins" ];
    };
    groups = {
      admins = { };
      servers.peers = [ "self" ];
    };
    networks.home = {
      routers.mal.peer = "self";
      resources.lan = {
        address = "192.168.0.0/24";
        groups = [ "servers" ];
      };
    };
    policies.ssh.rule = {
      protocol = "netbird-ssh";
      ports = [ "22" ];
      sources = [ "admins" ];
      destinations = [ "servers" ];
      authorized_groups.admins = [ "someone" ];
    };
    nameservers.home = {
      nameservers = [ "self:53" ];
      domains = [ "example" ];
      groups = [ "admins" ];
    };
    routes.exit = {
      peer = "self";
      network = "0.0.0.0/0";
      groups = [ "admins" ];
      skip_auto_apply = true;
    };
    services.site = {
      domain = "site.example";
      port = 8444;
      login = [ "admins" ];
      countries = [ "DK" ];
    };
  };

  # Each is `valid` with one thing changed.
  change =
    path: value:
    lib.updateManyAttrsByPath [
      {
        path = lib.splitString "." path;
        update = _: value;
      }
    ] valid;
  without =
    path:
    let
      keys = lib.splitString "." path;
    in
    lib.updateManyAttrsByPath [
      {
        path = lib.init keys;
        update = old: removeAttrs old [ (lib.last keys) ];
      }
    ] valid;

  good = {
    "everything set" = valid;
    "no public sites" = without "services";
    "no routes" = without "routes";
    "a drop rule" = change "policies.ssh.rule.action" "drop";
  };
  bad = {
    "unknown kind" = change "polices" { };
    "unknown route field" = change "routes.exit.skip_auto_aply" true;
    "unknown rule field" = change "policies.ssh.rule.destinatons" [ "servers" ];
    "unknown group in a rule's sources" = change "policies.ssh.rule.sources" [ "admns" ];
    "unknown group in a rule's destinations" = change "policies.ssh.rule.destinations" [ "servrs" ];
    "unknown group for SSH logins" = change "policies.ssh.rule.authorized_groups.admns" [ "someone" ];
    "unknown group in a resource" = change "networks.home.resources.lan.groups" [ "servrs" ];
    "unknown group in a nameserver group" = change "nameservers.home.groups" [ "admns" ];
    "unknown group in a route" = change "routes.exit.groups" [ "admns" ];
    "unknown group in a site" = change "services.site.login" [ "admns" ];
    "unknown group for IPv6" = change "account.ipv6Groups" [ "admns" ];
    "unknown action" = change "policies.ssh.rule.action" "dorp";
    "unknown protocol" = change "policies.ssh.rule.protocol" "tpc";
    "unknown peer" = change "routes.exit.peer" "mal";
    "no sources" = change "policies.ssh.rule.sources" [ ];
    "no destinations" = without "policies.ssh.rule.destinations";
    "a route for nobody" = change "routes.exit.groups" [ ];
    "nameservers for no names" = change "nameservers.home.domains" [ ];
  };

  wrong =
    lib.attrNames (lib.filterAttrs (_: s: !accepted s) good)
    ++ lib.attrNames (lib.filterAttrs (_: accepted) bad);
in
lib.throwIf (wrong != [ ]) "netbird state, wrongly judged: ${lib.concatStringsSep "; " wrong}" (
  pkgs.writeText "netbird-state" "ok"
)
