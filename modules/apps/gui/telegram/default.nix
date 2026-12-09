{
  lib,
  pkgs,
  config,
  ...
}:

let
  cfg = config.apps.gui.telegram;
in
{
  options = {
    apps.gui.telegram.enable = lib.mkEnableOption "Telegram Desktop messaging application";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkgs.telegram-desktop ];
  };
}
