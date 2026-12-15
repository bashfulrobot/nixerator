{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.server.hermes;
  docker = "${config.virtualisation.docker.package}/bin/docker";

  # `ssh <name>` inside J5. Host keys are learned on first connect and kept in
  # J5's persistent home (~/.ssh/known_hosts); a changed one is refused.
  sshConfig = pkgs.writeText "j5-ssh.conf" (
    lib.concatStrings (
      lib.mapAttrsToList (name: h: ''
        Host ${name}
          HostName ${h.hostName}
          User ${h.user}
          IdentityFile /run/secrets/j5-ssh/${name}
          IdentitiesOnly yes
          StrictHostKeyChecking accept-new
      ''
      + lib.optionalString (h.port != null) "  Port ${toString h.port}\n"
      + lib.optionalString (h.proxyJump != null) "  ProxyJump ${h.proxyJump}\n"
      ) cfg.sshHosts
    )
  );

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

    kubeconfigFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Runtime path to J5's kubeconfig (its own ServiceAccount, no Secret read;
        see homelab docs/j5-access.md). Copied at each start to tmpfs and mounted
        read-only at ~/.kube/config for the container's hermes user. A missing file
        only disables kubectl.
      '';
    };

    gwsCredentials = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        work = "/home/dustin/.config/hermes/j5-gws-work.json";
      };
      description = ''
        Account name to a runtime path holding `gws auth export` credentials for a
        Google account J5 may read. At each start the files are copied to a tmpfs
        directory readable only by the container's hermes user and mounted
        read-only at /run/secrets/j5-gws/<name>.json. J5 picks an account per
        command with GOOGLE_WORKSPACE_CLI_CREDENTIALS_FILE. A missing file only
        disables that account. Never a store path.
      '';
    };

    sshHosts = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              keyFile = lib.mkOption {
                type = lib.types.str;
                description = "Runtime path to this host's private key. Never a store path.";
              };
              hostName = lib.mkOption {
                type = lib.types.str;
                default = name;
              };
              user = lib.mkOption {
                type = lib.types.str;
                default = "dustin";
              };
              port = lib.mkOption {
                type = lib.types.nullOr lib.types.port;
                default = null;
              };
              proxyJump = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Another sshHosts name to jump through.";
              };
            };
          }
        )
      );
      default = { };
      description = ''
        Hosts J5 can `ssh <name>` into, one key per host. Keys are copied at
        each start to a tmpfs directory readable only by the container's hermes
        user; a missing key only breaks that host. The ssh config is a store
        file mounted at /etc/ssh/ssh_config.d/j5.conf.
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
          ++ lib.optional (cfg.gitSigningKeyFile != null) "/run/hermes/git:/run/secrets/j5-git:ro"
          ++ lib.optional (cfg.kubeconfigFile != null) "/run/hermes/kube/config:/opt/data/home/.kube/config:ro"
          ++ lib.optional (cfg.gwsCredentials != { }) "/run/hermes/gws:/run/secrets/j5-gws:ro"
          ++ lib.optionals (cfg.sshHosts != { }) [
            "/run/hermes/ssh:/run/secrets/j5-ssh:ro"
            "${sshConfig}:/etc/ssh/ssh_config.d/j5.conf:ro"
          ];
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
      ''
      # kubeconfig for kubectl. ~/.kube is owned by hermes so kubectl can keep its
      # discovery cache; the file itself is a read-only mount.
      + lib.optionalString (cfg.kubeconfigFile != null) ''
        rm -rf /run/hermes/kube
        install -d -m 0500 -o 10000 -g 10000 /run/hermes/kube
        install -d -m 0700 -o 10000 -g 10000 ${lib.escapeShellArg "${cfg.dataDir}/home"} ${lib.escapeShellArg "${cfg.dataDir}/home/.kube"}
        if [ -s ${lib.escapeShellArg cfg.kubeconfigFile} ]; then
          install -m 0400 -o 10000 -g 10000 ${lib.escapeShellArg cfg.kubeconfigFile} /run/hermes/kube/config
        else
          : > /run/hermes/kube/config
          echo "hermes: no kubeconfig at ${cfg.kubeconfigFile}; kubectl disabled" >&2
        fi
      ''
      # Google logins for gws: one file per account, same handling as the signing key.
      + lib.optionalString (cfg.gwsCredentials != { }) (
        ''
          rm -rf /run/hermes/gws
          install -d -m 0500 -o 10000 -g 10000 /run/hermes/gws
        ''
        + lib.concatStrings (
          lib.mapAttrsToList (name: file: ''
            if [ -s ${lib.escapeShellArg file} ]; then
              install -m 0400 -o 10000 -g 10000 ${lib.escapeShellArg file} /run/hermes/gws/${name}.json
            else
              echo "hermes: no gws credentials for ${name} at ${file}; J5 cannot read that account" >&2
            fi
          '') cfg.gwsCredentials
        )
      )
      # Per-host SSH keys, same handling as the signing key.
      + lib.optionalString (cfg.sshHosts != { }) (
        ''
          rm -rf /run/hermes/ssh
          install -d -m 0500 -o 10000 -g 10000 /run/hermes/ssh
        ''
        + lib.concatStrings (
          lib.mapAttrsToList (name: h: ''
            if [ -s ${lib.escapeShellArg h.keyFile} ]; then
              install -m 0400 -o 10000 -g 10000 ${lib.escapeShellArg h.keyFile} /run/hermes/ssh/${name}
            else
              echo "hermes: no ssh key for ${name} at ${h.keyFile}; J5 cannot reach it" >&2
            fi
          '') cfg.sshHosts
        )
      );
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
