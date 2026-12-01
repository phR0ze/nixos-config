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
# ### Managed policy
# `policy.*` is written to the machine-wide /etc/t3code/policy.json `limits`, which the T3 Code
# server enforces for the desktop app, the `t3` CLI and the background service alike, and which
# users can't override. Defaults lock T3 Code down to a local desktop app:
# - `telemetry = false`: no product usage events (ingest.t3.codes/PostHog) or relay traces.
#   `T3CODE_TELEMETRY_ENABLED=false` is also exported as a fallback
# - `updates = "off"`: never check for updates; nix manages the version
# - `clients`: only the desktop app, plus whatever `server.enable` needs to accept (see option)
# - `connect = false`: no T3 Connect cloud relay into this machine
# - `previewTunnel = false`: no client reaches this machine's loopback ports through previews
# - `webhookTasks = false`: no inbound webhook-triggered agent runs
# - `browserCookieImport = false`: never read the keyring's Chromium key or browser cookies
# `clients` and `connect` only limit what this machine's server accepts: the desktop app can still
# pair with and drive a T3 Code server on another host.
#
# NOTE: T3 Code refuses to start with a policy it can't fully enforce (unknown keys, wrong types),
# so after a version bump verify it with `t3 policy check /etc/t3code/policy.json`.
#
# ### Keybindings
# `keybindings` are merged into each user's ~/.t3/userdata/keybindings.json on every activation and
# login, by `key`: a declared rule replaces all rules with that key, and every other rule (T3 Code's
# seeded defaults, shortcuts set in Settings → Keybindings) is kept. T3 Code watches the file, so
# the change applies without a restart. The defaults make Ctrl+Up/Down step to the thread above or
# below in the sidebar's order (`thread.previous`/`thread.next`, not `navigation.back`/`forward`,
# which follow visit history), everywhere (also in text boxes and the terminal, where those keys
# lose their own meaning). Ctrl+Tab/Ctrl+Shift+Tab switch between recently used threads like
# browser tabs (`thread.recent`/`thread.recentReverse`, from this repo's patch 0002): one press
# flips to the previous thread, holding Ctrl and pressing again walks further back (Shift reverses),
# and releasing Ctrl settles on that thread. Rebinding one of these keys in the app lasts
# until the next activation or login. Dropping a rule from this option doesn't remove it from the
# file: the merge only adds and replaces, so delete the old rule in the app or the file.
#
# ### Thread auto settle
# `autoSettleAfterDays` replaces upstream's 7 day default for settling idle threads out of the
# sidebar; null (the default here) never auto settles. It's an unlocked policy default, so a value
# chosen in the app (globally or per project) overrides it.
#
# ### Theme
# `theme.files` are custom themes copied (T3 Code ignores symlinked theme files) to every user's
# ~/.t3/userdata/themes/<id>.json, where the server publishes them to its clients. `theme.id`
# becomes the policy's `settings.defaultTheme`, which each client applies once per change: picking
# another theme in the app still wins. It only themes this machine's server - a client connected to
# another host gets that host's theme.
# - Theme file format: `name`, `appearance` and `canvas`/`accent` seeds T3 Code derives a palette
#   from, plus optional `colors` overrides (see themes/tokyo-night.json, Tokyo Night Storm)
# - Try a theme live before committing it: `t3 theme set ./my-theme.json`, `t3 theme clear` to undo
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

  # Declared shortcuts as T3 Code stores them: no `when` key when it applies everywhere
  keybindingsJson = pkgs.writeText "t3code-keybindings.json" (builtins.toJSON
    (map (b: { inherit (b) key command; } // lib.optionalAttrs (b.when != null) { inherit (b) when; })
      cfg.keybindings));

  # Themes shipped with T3 Code; custom theme ids may not reuse them
  builtInThemes = [ "t3-chat" "grove" "ocean" "ember" "iris" ];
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

      # Each maps to the same-named key in the managed policy's `limits` (see the header)
      policy = {
        telemetry = lib.mkOption {
          description = "Allow product analytics and T3 Connect relay traces";
          type = bool;
          default = false;
        };

        updates = lib.mkOption {
          description = ''
            Self-update mode: `auto` checks and installs when a user asks, `off` never checks
          '';
          type = enum [ "auto" "off" ];
          default = "off";
        };

        clients = lib.mkOption {
          description = ''
            Clients this machine's T3 Code server accepts, or null for no restriction:
            `desktop` (the desktop app's own backend), `local-browser` (a loopback-only server
            opened in a browser here) and `remote` (anything off this machine: LAN, Tailscale,
            pairing links, T3 Connect). The default also admits what `server.enable` runs as:
            `remote` with `server.lan`, `local-browser` without.
          '';
          type = nullOr (nonEmptyListOf (enum [ "desktop" "local-browser" "remote" ]));
          default = [ "desktop" ]
            ++ lib.optional cfg.server.enable (if cfg.server.lan then "remote" else "local-browser");
          defaultText = lib.literalExpression ''
            [ "desktop" ] ++ lib.optional cfg.server.enable
              (if cfg.server.lan then "remote" else "local-browser")
          '';
        };

        connect = lib.mkOption {
          description = "Allow T3 Connect, the hosted relay that reaches this machine remotely";
          type = bool;
          default = false;
        };

        previewTunnel = lib.mkOption {
          description = "Allow the preview tunnel, which lets clients reach this machine's loopback ports";
          type = bool;
          default = false;
        };

        webhookTasks = lib.mkOption {
          description = "Allow scheduled tasks to be triggered by inbound webhooks";
          type = bool;
          default = false;
        };

        browserCookieImport = lib.mkOption {
          description = ''
            Allow the desktop app to import cookies from local browsers into its preview browser
            (reads Chromium's cookie key from the keyring); agents driving the preview would then
            act with those logins
          '';
          type = bool;
          default = false;
        };
      };

      # See the header's Keybindings section
      keybindings = lib.mkOption {
        description = ''
          Shortcuts merged into each user's ~/.t3/userdata/keybindings.json on activation and
          login. Each replaces every rule in the file with the same `key`, other rules are kept.
          Keys use T3 Code's spelling (`mod`, `ctrl`, `shift`, `alt`, `arrowleft`, `f6`, ...).
        '';
        type = listOf (submodule {
          options = {
            key = lib.mkOption { type = str; description = "Shortcut, e.g. `ctrl+arrowup`"; };
            command = lib.mkOption { type = str; description = "Command id, e.g. `thread.next`"; };
            when = lib.mkOption {
              type = nullOr str;
              default = null;
              description = "Context condition, e.g. `!terminalFocus`; null applies everywhere";
            };
          };
        });
        default = [
          { key = "ctrl+arrowup"; command = "thread.previous"; }
          { key = "ctrl+arrowdown"; command = "thread.next"; }
          # Commands added by patches/0002-feat-thread-recent-switching.patch
          { key = "ctrl+tab"; command = "thread.recent"; }
          { key = "ctrl+shift+tab"; command = "thread.recentReverse"; }
        ];
      };

      autoSettleAfterDays = lib.mkOption {
        description = ''
          Days of inactivity before T3 Code settles a thread out of the sidebar, or null to never
          auto settle. Becomes the policy's unlocked `settings.sidebarAutoSettleAfterDays` default
          (upstream's is 7), so a value picked in the app or per project still wins.
        '';
        type = nullOr (ints.between 1 90);
        default = null;
      };

      # See the header's Theme section
      theme = {
        id = lib.mkOption {
          description = ''
            Default theme: `""` for the stock theme, a built-in (${lib.concatStringsSep ", " builtInThemes})
            or a `theme.files` id; null leaves it to the app
          '';
          type = nullOr str;
          default = "tokyo-night";
        };

        files = lib.mkOption {
          description = "Custom themes by id, copied to ~/.t3/userdata/themes/<id>.json";
          type = attrsOf path;
          default = { tokyo-night = ./themes/tokyo-night.json; };
          defaultText = lib.literalExpression "{ tokyo-night = ./themes/tokyo-night.json; }";
        };
      };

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
        # T3 Code accepts any defaultTheme string and silently never applies an unknown one
        {
          assertion = cfg.theme.id == null || cfg.theme.id == ""
            || lib.elem cfg.theme.id builtInThemes || cfg.theme.files ? ${cfg.theme.id};
          message = "apps.dev.t3code.theme.id \"${toString cfg.theme.id}\" must be \"\", a built-in "
            + "theme (${lib.concatStringsSep ", " builtInThemes}) or an apps.dev.t3code.theme.files id";
        }
        # The id rules T3 Code's theme watcher enforces, otherwise it skips the file
        {
          assertion = lib.all (id: builtins.match "[a-z0-9][a-z0-9-]{0,47}" id != null
            && !(lib.elem id ([ "system" "light" "dark" ] ++ builtInThemes))) (lib.attrNames cfg.theme.files);
          message = "apps.dev.t3code.theme.files ids must be lowercase letters, digits and hyphens "
            + "(max 48) and not a built-in theme or system/light/dark";
        }
      ];

      # Install supporting packages
      environment.systemPackages = [
        t3code
      ] ++ lib.concatLists (lib.mapAttrsToList (name: def:
        lib.optional (!(def ? module) && cfg.harnesses.${name}.package != null)
          cfg.harnesses.${name}.package
      ) enabledHarnesses);

      environment.etc."t3code/policy.json".text = builtins.toJSON ({
        schemaVersion = 1;
        organization = "NixOS";                         # Shown in Settings as "Managed by NixOS"
        limits = {
          inherit (cfg.policy) telemetry connect previewTunnel webhookTasks browserCookieImport;
          updates.mode = cfg.policy.updates;
        } // lib.optionalAttrs (cfg.policy.clients != null) {
          inherit (cfg.policy) clients;
        } // lib.optionalAttrs (enabledHarnesses != { }) {
          providers.allowedDrivers = lib.mapAttrsToList (_: def: def.driver) enabledHarnesses;
        };
        settings = {
          sidebarAutoSettleAfterDays = { value = cfg.autoSettleAfterDays; locked = false; };
        } // lib.optionalAttrs (cfg.theme.id != null) {
          defaultTheme = { value = cfg.theme.id; locked = false; };
        };
      });

      # Real files, not links: T3 Code opens theme files with O_NOFOLLOW. 0700 matches what T3 Code
      # gives ~/.t3/userdata when it creates it first.
      files.user = lib.mapAttrs' (id: src: lib.nameValuePair ".t3/userdata/themes/${id}.json" {
        copy = src;
        dirmode = "0700";
      }) cfg.theme.files;

      # Merge rather than own the file: T3 Code rewrites it atomically (replacing any link) and
      # seeds it with its defaults on first start. Until it exists there's nothing to merge into;
      # the next activation or login applies the rules.
      system.userActivationScripts.t3code-keybindings = lib.mkIf (cfg.keybindings != [ ]) ''
        f="$HOME/.t3/userdata/keybindings.json"
        if [ -f "$f" ]; then
          tmp="$(mktemp "$f.XXXXXX")"
          if ${pkgs.jq}/bin/jq --slurpfile want ${keybindingsJson} \
              '($want[0] | map(.key)) as $keys | map(select(.key as $k | $keys | index($k) | not)) + $want[0]' \
              "$f" > "$tmp" && ! cmp -s "$tmp" "$f"; then
            mv "$tmp" "$f"
          else
            rm -f "$tmp"
          fi
        fi
      '';

      environment.sessionVariables = lib.mkIf (!cfg.policy.telemetry) {
        T3CODE_TELEMETRY_ENABLED = "false";
      };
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
        # The server refuses to start in an auth mode the policy's clients don't admit
        (let needed = if cfg.server.lan then "remote" else "local-browser"; in {
          assertion = cfg.policy.clients == null || lib.elem needed cfg.policy.clients;
          message = "apps.dev.t3code.policy.clients must include \"${needed}\" for the server "
            + "(server.lan = ${lib.boolToString cfg.server.lan}), or T3 Code refuses to start";
        })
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
        environment = lib.optionalAttrs (!cfg.policy.telemetry) { T3CODE_TELEMETRY_ENABLED = "false"; };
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
