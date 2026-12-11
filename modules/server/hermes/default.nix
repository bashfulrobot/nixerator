{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.server.hermes;
  docker = "${config.virtualisation.docker.package}/bin/docker";

  # Paths are inside the container (/run/secrets/j5-git is /run/hermes/git).
  signingGitconfig = pkgs.writeText "j5-signing.gitconfig" ''
    [gpg]
    	format = ssh
    [user]
    	signingkey = /run/secrets/j5-git/key
    [commit]
    	gpgsign = true
  '';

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

    ghTokenEnv = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "GH_TOKEN";
      description = ''
        Name of a secretEnvFiles entry whose token logs `gh` in (stored in the
        data dir's home) at each container start. Hermes strips GH_TOKEN and
        GITHUB_TOKEN from every command it runs, so `gh` needs its own login.
      '';
    };

    gitSigningKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/home/dustin/.config/hermes/j5-signing-key";
      description = ''
        Runtime path to an SSH private key J5's git signs commits with. At each
        start it is copied to a tmpfs directory readable only by the container's
        hermes user, next to a signing.gitconfig that the image's /etc/gitconfig
        includes. A missing file leaves J5 committing unsigned. Never a store path.
      '';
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
    assertions = [
      {
        assertion = cfg.ghTokenEnv == null || lib.hasAttr cfg.ghTokenEnv cfg.secretEnvFiles;
        message = "server.hermes.ghTokenEnv must name a secretEnvFiles entry.";
      }
    ];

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
          ++ lib.optional (cfg.secretEnvFiles != { }) "/run/hermes/env:/run/secrets/hermes.env:ro"
          ++ lib.optional (cfg.gitSigningKeyFile != null) "/run/hermes/git:/run/secrets/j5-git:ro";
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
      ''
      # Signing key for J5's git: tmpfs only, uid 10000 only. The image's
      # /etc/gitconfig includes signing.gitconfig, and git skips a missing
      # include, so without the key J5 just commits unsigned.
      + lib.optionalString (cfg.gitSigningKeyFile != null) ''
        rm -rf /run/hermes/git
        install -d -m 0500 -o 10000 -g 10000 /run/hermes/git
        if [ -s ${lib.escapeShellArg cfg.gitSigningKeyFile} ]; then
          install -m 0400 -o 10000 -g 10000 ${lib.escapeShellArg cfg.gitSigningKeyFile} /run/hermes/git/key
          install -m 0444 -o 10000 -g 10000 ${signingGitconfig} /run/hermes/git/signing.gitconfig
        else
          echo "hermes: no git signing key at ${cfg.gitSigningKeyFile}; J5 commits unsigned" >&2
        fi
      '';
      # Refresh gh's stored login from the current token, so a rotation in
      # gopass carries through on restart. Non-fatal: J5 runs without gh.
      postStart = lib.optionalString (cfg.ghTokenEnv != null) ''
        for _ in $(seq 60); do
          [ "$(${docker} inspect -f '{{.State.Running}}' hermes 2>/dev/null)" = true ] && break
          sleep 1
        done
        ${docker} exec -i -u 10000 -e HOME=/opt/data/home hermes \
          env -u GH_TOKEN -u GITHUB_TOKEN sh -c \
          'gh auth login --hostname github.com --git-protocol https --insecure-storage --with-token && gh auth setup-git' \
          < "$CREDENTIALS_DIRECTORY/${cfg.ghTokenEnv}" \
          || echo "hermes: gh login failed; J5 has no GitHub access" >&2
      '';
    };

    # "-" owner: do not undo the ownership the image sets.
    systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0700 - - -" ];

    environment.systemPackages = [ hermesCli ];
  };
}
