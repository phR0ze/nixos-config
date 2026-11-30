# T3 Code
#
# ### Purpose
# - Exposes T3 Code configuration options to the flake
# - Installs the `t3code-desktop` app and `t3` CLI from the local package (see package.nix)
# - `server.enable`: runs the T3 Code server (`t3 serve`) for the admin user, for remote hosts
#
# ### Harnesses
# `harnesses.<name>.enable` picks the coding agents T3 Code may drive. Enabled harnesses become the
# managed policy's `limits.providers.allowedDrivers`, so nothing else can run, and their CLI goes
# on the system PATH where T3 Code finds it:
# - claude/opencode turn on this repo's own modules (`apps.dev.claude` with its sops token
#   wrapper, the patched `apps.dev.opencode`) rather than nixpkgs' builds
# - codex/cursor/kiro/pi install `harnesses.<name>.package` from nixpkgs (cursor/kiro are unfree)
# - grok/muse/fx have no matching nixpkgs package (nixpkgs' grok-cli, muse and fx are unrelated
#   tools): set `package` yourself or T3 Code reports the CLI missing
# - antigravity/acpRegistry need no package: T3 Code downloads Google's managed Antigravity runtime
#   or the chosen ACP Registry agents into ~/.t3 itself
# The T3 Code package's own enableClaude/enableCodex/... flags stay off: they prefix nixpkgs'
# builds onto its PATH, which would shadow this repo's claude/opencode.
#
# ### Telemetry and updates
# Turned off machine-wide with a managed policy at /etc/t3code/policy.json, which the T3 Code
# server enforces for the desktop app, the `t3` CLI and the background service alike, and which
# users can't override. `T3CODE_TELEMETRY_ENABLED=false` is also exported as a fallback.
# - `limits.telemetry = false`: no product usage events (ingest.t3.codes/PostHog) or relay traces
# - `limits.updates.mode = "off"`: never check for updates; nix manages the version
#
# NOTE: T3 Code refuses to start with a policy it can't fully enforce (unknown keys, wrong types),
# so after a version bump verify it with `t3 policy check /etc/t3code/policy.json`.
#
# ### Server
# Upstream's `t3 service install` downloads its own prebuilt T3 Code into ~/.t3 and updates itself,
# bypassing this build, so don't use it. `server.enable` instead declares a systemd user service
# running this package's `t3 serve`. It must be a user service: the server runs agents in
# `systemd-run --user` slices with memory limits. Lingering starts it at boot without a login.
# - Pair a device: run `t3 pair` on the server host, then add the host in the desktop app
# - After a `clu build` that changes T3 Code, restart it: `systemctl --user restart t3code`
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.dev.t3code;
  t3code = pkgs.t3code.override {                       # Overlaid in modules/nixpkgs.nix
    enableCodex = false;
    enableCursor = false;
    enableCursorCli = false;
    enableJujutsu = false;
  };

  # Every harness T3 Code supports: its driver id in the managed policy, the module providing its
  # CLI (claude/opencode) or the nixpkgs package to install (null when there's none to install)
  harnessDefs = {
    claude      = { driver = "claudeAgent"; title = "Claude Code"; module = "claude"; default = true; };
    opencode    = { driver = "opencode"; title = "OpenCode"; module = "opencode"; };
    codex       = { driver = "codex"; title = "Codex"; package = "codex"; };
    cursor      = { driver = "cursor"; title = "Cursor (`cursor-agent`)"; package = "cursor-cli"; };
    grok        = { driver = "grok"; title = "Grok Build (`grok`)"; };
    kiro        = { driver = "kiro"; title = "Kiro (`kiro-cli`)"; package = "kiro-cli"; };
    pi          = { driver = "pi"; title = "Pi"; package = "pi-coding-agent"; };
    muse        = { driver = "muse"; title = "Muse Code (`muse`)"; };
    fx          = { driver = "fx"; title = "fx (`fx`)"; };
    antigravity = { driver = "antigravity"; title = "Antigravity (T3 Code-managed runtime)"; };
    acpRegistry = { driver = "acpRegistry"; title = "ACP Registry agents (installed by T3 Code)"; };
  };
  enabledHarnesses = lib.filterAttrs (name: _: cfg.harnesses.${name}.enable) harnessDefs;
in
{
  options = {
    apps.dev.t3code = {
      enable = lib.mkEnableOption "Install and configure T3 Code";

      harnesses = lib.mapAttrs (name: def: {
        enable = lib.mkOption {
          description = "Let T3 Code run ${def.title} (driver `${def.driver}`) and provide its CLI";
          type = bool;
          default = def.default or false;
        };
      } // lib.optionalAttrs (!(def ? module)) {
        package = lib.mkOption ({
          description = "Package providing the ${def.title} CLI on PATH, or null to provide none";
          type = nullOr package;
          default = if def ? package then pkgs.${def.package} else null;
        } // lib.optionalAttrs (def ? package) {
          defaultText = lib.literalExpression "pkgs.${def.package}";
        });
      }) harnessDefs;

      server = {
        enable = lib.mkEnableOption "Run the T3 Code server (`t3 serve`) as the admin's user service";

        user = lib.mkOption {
          description = ''
            User the server runs as. Nullable so modules/default.nix can forward `host.user.name`
            here - required via an assertion when `server.enable` is set.
          '';
          type = nullOr str;
          default = null;
        };

        port = lib.mkOption {
          description = "Port the server listens on";
          type = port;
          default = 3773;
        };

        lan = lib.mkOption {
          description = ''
            Listen on LAN (and Tailscale) addresses for direct connections from paired devices,
            instead of localhost only. Access is still gated by pairing.
          '';
          type = bool;
          default = true;
        };

        openFirewall = lib.mkOption {
          description = "Open `port` in the firewall for LAN clients (only with `lan`)";
          type = bool;
          default = true;
        };
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enable) {

      assertions = [
        {
          assertion = enabledHarnesses != { };
          message = "apps.dev.t3code needs at least one apps.dev.t3code.harnesses.<name>.enable";
        }
      ];

      # Install supporting packages
      environment.systemPackages = [
        t3code
      ] ++ lib.concatLists (lib.mapAttrsToList (name: def:
        lib.optional (!(def ? module) && cfg.harnesses.${name}.package != null)
          cfg.harnesses.${name}.package
      ) enabledHarnesses);

      environment.etc."t3code/policy.json".text = builtins.toJSON {
        schemaVersion = 1;
        organization = "NixOS";                         # Shown in Settings as "Managed by NixOS"
        limits = {
          telemetry = false;
          updates.mode = "off";
        } // lib.optionalAttrs (enabledHarnesses != { }) {
          providers.allowedDrivers = lib.mapAttrsToList (_: def: def.driver) enabledHarnesses;
        };
      };

      environment.sessionVariables.T3CODE_TELEMETRY_ENABLED = "false";
    })

    (lib.mkIf (cfg.enable && cfg.harnesses.claude.enable) {
      apps.dev.claude.enable = true;
    })

    (lib.mkIf (cfg.enable && cfg.harnesses.opencode.enable) {
      apps.dev.opencode.enable = true;
    })

    (lib.mkIf (cfg.enable && cfg.server.enable) {
      assertions = [
        {
          assertion = cfg.server.user != null;
          message = "apps.dev.t3code.server.user must be set when apps.dev.t3code.server.enable is enabled";
        }
      ];

      # Start the user manager at boot so the server runs without anyone logged in
      users.users = lib.optionalAttrs (cfg.server.user != null) {
        ${cfg.server.user}.linger = true;
      };

      systemd.user.services.t3code = {
        description = "T3 Code server";
        wantedBy = [ "default.target" ];
        unitConfig.ConditionUser = toString cfg.server.user;
        # Agents need the user's tools: claude/opencode, git, systemd-run, sudo wrappers
        path = [ "/run/wrappers" "/etc/profiles/per-user/${toString cfg.server.user}" "/run/current-system/sw" ];
        environment.T3CODE_TELEMETRY_ENABLED = "false";
        serviceConfig = {
          ExecStart = lib.concatStringsSep " " ([
            "${t3code}/bin/t3" "serve"
            "--port" (toString cfg.server.port)
          ] ++ lib.optional cfg.server.lan "--lan");
          # Agents share the unit's cgroup; one being OOM-killed must not stop the server
          OOMPolicy = "continue";
          Restart = "always";
          RestartSec = 5;
        };
      };

      networking.firewall.allowedTCPPorts =
        lib.optional (cfg.server.lan && cfg.server.openFirewall) cfg.server.port;
    })
  ];
}
