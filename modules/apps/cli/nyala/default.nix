{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

let
  cfg = config.apps.cli.nyala;
  # The flake's package wraps nyala with a pinned Chromium (CHROME_PATH), so no
  # browser needs to be installed separately on a Nix host.
  nyala = inputs.nyala.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  options = {
    apps.cli.nyala.enable = lib.mkEnableOption "nyala - terminal web browser over headless Chromium (github.com/wimpysworld/nyala)";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ nyala ];
  };
}
