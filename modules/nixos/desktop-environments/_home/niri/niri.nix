{
  config,
  lib,
  pkgs,
  ...
}:

let
  nirirun = pkgs.writeShellScriptBin "nirirun" ''
    PATH=${lib.makeBinPath [ pkgs.jq ]}:$PATH
    ${builtins.readFile ./nirirun}
  '';
in
{
  config = {
    home.liveSeams = {
      niri.path = ".config/niri/config.kdl";
      niri-cfg.path = ".config/niri/cfg";
    };
    home.packages = [ nirirun ];

    home.activation.niriNoctaliaColors = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run touch ${config.xdg.configHome}/niri/noctalia.kdl
    '';
  };
}
