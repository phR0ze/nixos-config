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
# ### Bumping
# Point `hermes-agent.url` in flake.nix at a new release tag's commit and run `nix flake lock`.
# Upstream treats Nix as a best-effort platform, so prefer tagged releases over `main` or canaries.
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.dev.hermes;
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
    };
  };

  config = lib.mkIf (cfg.enable) {
    environment.systemPackages = [
      pkgs.hermes-agent                                 # Overlaid in modules/nixpkgs.nix
    ] ++ lib.optional cfg.desktop pkgs.hermes-desktop;

    # Upstream ships `Categories=Utility;`, which lands it in Accessories
    system.xdg.menu.itemOverrides = lib.optional cfg.desktop {
      source = "${pkgs.hermes-desktop}/share/applications/com.nousresearch.hermes.desktop";
      categories = "Development";
    };
  };
}
