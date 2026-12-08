{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.server.hermes;

  # `hermes` on the host runs the CLI inside the gateway container, so chat,
  # `hermes auth` and `hermes gateway setup` all share its state.
  hermesCli = pkgs.writeShellScriptBin "hermes" ''
    tty=-i
    [ -t 0 ] && tty=-it
    exec /run/wrappers/bin/sudo ${config.virtualisation.docker.package}/bin/docker \
      exec "$tty" hermes hermes "$@"
  '';
in
{
  options.server.hermes = {
    enable = lib.mkEnableOption "Hermes Agent (NousResearch) in a Docker container";

    image = lib.mkOption {
      type = lib.types.str;
      # v0.23.6, the stable channel on 2026-12-07. Pinned by digest.
      default = "nousresearch/hermes-agent:v0.23.6@sha256:0baca7f8fc79c3cac0b06d3537e8d2e98b5ee1283f2d7d73a763d42cabfa579b";
      description = "Image to run. Bump tag and digest together.";
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/hermes";
      description = ''
        Mounted at /opt/data: config, sessions, memory, skills and the Claude
        OAuth token. The image takes ownership of it on start.
      '';
    };

    memory = lib.mkOption {
      type = lib.types.str;
      default = "3g";
      description = "Container memory cap. srv also hosts the darkstar VMs.";
    };

    claudeTokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Runtime path to a `claude setup-token` value. Passed to the container as
        CLAUDE_CODE_OAUTH_TOKEN for the Claude subscription plugin. Never a
        store path. A rotated value needs a unit restart.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation = {
      docker = {
        enable = true;
        # Same reason as server.nanoclaw: keep bridged VM traffic forwarding.
        daemon.settings.ip-forward-no-drop = lib.mkDefault true;
      };
      oci-containers = {
        backend = lib.mkDefault "docker";
        containers.hermes = {
          inherit (cfg) image;
          cmd = [
            "gateway"
            "run"
          ];
          # No published ports, no Docker socket, no other host paths.
          volumes = [ "${cfg.dataDir}:/opt/data" ];
          extraOptions = [
            "--memory=${cfg.memory}"
            "--pids-limit=1024"
            "--shm-size=1g"
          ];
          environmentFiles = lib.optional (cfg.claudeTokenFile != null) "/run/hermes/env";
        };
      };
    };

    systemd.services.docker-hermes = lib.mkIf (cfg.claudeTokenFile != null) {
      serviceConfig = {
        LoadCredential = [ "claude-token:${toString cfg.claudeTokenFile}" ];
        RuntimeDirectory = "hermes";
        RuntimeDirectoryMode = "0700";
      };
      preStart = ''
        umask 077
        printf 'CLAUDE_CODE_OAUTH_TOKEN=%s\n' \
          "$(<"$CREDENTIALS_DIRECTORY/claude-token")" > /run/hermes/env
      '';
    };

    # "-" owner: do not undo the ownership the image sets.
    systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0700 - - -" ];

    environment.systemPackages = [ hermesCli ];
  };
}
