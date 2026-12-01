{
  config,
  lib,
  pkgs,
  versions,
  ...
}:

let
  cfg = config.apps.cli.inso;
  inso = pkgs.callPackage ./build { inherit versions; };
in
{
  options = {
    apps.cli.inso.enable = lib.mkEnableOption "inso - Insomnia CLI (github.com/Kong/insomnia)";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ inso ];
  };
}
