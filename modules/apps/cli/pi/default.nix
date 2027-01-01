{
  globals,
  lib,
  pkgs,
  config,
  inputs,
  ...
}:

let
  cfg = config.apps.cli.pi;

  # The local server, when this host runs one. `or` because srv imports modules
  # one by one and has no ollama module.
  ollama = config.apps.cli.ollama or { enable = false; };
  localModel = if ollama.enable then ollama.defaultOpencodeModel else null;

  mkModel =
    id:
    {
      inherit id;
      contextWindow = globals.ai.contextLength;
      maxTokens = globals.ai.outputLimit;
    }
    # Pi only sends a thinking level to models marked `reasoning`, and ollama
    # rejects one for a model that cannot think. gpt-oss cannot turn it off.
    // lib.optionalAttrs (!lib.elem id globals.ai.noThinkingModels) {
      reasoning = true;
      thinkingLevelMap = {
        off = if lib.hasPrefix "gpt-oss" id then null else "none";
        minimal = null;
      };
    };

  mkProvider = name: url: models: {
    inherit name;
    baseUrl = "${url}/v1";
    api = "openai-completions";
    # Ollama ignores it, but pi hides models of a provider without a key.
    apiKey = "ollama";
    compat = {
      supportsDeveloperRole = false;
      supportsReasoningEffort = true;
    };
    models = map mkModel models;
  };

  providers =
    lib.optionalAttrs (localModel != null) {
      ollama = mkProvider "Ollama (local)" "http://${ollama.host}:${toString ollama.port}" (
        [ localModel ] ++ ollama.extraOpencodeModels
      );
    }
    // lib.optionalAttrs cfg.remoteOllama.enable {
      ollama-remote =
        mkProvider "Ollama (remote, Tailscale)"
          "http://${cfg.remoteOllama.host}:${toString cfg.remoteOllama.port}"
          ([ cfg.remoteOllama.model ] ++ cfg.remoteOllama.extraModels);
    };

  # Pi rewrites settings.json itself, so it cannot be a store symlink. Only the
  # two default-model keys are nix's; activation merges them into the file.
  defaults =
    if cfg.remoteOllama.enable then
      {
        defaultProvider = "ollama-remote";
        defaultModel = cfg.remoteOllama.model;
      }
    else if localModel != null then
      {
        defaultProvider = "ollama";
        defaultModel = localModel;
      }
    else
      null;

  # llm-agents, which tracks pi releases closely.
  pi = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.pi;

  # opencode denies every skill, so pi starts with --no-skills. Its subcommands
  # have to come first on the command line, so they are passed through as is.
  # The store copy cannot self-update, so the version check is skipped too.
  wrappedPi = pkgs.writeShellScriptBin "pi" ''
    export PI_SKIP_VERSION_CHECK=1
    # op-sa refuses on this marker. pi sets it too; set here so that does not
    # depend on upstream keeping the name.
    export PI_CODING_AGENT=true
    case "''${1:-}" in
      install | remove | uninstall | update | list | config | auth | mcp)
        exec ${pi}/bin/pi "$@"
        ;;
    esac
    exec ${pi}/bin/pi --no-skills "$@"
  '';
in
{
  options.apps.cli.pi = {
    enable = lib.mkEnableOption "the pi coding agent (https://pi.dev)";

    remoteOllama = {
      enable = lib.mkEnableOption "a remote Ollama server (qbert over Tailscale) as the default pi provider";

      host = lib.mkOption {
        type = lib.types.str;
        example = "100.74.137.95";
        description = "Tailscale address of the host running apps.cli.ollama with serveOnTailscale.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 11434;
        description = "Port the remote Ollama listens on.";
      };

      model = lib.mkOption {
        type = lib.types.str;
        description = "Model the remote server has pulled; becomes the pi default.";
      };

      extraModels = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Further models on the remote server, listed in pi's model picker.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home-manager.users.${globals.user.name} =
      { lib, config, ... }:
      {
        home = {
          packages = [ wrappedPi ];

          file.".pi/agent/models.json" = lib.mkIf (providers != { }) {
            text = builtins.toJSON { inherit providers; };
          };

          activation.piDefaultModel = lib.mkIf (defaults != null) (
            lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              settings="${config.home.homeDirectory}/.pi/agent/settings.json"
              run mkdir -p "$(dirname "$settings")"
              [ -s "$settings" ] || run cp --no-preserve=mode ${pkgs.writeText "pi-settings-empty.json" "{}"} "$settings"
              if [ -s "$settings" ]; then
                tmp="$(mktemp)"
                if ${pkgs.jq}/bin/jq '. + ${builtins.toJSON defaults}' "$settings" > "$tmp"; then
                  run cp "$tmp" "$settings"
                else
                  echo "pi: $settings is not valid JSON, default model left alone" >&2
                fi
                rm -f "$tmp"
              fi
            ''
          );
        };
      };
  };
}
