{
  config,
  globals,
  inputs,
  lib,
  pkgs,
  secrets,
  secretsLib,
  versions,
  ...
}:

let
  cfg = config.apps.cli.notes;

  # Weave's login password. It is edited in 1Password (`weave-notes`, nixerator
  # vault), snapshotted into gopass, and rendered into the off-store secrets
  # file by `just render-secrets`; weave-password.service then copies it into a
  # root-only file in /run that systemd reads as the unit's EnvironmentFile.
  # The value never reaches Nix eval or the world-readable store
  # (extras/docs/secrets.md, "Accessing in modules").
  weaveSecretPath = [
    "weave"
    "password"
  ];
  weaveSecretFilter = ".${lib.concatStringsSep "." weaveSecretPath}";
  weaveSecretRef = "op://nixerator/weave-notes/password";
  # Presence guard only: whether the key exists, never its value.
  hasWeaveSecret = lib.hasAttrByPath weaveSecretPath secrets;
  weaveEnvFile = "/run/weave/env";
  weaveEnvironmentFile = if cfg.weave.passwordSecret then weaveEnvFile else cfg.weave.passwordFile;

  secretsFile = secretsLib.file globals;

  # Rendered as a unit rather than an activation script (the usual shape for
  # installValue) for two reasons: it re-renders on every weave start, so a
  # rotated password lands with `systemctl restart weave`; and a missing or
  # empty value stops it here with one explanatory message, so weave is never
  # started. Without it a missing EnvironmentFile would fail weave's own start
  # job, which Restart=on-failure would then retry every 10 seconds.
  #
  # The value lands verbatim after `WEAVE_PASSWORD=`, and systemd parses an
  # environment file with shell-like quoting, so keep the password to letters
  # and digits (no quotes, backslashes or `#`).
  weavePassword = pkgs.writeShellScript "weave-password" ''
    set -euo pipefail
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:"$PATH"
    if ! ${pkgs.jq}/bin/jq -e ${lib.escapeShellArg "(${weaveSecretFilter} // \"\") | length > 0"} ${lib.escapeShellArg secretsFile} >/dev/null 2>&1; then
      echo "weave-password: ${weaveSecretFilter} is missing or empty in ${secretsFile}." >&2
      echo "weave-password: add ${weaveSecretRef} in 1Password, 'just import-secrets-to-gopass', 'just render-secrets', then 'systemctl start weave'." >&2
      echo "weave-password: refusing to start Weave without a login password." >&2
      exit 1
    fi
    ${secretsLib.installValue {
      jq = "${pkgs.jq}/bin/jq";
      inherit secretsFile;
      path = weaveSecretFilter;
      dest = weaveEnvFile;
      mode = "0600";
      prefix = "WEAVE_PASSWORD=";
      suffix = "\n";
    }}
  '';

  # Weave binds listenAddress at startup, so the address has to exist first.
  # `After=tailscaled.service` orders the start but does not wait for the
  # address: a switch that restarts tailscaled starts Weave while tailscale0 is
  # still bare, the bind fails with "Cannot assign requested address (os error
  # 99)", and the switch reports `weave.service failed` (exit 4) even though
  # Restart=on-failure brings it back 10 seconds later. Any interface counts,
  # not just tailscale0, so the loopback default is satisfied on the first pass.
  weaveWaitForAddress = pkgs.writeShellScript "weave-wait-for-address" ''
    set -euo pipefail
    # Pinned to the two store paths it needs: nothing is taken from the
    # inherited PATH.
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.iproute2
      ]
    }
    address=${lib.escapeShellArg cfg.weave.listenAddress}
    for _ in $(seq 60); do
      case " $(ip -4 -o addr show) " in
      *" inet $address/"*) exit 0 ;;
      esac
      sleep 1
    done
    echo "weave-wait-for-address: $address is on no interface after 60s." >&2
    echo "weave-wait-for-address: the tailnet address comes up with tailscaled; check 'systemctl status tailscaled' and 'tailscale status'." >&2
    exit 1
  '';

  markless = pkgs.callPackage ./build/markless.nix { inherit versions; };
  weave = pkgs.callPackage ./build/weave.nix { inherit versions; };

  # The scripts are plain portable bash so the macOS port can copy cfg/ as is.
  # writeShellApplication adds the NixOS-side PATH and runs shellcheck at
  # build time.
  script =
    name: runtimeInputs:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      runtimeEnv = {
        NOTES_DIR = cfg.root;
        NOTES_SHARE = "${./cfg}";
      };
      text = builtins.readFile (./cfg + "/${name}.bash");
    };

  notesOpen = script "notes-open" [ markless ];
  notes = script "notes" [
    pkgs.zk
    pkgs.fzf
    pkgs.bat
    pkgs.fuzzel
    notesOpen
  ];
  notesNew = script "notes-new" [
    pkgs.zk
    pkgs.fzf
    notesOpen
  ];
  notesInit = script "notes-init" [ pkgs.coreutils ];
  notesMedia = script "notes-media" [
    pkgs.coreutils
    pkgs.wl-clipboard
  ];
  notesWeaveMedia = script "notes-weave-media" [
    pkgs.coreutils
    pkgs.findutils
  ];
in
{
  options.apps.cli.notes = {
    enable = lib.mkEnableOption "plain-markdown notes system (zk, markless, fzf picker, Weave)";

    root = lib.mkOption {
      type = lib.types.str;
      default = globals.paths.notes;
      description = "Notes root. Plain folders of markdown, each with its own media/ folder.";
    };

    weave = {
      enable = lib.mkEnableOption "Weave, the zk web frontend, for reading notes from a phone or tablet";

      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        example = "100.74.137.95";
        description = ''
          Address Weave binds to. Set it to this host's Tailscale IP so only the
          tailnet can reach it. Weave has no TLS: use `tailscale serve` for HTTPS.
        '';
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 8000;
        description = "Weave listen port. Opened on tailscale0 only.";
      };

      passwordFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "/home/dustin/.config/weave/env";
        description = ''
          Path to an env file containing `WEAVE_PASSWORD=...`, read by systemd.
          Without it Weave disables login and anyone who can reach the port can
          read and edit every note. The file lives outside the Nix store.

          Use `passwordSecret` instead on a host whose secrets come from
          `render-secrets`; this option is for a hand-managed file.
        '';
      };

      passwordSecret = lib.mkEnableOption ''
        the Weave login, with the password taken from the rendered secrets file
        (`${weaveSecretFilter}`, from `${weaveSecretRef}`).
        weave-password.service writes `WEAVE_PASSWORD=<value>` to
        ${weaveEnvFile} (root, 0600) before each Weave start, so the value
        never enters Nix eval or the Nix store. While the secret is missing or
        empty that unit fails with an explanatory message and Weave does not
        start, so the notebook is never served unauthenticated. Mutually
        exclusive with `passwordFile`
      '';
    };

    keybind = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Bind SUPER+CTRL+N to the fuzzel note launcher in Hyprland. Needs the
        hyprflake module, so it is off by default. (SUPER+N and SUPER+SHIFT+N
        are taken by hyprflake for notifications and the DMS notepad.)
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      environment.systemPackages = [
        markless
        notes
        notesInit
        notesMedia
        notesNew
        notesOpen
        notesWeaveMedia
        pkgs.bat
        pkgs.fuzzel
        pkgs.fzf
        pkgs.ripgrep
        pkgs.zk
      ]
      ++ lib.optional cfg.weave.enable weave;

      home-manager.users.${globals.user.name} = {
        home.sessionVariables = {
          NOTES_DIR = cfg.root;
          ZK_NOTEBOOK_DIR = cfg.root;
        };

        # Create the hierarchy on every activation. notes-init never overwrites.
        home.activation.notesInit = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          ${notesInit}/bin/notes-init >/dev/null
        '';
      };
    })

    # Separate element: a leaf-level mkIf would still define the hyprflake
    # attribute and break evaluation on a host without the hyprflake module.
    (lib.mkIf (cfg.enable && cfg.keybind) {
      home-manager.users.${globals.user.name}.hyprflake.hyprland.extraLua."notes" = ''
        hl.bind("SUPER + CTRL + N",
          hl.dsp.exec_cmd("${notes}/bin/notes -l"))
      '';
    })

    (lib.mkIf (cfg.enable && cfg.weave.enable) {
      assertions = [
        {
          assertion = !(cfg.weave.passwordSecret && cfg.weave.passwordFile != null);
          message = ''
            apps.cli.notes.weave: set either passwordSecret (the rendered
            secrets file) or passwordFile (a hand-managed env file), not both.
          '';
        }
      ];

      warnings =
        lib.optional
          (
            cfg.weave.passwordFile == null
            && !cfg.weave.passwordSecret
            && cfg.weave.listenAddress != "127.0.0.1"
          )
          ''
            apps.cli.notes.weave has no password and listens on ${cfg.weave.listenAddress}:
            every device that can reach that address can read and edit all notes.
            Set apps.cli.notes.weave.passwordSecret = true.
          ''
        ++ lib.optional (cfg.weave.passwordSecret && !hasWeaveSecret) ''
          apps.cli.notes.weave.passwordSecret is on but ${weaveSecretFilter} is not in
          ${secretsFile}: Weave will not start. Add ${weaveSecretRef} in 1Password,
          then run `just import-secrets-to-gopass` and `just render-secrets`.
        '';

      # Weave serves <root> as a zk notebook. Its images are flattened into
      # <root>/media by notes-weave-media (before each start and every 2 minutes).
      systemd = {
        services = {
          notes-weave-media = {
            description = "Flatten per-folder media into the Weave attachment directory";
            serviceConfig = {
              Type = "oneshot";
              User = globals.user.name;
              ExecStart = "${notesWeaveMedia}/bin/notes-weave-media";
            };
          };

          # RequiredBy + Before on weave.service, the same shape as
          # weave-password: every weave start pulls a fresh wait, and a host
          # whose address never arrives fails here with one message instead of
          # looping on a failed bind. No RemainAfterExit, so a later weave
          # restart (a switch that restarts tailscaled, or Restart=on-failure)
          # runs the wait again rather than trusting a result from last boot.
          # After=tailscaled.service keeps it from polling while tailscaled is
          # still stopped during that switch.
          weave-wait-for-address = {
            description = "Wait for the address Weave binds to";
            requiredBy = [ "weave.service" ];
            before = [ "weave.service" ];
            after = [ "tailscaled.service" ];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = weaveWaitForAddress;
              # It reads the interface list and nothing else: no notebook, no
              # network sockets, no privileges. AF_NETLINK is what `ip` needs,
              # and with an empty CapabilityBoundingSet under a normal user it
              # carries no CAP_NET_ADMIN, so an address, a route or a link
              # cannot be changed through it.
              User = globals.user.name;
              Group = "users";
              RestrictAddressFamilies = [ "AF_NETLINK" ];
              CapabilityBoundingSet = "";
              NoNewPrivileges = true;
              ProtectSystem = "strict";
              ProtectHome = "tmpfs";
              PrivateTmp = true;
              PrivateDevices = true;
              ProtectKernelTunables = true;
              ProtectKernelModules = true;
              ProtectControlGroups = true;
              RestrictNamespaces = true;
              LockPersonality = true;
              SystemCallFilter = [ "@system-service" ];
            };
          };

          weave = {
            description = "Weave notes web frontend";
            wantedBy = [ "multi-user.target" ];
            after = [
              "network-online.target"
              "tailscaled.service"
            ];
            wants = [ "network-online.target" ];
            environment = {
              ZK_NOTEBOOK_DIR = cfg.root;
              WEAVE_ATTACHMENTS = "media";
              WEAVE_HOST = cfg.weave.listenAddress;
              WEAVE_PORT = toString cfg.weave.port;
            };
            serviceConfig = {
              User = globals.user.name;
              Group = "users";
              ExecStartPre = "${notesWeaveMedia}/bin/notes-weave-media";
              ExecStart = "${weave}/bin/weave";
              # The Tailscale address does not exist until tailscaled is up.
              Restart = "on-failure";
              RestartSec = 10;
              # Weave is a network-facing web app that runs as the login user.
              # Confine it to the notebook: the rest of $HOME (~/.ssh, the
              # rendered secrets file) is hidden behind an empty tmpfs.
              ProtectHome = "tmpfs";
              BindPaths = [ cfg.root ];
              ReadWritePaths = [ cfg.root ];
              ProtectSystem = "strict";
              PrivateTmp = true;
              PrivateDevices = true;
              NoNewPrivileges = true;
              ProtectKernelTunables = true;
              ProtectKernelModules = true;
              ProtectControlGroups = true;
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_INET6"
                "AF_UNIX"
              ];
              RestrictNamespaces = true;
              LockPersonality = true;
              SystemCallFilter = [ "@system-service" ];
              CapabilityBoundingSet = "";
            }
            // lib.optionalAttrs (weaveEnvironmentFile != null) {
              # Read by the manager before the sandbox applies, so a root-only
              # file outside ProtectHome is fine.
              EnvironmentFile = weaveEnvironmentFile;
            };
          };
        };

        timers.notes-weave-media = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "2min";
          };
        };
      };

      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ cfg.weave.port ];
    })

    # Separate element for the same reason as the keybind block above: it must
    # not define systemd.services.weave-password on a host that leaves
    # passwordSecret off.
    (lib.mkIf (cfg.enable && cfg.weave.enable && cfg.weave.passwordSecret) {
      # RequiredBy + Before on weave.service, so a missing password fails this
      # unit and weave is never started. No RemainAfterExit: each weave start
      # pulls a fresh render.
      systemd.services.weave-password = {
        description = "Materialize the Weave login password for weave.service";
        requiredBy = [ "weave.service" ];
        before = [ "weave.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = weavePassword;
        };
      };
    })
  ];
}
