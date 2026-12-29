# Codex CLI
#
# `settings` supplies machine-wide defaults in /etc/codex/config.toml. Codex's user and project
# configuration take precedence, so login, trusted projects and interactive settings stay writable
# in ~/.codex. Settings are stored in the Nix store and must not contain secrets.
# `pkgs.codex` comes from the newer nixpkgs-unstable pin in modules/nixpkgs.nix.
# Global instructions are copied to each user's ~/.codex/AGENTS.md, like Claude's CLAUDE.md.
# The four personal skills are linked into ~/.codex/skills for Codex to discover.
{ config, lib, pkgs, ... }:
let
  cfg = config.apps.dev.codex;
  toml = pkgs.formats.toml { };
in
{
  options.apps.dev.codex = {
    enable = lib.mkEnableOption "Install and configure Codex CLI";

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = pkgs.codex;
      defaultText = lib.literalExpression "pkgs.codex";
      description = "Codex CLI package to install, or null to provide it separately";
    };

    settings = lib.mkOption {
      type = toml.type;
      default = { };
      example = lib.literalExpression ''{ model_reasoning_effort = "high"; }'';
      description = ''
        Machine-wide Codex defaults, overridden by user and project configuration.
        Do not put secrets here: the generated file is in the Nix store.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    apps.dev.codex.settings = {
      model = lib.mkDefault "gpt-6.2-sol";
      model_reasoning_effort = lib.mkDefault "medium";
    };

    environment.systemPackages = lib.optional (cfg.package != null) cfg.package
      ++ lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.bubblewrap;
    files.user.".codex/AGENTS.md".copy = ./include/AGENTS.md;
    files.user.".codex/skills/catchup".link = ./include/skills/catchup;
    files.user.".codex/skills/define".link = ./include/skills/define;
    files.user.".codex/skills/docs".link = ./include/skills/docs;
    files.user.".codex/skills/markdown".link = ./include/skills/markdown;
    environment.etc."codex/config.toml" = lib.mkIf (cfg.settings != { }) {
      source = toml.generate "codex-config.toml" cfg.settings;
    };
  };
}
