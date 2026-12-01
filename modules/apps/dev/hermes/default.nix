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
#   the CLI, the TUI and the desktop app (Settings -> Appearance lists skins next to its themes).
#   Picking another theme in the app lasts until the next activation or login puts `skin` back.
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

    apps.dev.hermes.settings = lib.mkIf (cfg.skin != null) {
      display.skin = lib.mkDefault cfg.skin;
    };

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
