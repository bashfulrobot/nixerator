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
        Mounted at /opt/data: config, sessions, memory and skills. The image takes ownership of it on start.
      '';
    };

    memory = lib.mkOption {
      type = lib.types.str;
      default = "3g";
      description = "Container memory cap. srv also hosts the darkstar VMs.";
    };

    registryLogin = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            registry = lib.mkOption {
              type = lib.types.str;
              example = "ghcr.io";
            };
            username = lib.mkOption { type = lib.types.str; };
            passwordFile = lib.mkOption {
              type = lib.types.str;
              description = "Runtime path to the registry token. Never a store path.";
            };
          };
        }
      );
      default = null;
      description = "Credentials for pulling a private image. Null for a public one.";
    };

    secretEnvFiles = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        ANTHROPIC_API_KEY = "/run/hermes-secrets/ANTHROPIC_API_KEY";
      };
      description = ''
        Env var name to a runtime file holding its value. Each file is read
        through LoadCredential at unit start and passed to the container, so
        values never reach the nix store. Never a store path. A rotated value
        needs a unit restart.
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
          login = lib.mkIf (cfg.registryLogin != null) {
            inherit (cfg.registryLogin) registry username passwordFile;
          };
          cmd = [
            "gateway"
            "run"
          ];
          # No published ports, no Docker socket. The secrets file is mounted
          # read-only for Hermes' `secrets.command` source: in gateway mode
          # Hermes gives tool commands and MCP servers only values from its
          # .env or a secret source, never from the container environment.
          volumes = [
            "${cfg.dataDir}:/opt/data"
          ]
          ++ lib.optional (cfg.secretEnvFiles != { }) "/run/hermes/env:/run/secrets/hermes.env:ro";
          extraOptions = [
            "--memory=${cfg.memory}"
            "--pids-limit=1024"
            "--shm-size=1g"
          ];
          environmentFiles = lib.optional (cfg.secretEnvFiles != { }) "/run/hermes/env";
        };
      };
    };

    systemd.services.docker-hermes = lib.mkIf (cfg.secretEnvFiles != { }) {
      serviceConfig = {
        LoadCredential = lib.mapAttrsToList (name: path: "${name}:${path}") cfg.secretEnvFiles;
        RuntimeDirectory = "hermes";
        RuntimeDirectoryMode = "0700";
      };
      preStart = ''
        umask 077
        : > /run/hermes/env
      ''
      + lib.concatMapStrings (name: ''
        printf '%s=%s\n' ${name} "$(<"$CREDENTIALS_DIRECTORY/${name}")" >> /run/hermes/env
      '') (lib.attrNames cfg.secretEnvFiles)
      # Readable by the container's `hermes` user (uid 10000) only.
      + ''
        chown 10000:10000 /run/hermes/env
        chmod 0400 /run/hermes/env
      '';
    };

    # "-" owner: do not undo the ownership the image sets.
    systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0700 - - -" ];

    environment.systemPackages = [ hermesCli ];
  };
}
