# Antigravity CLI
# Google's terminal coding agent, the replacement for Gemini CLI on personal Google AI plans
#
# ### Details
# - Installs the `antigravity-cli` package, whose binary is `agy`, from nixpkgs-unstable (see
#   modules/nixpkgs.nix)
# - Log in with `agy login`; settings live in ~/.gemini
# - Nix manages the version: the CLI's own updater is switched off, and don't run `agy update`
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }:
let
  cfg = config.apps.dev.antigravity;
in
{
  options = {
    apps.dev.antigravity = {
      enable = lib.mkEnableOption "Install the Antigravity CLI (agy)";
    };
  };

  config = lib.mkIf (cfg.enable) {
    environment.systemPackages = [ pkgs.antigravity-cli ];
    environment.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
  };
}
