{
  config,
  lib,
  pkgs,
  versions,
  ...
}:

let
  cfg = config.apps.cli.codegraph;
  codegraph = pkgs.callPackage ./build { inherit versions; };
in
{
  options = {
    apps.cli.codegraph.enable = lib.mkEnableOption "codegraph - local code index for coding agents";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ codegraph ];
  };
}
