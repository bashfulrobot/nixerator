{
  config,
  lib,
  pkgs,
  versions,
  ...
}:

let
  cfg = config.apps.cli.openshell;
  openshell = pkgs.callPackage ./build { inherit versions; };
in
{
  options = {
    apps.cli.openshell.enable = lib.mkEnableOption "openshell CLI, client for the OpenShell gateway on darkstar (github.com/ai-openshell/openshell)";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ openshell ];
  };
}
