# Hermes Agent
#
# ### Purpose
# - Exposes Hermes Agent configuration options to the flake
# - Installs the `hermes` CLI (`hermes`, `hermes-agent`, `hermes-acp`) from Nous Research's own
#   flake (the `hermes-agent` input, overlaid in modules/nixpkgs.nix). `hermes` opens the TUI (the
#   Ink interface bundled in the same package) rather than the classic REPL; `hermes --cli` still
#   gets the REPL
# - The Hermes Desktop app isn't installed: T3 Code covers that role
#
# ### Why not upstream's modules
# The flake's NixOS module only runs Hermes as a system service under its own user; its Home Manager
# module runs it per user, but this repo doesn't use Home Manager. Hermes is a one-person agent, so
# it's installed like any other app and configured per user in ~/.hermes: `settings` below for
# everything declarative, `hermes setup` for the provider, model and API keys.
#
# ### Updates and telemetry
# - The Nix build stamps itself `updateMechanism = "external"`, so Hermes never updates itself;
#   bump the `hermes-agent` flake input instead
# - Shared usage metrics are off by default (see the settings below); API calls otherwise only go
#   to the configured LLM provider
#
# ### Declarative config
# `settings` is config.yaml as Nix, deep-merged into every user's ~/.hermes/config.yaml on each
# activation and login by upstream's own merge script (nix/configMergeScript.nix, the same one its
# NixOS module uses): keys set here win, every other key - `hermes config set`, `/skin` and other
# TUI commands, `hermes setup` - is kept. Removing a key here leaves its last value on disk.
# - Secrets (API keys) don't belong in `settings`; it lands in the Nix store
# - `skins` are copied to ~/.hermes/skins/<name>.yaml and `skin` sets `display.skin`, which themes
#   the TUI and the CLI. A `/skin` switch lasts until the next activation or login puts it back
# - Skin format: see website/docs/user-guide/features/skins.md upstream; skins/tokyo-night.yaml is
#   Tokyo Night Storm, matching T3 Code's theme
#
# ### Bumping
# Point `hermes-agent.url` in flake.nix at a new release tag's commit and run `nix flake lock`.
# Upstream treats Nix as a best-effort platform, so prefer tagged releases over `main` or canaries.
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, inputs, ... }: with lib.types;
let
  cfg = config.apps.dev.hermes;
  settingsJson = pkgs.writeText "hermes-settings.json" (builtins.toJSON cfg.settings);
  mergeConfig = import "${inputs.hermes-agent}/nix/configMergeScript.nix" { inherit pkgs; };
in
{
  options = {
    apps.dev.hermes = {
      enable = lib.mkEnableOption "Install and configure Hermes Agent";

      # See the header's Declarative config section
      settings = lib.mkOption {
        description = ''
          Hermes configuration as Nix, deep-merged into ~/.hermes/config.yaml: these keys win,
          keys set at runtime are kept. Not for secrets - it lands in the Nix store.
        '';
        type = (pkgs.formats.json { }).type;
        default = { };
        example = lib.literalExpression ''{ model.default = "anthropic/claude-sonnet-4"; }'';
      };

      skin = lib.mkOption {
        description = "Default skin (`display.skin`): a built-in or a `skins` name; null leaves it to Hermes";
        type = nullOr str;
        default = "tokyo-night";
      };

      skins = lib.mkOption {
        description = "Custom skins by name, copied to ~/.hermes/skins/<name>.yaml";
        type = attrsOf path;
        default = { tokyo-night = ./skins/tokyo-night.yaml; };
        defaultText = lib.literalExpression "{ tokyo-night = ./skins/tokyo-night.yaml; }";
      };
    };
  };

  config = lib.mkIf (cfg.enable) {
    environment.systemPackages = [
      pkgs.hermes-agent                                 # Overlaid in modules/nixpkgs.nix
    ];

    apps.dev.hermes.settings = lib.mkMerge [
      {
        # `hermes` and `hermes chat` open the TUI; `--cli` still picks the classic REPL
        display.interface = lib.mkDefault "tui";

        onboarding.profile_build = lib.mkDefault "off";   # No "build a profile" offer on first message

        # No local usage metrics collected or uploaded to Nous. `offer_version` (OFFER_VERSION in
        # hermes_cli/observability/shared_metrics_consent.py) marks the "No thanks" as answered;
        # without it Hermes asks again. Bump it if Hermes does.
        telemetry.shared_metrics.enabled = lib.mkDefault false;
        telemetry.shared_metrics.send = lib.mkDefault false;
        telemetry.shared_metrics.offer_version = lib.mkDefault 2;
      }
      (lib.mkIf (cfg.skin != null) {
        display.skin = lib.mkDefault cfg.skin;
      })
    ];

    # 0700 matches what Hermes gives ~/.hermes when it creates it first
    files.user = lib.mapAttrs' (name: src: lib.nameValuePair ".hermes/skins/${name}.yaml" {
      copy = src;
      dirmode = "0700";
    }) cfg.skins;

    # Runs as each user on every activation (for logged-in users) and at login
    system.userActivationScripts.hermes-config = lib.mkIf (cfg.settings != { }) ''
      install -d -m 0700 "$HOME/.hermes"
      ${mergeConfig} ${settingsJson} "$HOME/.hermes/config.yaml"
    '';
  };
}
