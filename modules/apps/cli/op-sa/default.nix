{
  pkgs,
  config,
  lib,
  globals,
  ...
}:
# 1Password service account for Dustin and opencode on qbert and srv. Never the
# Mac, never Claude Code.
#
#   op-sa <op args>        `op` as the service account, no biometric prompt.
#   op-sa-task "<job>"     hand a secrets job to opencode (agent op-sa, local
#                          model); prints only RESULT: ok or RESULT: failed.
#   op-sa-list [filter]    item metadata only (vault, title, category), for
#                          anyone including Claude Code. No values, no model.
#   op-sa-check <check>    value-free checks (has, fields, paths, refs, same, meta,
#                          vaults), for anyone including Claude Code. No model.
#   op-sa-sshkey           SSH key lifecycle for the automation vault: create
#                          in 1Password, snapshot into gopass (writer host),
#                          place from either (0600, no clobber). Prints only
#                          public fingerprints and keys. No model.
#
# The token lives in its own gopass store, mounted as `op-sa`, encrypted to its
# own GPG key, and synced through a bare repo on srv. Neither the key nor the
# store reaches the Mac or GitHub, unlike secauto. One-time setup:
# extras/helpers/op-sa-store-setup.sh. Full story: extras/docs/secrets.md,
# "1Password service account (op-sa)".
#
# Claude Code is kept out by the dk plugin's guard-secret-commands hook
# (claude-skills): it denies op-sa, the op-sa/ gopass entries, the token
# variable and `opencode --agent op-sa`, and asks Dustin before op-sa-task.
# pi has no such hook or prompt, so op-sa and op-sa-task refuse under its
# PI_CODING_AGENT marker. Advisory, like the CLAUDECODE check.
# The CLAUDECODE check in op-sa is a second, advisory layer only: any process
# running as this user can decrypt the store.
let
  cfg = config.apps.cli.op-sa;

  op-sa = pkgs.writeShellApplication {
    name = "op-sa";
    runtimeInputs = [
      pkgs.gopass
      pkgs._1password-cli
    ];
    text = ''
      if [[ -n "''${CLAUDECODE:-}" ]]; then
        echo "op-sa: refusing to run inside Claude Code; use op-sa-task" >&2
        exit 1
      fi
      if [[ -n "''${PI_CODING_AGENT:-}" ]]; then
        echo "op-sa: refusing to run inside pi" >&2
        exit 1
      fi
      entry=${lib.escapeShellArg cfg.entry}
      # -o prints only the first line. The value never reaches stdout/stderr:
      # it is exported in this process only, which then becomes `op` (exec), so
      # it never sits in argv or in the caller's shell.
      if ! OP_SERVICE_ACCOUNT_TOKEN="$(gopass show -o "$entry" 2>/dev/null)"; then
        echo "op-sa: cannot read gopass entry $entry (store mounted? see op-sa-store-setup.sh)" >&2
        exit 1
      fi
      if [[ -z "$OP_SERVICE_ACCOUNT_TOKEN" ]]; then
        echo "op-sa: gopass entry $entry is empty" >&2
        exit 1
      fi
      export OP_SERVICE_ACCOUNT_TOKEN
      exec op "$@"
    '';
  };

  # Item metadata for anyone, Claude Code included: a fixed jq filter keeps
  # vault, title and category and drops everything else, so no field value
  # can come out. `op item list` returns no field values in the first place;
  # the filter is the guarantee. op's own stderr is dropped and replaced by a
  # fixed message. The filter is a case-insensitive substring match on title.
  op-sa-list = pkgs.writeShellApplication {
    name = "op-sa-list";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      filter="''${1:-}"
      if ! json="$(env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u PI_CODING_AGENT ${op-sa}/bin/op-sa item list --format json 2>/dev/null)"; then
        echo "op-sa-list: op item list failed (run op-sa whoami yourself to see why)" >&2
        exit 1
      fi
      jq -r --arg f "$filter" '
        .[]
        | select(($f == "") or (.title | ascii_downcase | contains($f | ascii_downcase)))
        | [.vault.name, .title, .category] | @tsv
      ' <<<"$json" | sort
    '';
  };

  # Value-free checks: set/empty/missing, same/differs, labels, dates, vault
  # names. The script is op-sa-check.sh beside this file; see its header.
  op-sa-check = pkgs.writeShellApplication {
    name = "op-sa-check";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.gopass
      pkgs.jq
    ];
    text = ''
      OP_SA=${op-sa}/bin/op-sa
    ''
    + builtins.readFile ./op-sa-check.sh;
  };

  # SSH Key items from the automation vault only; see op-sa-sshkey.sh.
  op-sa-sshkey = pkgs.writeShellApplication {
    name = "op-sa-sshkey";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnused
      pkgs.gopass
      pkgs.jq
      pkgs.openssh
    ];
    text = ''
      OP_SA=${op-sa}/bin/op-sa
      GOPASS_WRITER=${if cfg.gopassWriter then "1" else "0"}
    ''
    + builtins.readFile ./op-sa-sshkey.sh;
  };

  # The broker Claude may call (after Dustin approves, via the hook's ask). It
  # runs opencode's op-sa agent and throws all of opencode's output away, so
  # nothing a secret touched can reach the caller. The only output is one
  # fixed line, matched against a closed set, never the model's own text.
  op-sa-task = pkgs.writeShellApplication {
    name = "op-sa-task";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
    ];
    text = ''
      if [[ "$#" -eq 0 ]]; then
        echo 'usage: op-sa-task "<what to do with the 1Password service account>"' >&2
        exit 2
      fi
      if [[ -n "''${PI_CODING_AGENT:-}" ]]; then
        echo "op-sa-task: refusing to run inside pi, which has no approval prompt" >&2
        exit 1
      fi
      task="$*"
      # The approved job runs outside Claude Code's marker, so op-sa accepts it.
      unset CLAUDECODE CLAUDE_CODE_ENTRYPOINT
      base="''${XDG_RUNTIME_DIR:-/tmp}"
      data="$(mktemp -d "$base/op-sa-task.XXXXXX")"
      trap 'rm -rf "$data"' EXIT
      # opencode keeps every session (any value the agent saw) in a sqlite
      # database under XDG_DATA_HOME: point it at this run's 0700 directory,
      # removed on exit. --standalone keeps the shared background service and
      # its data directory out of it.
      export XDG_DATA_HOME="$data" XDG_STATE_HOME="$data/state"
      # No desktop-app biometric prompt from any op call in this job.
      export OP_BIOMETRIC_UNLOCK_ENABLED=false
      prompt="Task: $task

      Use op-sa (the 1Password CLI as the service account) for any 1Password
      access. Never print, echo or summarise a secret value. When done, end your
      reply with exactly one line: RESULT: ok, or RESULT: failed."
      timeout ${toString cfg.taskTimeout} \
        ${pkgs.opencode}/bin/opencode run --standalone --archived \
        --agent op-sa "$prompt" >"$data/out" 2>&1 </dev/null || true
      result="$(sed 's/[`*_]//g; s/^[[:space:]]*//; s/[[:space:]]*$//' "$data/out" |
        grep -E '^RESULT: (ok|failed)$' | tail -n 1 || true)"
      if [[ "$result" == "RESULT: ok" ]]; then
        echo "RESULT: ok"
        exit 0
      fi
      echo "RESULT: failed"
      exit 1
    '';
  };

  # Fast-forward of srv's op-sa clone from the bare repo on the same host.
  op-sa-pull = pkgs.writeShellApplication {
    name = "op-sa-pull";
    runtimeInputs = [ pkgs.git ];
    text = ''
      store=${lib.escapeShellArg cfg.pull.storePath}
      bare=${lib.escapeShellArg cfg.pull.bareRepo}
      if [[ ! -d "$store/.git" ]]; then
        echo "op-sa-pull: $store is not a clone; run op-sa-store-setup.sh" >&2
        exit 2
      fi
      # The user's gitconfig stays out: an insteadOf there could redirect it.
      export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
      origin="$(git -C "$store" remote get-url origin)"
      if [[ "$origin" != "$bare" ]]; then
        echo "op-sa-pull: origin is $origin, expected $bare. Refusing." >&2
        exit 2
      fi
      git -C "$store" pull --ff-only --quiet
    '';
  };

  # Bash rules for the op-sa agent. Everything runs without a prompt because
  # Dustin approved the whole job when op-sa-task asked; `opencode run` has no
  # one to answer an ask. Network clients and environment dumps stay denied,
  # the ways a prompt-injected model could send the token off the machine.
  agentBash = {
    "*" = "allow";
  }
  // lib.genAttrs [
    "curl *"
    "wget *"
    "nc *"
    "ssh *"
    "scp *"
    "rsync *"
    "env"
    "env *"
    "printenv*"
    "op run --no-masking*"
    # A bare `op` has no token, so it falls back to the 1Password desktop app
    # and raises a biometric prompt. Only op-sa (token from gopass) is allowed.
    "op"
    "op *"
  ] (_: "deny");
in
{
  options.apps.cli.op-sa = {
    enable = lib.mkEnableOption "op-sa and op-sa-task: the 1Password service account for Dustin and opencode (qbert and srv only)";

    entry = lib.mkOption {
      type = lib.types.str;
      default = "op-sa/token";
      description = "gopass entry holding the service-account token, inside the op-sa mount.";
    };

    agentModel = lib.mkOption {
      type = lib.types.str;
      example = "ollama/qwen3.6:35b-a3b";
      description = ''
        Model for the opencode op-sa agent, as `<provider>/<model>`. Must be
        served on Dustin's own machines (qbert's Ollama), never a hosted API:
        the agent can see the values it moves.
      '';
    };

    gopassWriter = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        This host writes the secauto gopass store (qbert). Only here does
        `op-sa-sshkey snapshot` copy a key into gopass; readers would push
        unsigned commits that srv's pull refuses.
      '';
    };

    taskTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 900;
      description = "Seconds before op-sa-task gives up on the agent and reports RESULT: failed.";
    };

    pull = {
      enable = lib.mkEnableOption "a timer that fast-forwards this host's op-sa store from the bare repo on the same host (srv)";

      storePath = lib.mkOption {
        type = lib.types.str;
        default = "${globals.user.homeDirectory}/.local/share/gopass/stores/op-sa";
        description = "Working clone of the op-sa store, mounted in gopass as op-sa.";
      };

      bareRepo = lib.mkOption {
        type = lib.types.str;
        default = "${globals.user.homeDirectory}/git/op-sa-store.git";
        description = "Bare repo qbert pushes to; the pull refuses any other origin.";
      };

      interval = lib.mkOption {
        type = lib.types.str;
        default = "5min";
        description = "Time between pulls.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.apps.cli.opencode.enable;
        message = "apps.cli.op-sa needs apps.cli.opencode.enable: op-sa-task runs the opencode op-sa agent.";
      }
    ];

    environment.systemPackages = [
      op-sa
      op-sa-task
      op-sa-list
      op-sa-check
      op-sa-sshkey
    ];

    home-manager.users.${globals.user.name} = {
      programs.opencode.settings.agent.op-sa = {
        description = "1Password service-account jobs (op-sa) on the local model, run by op-sa-task";
        mode = "primary";
        model = cfg.agentModel;
        permission = {
          "*" = "deny";
          bash = agentBash;
          read = "allow";
          glob = "allow";
          grep = "allow";
          todowrite = "allow";
        };
      };

      systemd.user.timers.op-sa-pull = lib.mkIf cfg.pull.enable {
        Unit.Description = "op-sa store pull timer";
        Timer = {
          OnBootSec = "3min";
          OnUnitActiveSec = cfg.pull.interval;
        };
        Install.WantedBy = [ "timers.target" ];
      };

      systemd.user.services.op-sa-pull = lib.mkIf cfg.pull.enable {
        Unit.Description = "Fast-forward the op-sa gopass store from the local bare repo";
        Service = {
          Type = "oneshot";
          ExecStart = "${op-sa-pull}/bin/op-sa-pull";
        };
      };
    };
  };
}
