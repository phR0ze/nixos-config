# Hermes Agent
#
# ### Purpose
# - Exposes Hermes Agent configuration options to the flake
# - Installs the `hermes` CLI (`hermes`, `hermes-agent`, `hermes-acp`) and, with `desktop`, the
#   Hermes Desktop Electron app, from Nous Research's own flake (the `hermes-agent` input, overlaid
#   in modules/nixpkgs.nix)
#
# ### Why not upstream's modules
# The flake's NixOS module only runs Hermes as a system service under its own user and can't run
# the desktop app; its Home Manager module can, but this repo doesn't use Home Manager. Hermes is a
# one-person agent, so it's installed like any other app and configured per user in ~/.hermes with
# `hermes setup` (provider, model, API keys) - nothing is written to the Nix store.
#
# ### Updates and telemetry
# Nothing to lock down, unlike T3 Code:
# - The Nix build stamps itself `updateMechanism = "external"`, so the desktop's updater reports
#   "Updates are managed by the package owner" and never downloads its own copy; bump the
#   `hermes-agent` flake input instead
# - Hermes collects no telemetry or analytics (upstream FAQ); API calls only go to the configured
#   LLM provider
#
# ### Declarative config
# `settings` is config.yaml as Nix, deep-merged into every user's ~/.hermes/config.yaml on each
# activation and login by upstream's own merge script (nix/configMergeScript.nix, the same one its
# NixOS module uses): keys set here win, every other key - `hermes config set`, the desktop's
# settings panes, `hermes setup` - is kept. Removing a key here leaves its last value on disk.
# - Secrets (API keys) don't belong in `settings`; it lands in the Nix store
# - `skins` are copied to ~/.hermes/skins/<name>.yaml and `skin` sets `display.skin`, which themes
#   the CLI and the TUI
# - Skin format: see website/docs/user-guide/features/skins.md upstream; skins/tokyo-night.yaml is
#   Tokyo Night Storm, matching T3 Code's theme
#
# The desktop app keeps its display preferences (theme, light/dark mode, layout, tips and tours
# seen) in ~/.hermes/ui-preferences.json, mirrored into its localStorage; `display.skin` is only
# its fallback when that file has no theme. `uiPreferences` sets keys in that file on each
# activation and login through Hermes's own writer (hermes_cli/ui_preferences.py: per-key merge
# under its lock, so open windows follow within seconds), and `skin` also sets the desktop theme
# key there. Keys not set here are left alone. A theme picked in the app lasts until the next
# activation or login puts it back; set `uiPreferences."hermes-desktop-theme-v2" = null` to stop.
# - Keys are the app's localStorage names (`hermes.desktop.*`, `hermes-desktop-*`); values are
#   strings. Read ~/.hermes/ui-preferences.json after changing something in the app to find one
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

  # null entries are option-level "leave it alone", not deletes, so they never reach the file
  uiPreferences = lib.filterAttrs (_: v: v != null) cfg.uiPreferences;
  uiPreferencesJson = pkgs.writeText "hermes-ui-preferences.json" (builtins.toJSON uiPreferences);

  # Hermes's own store writer, run on the Python env Hermes itself runs on
  writeUiPreferences = pkgs.writeText "hermes-write-ui-preferences.py" ''
    import json, sys
    from hermes_cli.ui_preferences import write_preferences
    with open(sys.argv[1]) as f:
        write_preferences(json.load(f))
  '';
in
{
  options = {
    apps.dev.hermes = {
      enable = lib.mkEnableOption "Install and configure Hermes Agent";

      desktop = lib.mkOption {
        description = "Also install the Hermes Desktop app, otherwise only the CLI";
        type = bool;
        default = true;
      };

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

      uiPreferences = lib.mkOption {
        description = ''
          Desktop app display preferences set in ~/.hermes/ui-preferences.json, by the app's
          localStorage key; null leaves a key to the app. `skin` sets `hermes-desktop-theme-v2`.
        '';
        type = attrsOf (nullOr str);
        default = { };
        example = lib.literalExpression ''{ "hermes-desktop-mode-v1" = "dark"; }'';
      };
    };
  };

  config = lib.mkIf (cfg.enable) {
    environment.systemPackages = [
      pkgs.hermes-agent                                 # Overlaid in modules/nixpkgs.nix
    ] ++ lib.optional cfg.desktop pkgs.hermes-desktop;

    # Upstream ships `Categories=Utility;`, which lands it in Accessories
    # TEMP: test change to preview T3's diff view - remove me
    system.xdg.menu.itemOverrides = lib.optional cfg.desktop {
      source = "${pkgs.hermes-desktop}/share/applications/com.nousresearch.hermes.desktop";
      categories = "Development";
    };

    apps.dev.hermes.settings = lib.mkMerge [
      {
        # Skip the desktop's first-run setup chat: its accent pick is saved in the app's own
        # storage and would override `display.skin` (see the header's Declarative config section)
        onboarding.run = lib.mkDefault false;
        onboarding.profile_build = lib.mkDefault "off";   # No "build a profile" offer on first message

        # No local usage metrics collected or uploaded to Nous. `offer_version` (OFFER_VERSION in
        # hermes_cli/observability/shared_metrics_consent.py) marks the "No thanks" as answered;
        # without it the desktop keeps showing its "Share usage stats?" strip. Bump it if Hermes does.
        telemetry.shared_metrics.enabled = lib.mkDefault false;
        telemetry.shared_metrics.send = lib.mkDefault false;
        telemetry.shared_metrics.offer_version = lib.mkDefault 2;
      }
      (lib.mkIf (cfg.skin != null) {
        display.skin = lib.mkDefault cfg.skin;
      })
    ];

    apps.dev.hermes.uiPreferences = lib.mkIf (cfg.skin != null) {
      "hermes-desktop-theme-v2" = lib.mkDefault cfg.skin;
    };

    # 0700 matches what Hermes gives ~/.hermes when it creates it first
    files.user = lib.mapAttrs' (name: src: lib.nameValuePair ".hermes/skins/${name}.yaml" {
      copy = src;
      dirmode = "0700";
    }) cfg.skins;

    # Runs as each user on every activation (for logged-in users) and at login
    system.userActivationScripts.hermes-config = lib.mkIf (cfg.settings != { } || uiPreferences != { }) ''
      install -d -m 0700 "$HOME/.hermes"
      ${lib.optionalString (cfg.settings != { }) ''
        ${mergeConfig} ${settingsJson} "$HOME/.hermes/config.yaml"
      ''}
      ${lib.optionalString (uiPreferences != { }) ''
        HERMES_HOME="$HOME/.hermes" ${pkgs.hermes-agent.hermesVenv}/bin/python3 ${writeUiPreferences} ${uiPreferencesJson}
      ''}
    '';
  };
}
