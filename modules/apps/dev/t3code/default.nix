# T3 Code
#
# ### Purpose
# - Exposes T3 Code configuration options to the flake
# - Installs the `t3` CLI and, with `desktop.enable`, the desktop app from the local package (see
#   package.nix)
# - `server.enable`: runs the T3 Code server (`t3 serve`) for the admin user
# - Both are on by default, set one to false for the other roles
#
# ### Roles
# - Both (default): the server runs the threads and the app is a client paired with it (`t3 pair`,
#   once, adding http://127.0.0.1:3773 in the app). Only one backend can own ~/.t3 - the app quits
#   when another does - so its local environment is switched off
# - Desktop (`server.enable = false`): the app runs its own backend, which stops with the app
# - Headless (`desktop.enable = false`): only the `t3` CLI and the server
#
# ### Harnesses
# `harnesses.<name>.enable` picks the coding agents T3 Code may drive. Enabled harnesses become the
# managed policy's `limits.providers.allowedDrivers`, so nothing else can run, and their CLI goes
# on the system PATH where T3 Code finds it. Claude and Codex are enabled by default:
# - claude/codex/opencode/antigravity turn on this repo's own modules (`apps.dev.claude` with its sops
#   token wrapper, the patched `apps.dev.opencode`, `apps.dev.antigravity` with a new enough `agy`)
#   rather than nixpkgs' builds
# - cursor/kiro/pi install `harnesses.<name>.package` from nixpkgs (cursor/kiro are unfree)
# - `harnesses.codex.package` forwards to `apps.dev.codex.package` for compatibility
# - grok/muse/fx have no matching nixpkgs package (nixpkgs' grok-cli, muse and fx are unrelated
#   tools): set `package` yourself or T3 Code reports the CLI missing
# - acpRegistry needs no package: T3 Code downloads the chosen ACP Registry agents into ~/.t3 itself
# - antigravity must also be enabled and signed in under Settings → Providers. Don't install the
#   managed runtime offered there: once in ~/.t3/tools it wins over the `agy` on PATH
# The T3 Code package's own enableClaude/enableCodex/... flags stay off: they prefix nixpkgs'
# builds onto its PATH, which would shadow this repo's claude/opencode.
#
# ### Managed policy
# `policy.*` and `sharing.*` are written to the machine-wide /etc/t3code/policy.json, which the T3
# Code server enforces for the desktop app, the `t3` CLI and the background service alike, and which
# users can't override. The `policy.*` defaults lock down what T3 Code does on its own:
# - `telemetry = false`: no product usage events (ingest.t3.codes/PostHog) or relay traces.
#   `T3CODE_TELEMETRY_ENABLED=false` is also exported as a fallback
# - `updates = "off"`: never check for updates; nix manages the version
# - `webhookTasks = false`: no inbound webhook-triggered agent runs
# - `browserCookieImport = false`: never read the keyring's Chromium key or browser cookies
#
# ### Sharing
# How other devices reach this machine. Nix wins over the app's Settings → Sharing & access:
# - `lan`: direct connections from paired devices, over plain HTTP. A paired device is effectively a
#   shell as the user: default pairings include terminal and file access. The server drops peers
#   outside private networks, but the desktop app's own backend doesn't: name `lan.interfaces` on
#   hosts with a public interface. Public Wi-Fi counts as a private network and nothing is encrypted,
#   so on a roaming laptop don't pair or connect other devices over networks you don't trust
# - `tailscale`: HTTPS on the tailnet through Tailscale Serve. Logging in and granting the user
#   operator permission (`tailscale set --operator`) stay manual
# - `connect`: T3 Connect's cloud relay. This build lacks upstream's relay and Clerk values, so this
#   only lifts the policy block
# - `previewTunnel`: lets paired clients reach this machine's loopback ports
# - `guestLinks`: shared thread links. `linkedEnvironments`: agents on one linked machine use another
# The last three are locked settings. LAN and Tailscale aren't policy settings: the server gets
# flags, and the desktop app's launcher merges them into ~/.t3/userdata/desktop-settings.json on
# every start, so an in-app toggle lasts until the next launch. These only limit what this machine
# accepts: the desktop app can still pair with and drive a T3 Code server on another host.
#
# `linkedEnvironments` also serves this machine at `https://<subdomain>.<hostname>.<zone>`
# (e.g. `t3.homelab.example.com`) through its own Caddy: T3 Code refuses links over plain http
# except to loopback or a tailnet. `<hostname>.<zone>` is its own Caddy zone with a
# `*.<hostname>.<zone>` wildcard cert from DNS-01 in the parent zone, so the parent's Cloudflare
# token covers it. Caddy proxies to loopback, so nothing travels unencrypted off the host. A host
# that only links out to others (e.g. a roaming laptop with no stable address) sets
# `linkedEnvironments.serve = false` and needs none of this. Each served host needs:
# - Zones (`host.network.domains`) and the zone's Cloudflare token in its secrets (see Caddy's notes)
# - A LAN DNS answer for the name pointing at itself: AdGuard's `*.<primary zone>` rewrite sends
#   every name to the AdGuard host, so other hosts need an exact rewrite in
#   `host.services.native.adguardhome.dnsRewrites` (exact rules win over the wildcard)
# - Links made to the https address, not the `http://<ip>:<port>` the app finds on the LAN
#
# The policy's accepted `clients` are derived: `desktop` with the app, `remote` when anything pairs
# with this machine (LAN, Tailscale or the server, which can't mint pairing links without it, even
# for this machine's own app) and `local-browser` for a server bound to loopback, which the policy
# then no longer enforces: `--host 127.0.0.1` does.
#
# NOTE: T3 Code refuses to start with a policy it can't fully enforce (unknown keys, wrong types),
# so after a version bump verify it with `t3 policy check /etc/t3code/policy.json`.
#
# ### Devices
# `devices.enable` turns on Settings → Devices: the Device panel streams emulators and USB-connected
# Android phones beside a thread, and with `devices.agents.enable` agents drive them through T3
# Code's `device_*` tools and `agent-device`. Both toggles and the first-run device setup are
# unlocked policy defaults, like `autoSettleAfterDays`: they stay changeable in the app (and per
# project for agent access), and a value already saved in the user's settings wins over Nix's. With
# `devices.enable` off nothing is set, so the app's own toggle still works without the tooling below.
# iOS Simulators need macOS, so on NixOS only Android is local; a Mac can still be added as an SSH
# device source in the app.
# - npm goes on the server's and the desktop app's PATH (not the system's): T3 Code installs its
#   pinned expo-device-hub and agent-device versions with it into ~/.t3 from the npm registry
# - `devices.android.enable` turns on `apps.dev.android` with its emulator, the host's one Android
#   SDK shared with Flutter and the shell (platforms, system image, AVD and `kvm` are configured
#   there), passes its ANDROID_HOME to the server and the app, and adds ffmpeg with libx264 for
#   emulator video (SERVE_EMU_FFMPEG)
# - Restart the server after a deploy that changes this (see Server)
# - Live video needs HTTPS or localhost: clients over plain-HTTP LAN get still images
#
# ### Keybindings
# `keybindings` are merged into each user's ~/.t3/userdata/keybindings.json on every activation and
# login, by `key`: a declared rule replaces all rules with that key, and every other rule (T3 Code's
# seeded defaults, shortcuts set in Settings → Keybindings) is kept. T3 Code watches the file, so
# the change applies without a restart. The app uses this machine's file when paired with this
# machine's server (patch 0008; upstream uses the first server connected). The defaults make
# Ctrl+Up/Down step to the thread above or
# below in the sidebar's order (`thread.previous`/`thread.next`, not `navigation.back`/`forward`,
# which follow visit history), wrapping around at either end of the list (patch 0007), everywhere
# (also in text boxes and the terminal, where those keys lose their own meaning). Ctrl+Tab switches between the chat and the right panel
# (`rightPanel.switch`, from this repo's patch 0002): it moves focus when they're side by side, hides
# a panel that covers the chat (maximized) and shows a hidden one again. Ctrl+Left/Right step through
# the open right panel's tabs, wrapping around (`rightPanel.previousTab`/`nextTab`, from patch 0009):
# from anywhere in the panel, its terminals included, and from outside text boxes or an empty message
# box. Elsewhere, such as in a message being written, they still move by word. F2 renames the open thread in a dialog
# (`thread.rename`, from patch 0006) wherever focus is, except in a terminal, whose programs use F2
# themselves. Ctrl+Shift+1 to 9 open the Nth thread of the sidebar's Working section
# (`thread.jumpWorking.N`, from patch 0010), expanded or not, like upstream's Ctrl+1 to 9 over the
# whole list. The Usage page keeps Ctrl+Shift+1 to 4 for its periods: those rules are spelled `mod+`,
# so the merge doesn't replace them. Ctrl+N only starts threads, and reaches the program in a focused
# terminal: opening another terminal, as a tab in the right panel or in the drawer, moves from it to
# Ctrl+Shift+T, which still reopens the last closed panel tab outside terminals. Those two must be
# told apart by `terminalFocus`, the reopen handler doesn't know `rightPanelFocus` and both would run.
# Ctrl+Shift+C clears the open thread's conversation without asking (`thread.clear`, from patch
# 0016) outside terminals, where it still copies; spelled `mod+`, it replaces upstream's rule copying
# the thread's reference (its PR link, or a link that pastes as a thread chip), which moves to
# Ctrl+Alt+C.
# Ctrl+Q (hold or press twice to quit) is hardcoded in the desktop app, not a rule here; patch 0011
# passes it to a focused terminal's program, such as Vim, and it still quits from anywhere else.
# Rebinding one of these keys in the app lasts until the next activation or login.
# Dropping a rule from this option doesn't remove it from the file: the merge only adds and replaces,
# so delete the old rule in the app or the file. The exception is `retiredCommands`, commands this
# repo's patches used to add, whose rules are removed as T3 Code would report them as invalid.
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
#   from, plus optional `colors` overrides and custom `css` (see themes/tokyo-night.json, Tokyo
#   Night Storm)
# - tokyo-night's `css` gives sidebar threads two lines: icon and thread name, then the project in
#   an outlined chip and, at the right, the muted host. Its rules match rows by position, so recheck
#   the sidebar after a T3 Code bump
# - Activation overwrites the copies, so a change made only in ~/.t3 is lost on the next deploy
# - Try a theme live before committing it: `t3 theme set ./my-theme.json`, `t3 theme clear` to undo
#
# ### Server
# Upstream's `t3 service install` downloads its own prebuilt T3 Code into ~/.t3 and updates itself,
# bypassing this build, so don't use it. `server.enable` instead declares a systemd user service
# running this package's `t3 serve`. It must be a user service: the server runs agents in
# `systemd-run --user` slices with memory limits. Lingering starts it at boot without a login.
# - Pair a device: run `t3 pair` on the server host, then add the host in the desktop app. Links
#   expire after 5 minutes
# - With the app too (both roles), quit it before the first deploy or the server can't take over
#   ~/.t3; it retries until the app is closed
# - After a `clu build` that changes T3 Code, restart it: `systemctl --user restart t3code`
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.apps.dev.t3code;
  t3code = pkgs.t3code.override {                       # Overlaid in modules/nixpkgs.nix
    enableCodex = false;
    enableCursor = false;
    enableCursorCli = false;
    enableJujutsu = false;
  };

  inherit (cfg) sharing;
  desktopBackend = cfg.desktop.enable && !cfg.server.enable;    # The app runs the threads itself

  # Clients the policy accepts (see the header's Sharing section)
  clients = lib.optional cfg.desktop.enable "desktop"
    ++ lib.optional (sharing.lan.enable || sharing.tailscale.enable || cfg.server.enable) "remote"
    ++ lib.optional (cfg.server.enable && !sharing.lan.enable) "local-browser";

  # Headless hosts get the CLI without the app's launcher and desktop entry
  t3Cli = pkgs.runCommand "t3-${t3code.version}" { } ''
    mkdir -p $out/bin $out/share
    ln -s ${t3code}/bin/t3 $out/bin/t3
    for dir in bash-completion fish zsh; do
      ln -s ${t3code}/share/$dir $out/share/$dir
    done
  '';

  # See the header's Devices section
  inherit (cfg) devices;
  android = devices.enable && devices.android.enable;

  # What the server, and the desktop app's own backend, need for devices. ANDROID_HOME is also a
  # session variable, but the server's user service doesn't get those.
  deviceEnv = lib.optionalAttrs android {
    ANDROID_HOME = config.apps.dev.android.home;
    SERVE_EMU_FFMPEG = lib.getExe pkgs.ffmpeg-headless;  # Has libx264
  };
  devicePath = lib.optionals devices.enable [ pkgs.nodejs ];   # npm installs the device tools

  # Merged into desktop-settings.json by the launcher
  desktopSettings = pkgs.writeText "t3code-desktop-settings.json" (builtins.toJSON {
    localEnvironmentEnabled = desktopBackend;
    serverExposureMode =
      if desktopBackend && sharing.lan.enable then "network-accessible" else "local-only";
    tailscaleServeEnabled = desktopBackend && sharing.tailscale.enable;
    tailscaleServePort = sharing.tailscale.port;
  });

  # Applies Nix's sharing choices before the app starts: merging on activation instead would be
  # overwritten by a running app. Shadows the package's own launcher, and is what the app's URL
  # handler entry runs. A fixed port keeps the app from scanning past the one the firewall opens.
  desktopLauncher = lib.hiPrio (pkgs.writeShellScriptBin "t3code-desktop" ''
    f="''${T3CODE_HOME:-$HOME/.t3}/userdata/desktop-settings.json"
    (
      umask 077
      mkdir -p "$(dirname "$f")"
      tmp="$(mktemp "$f.XXXXXX")" || exit 1
      if { if [ -s "$f" ]; then cat "$f"; else echo '{}'; fi; } \
          | ${pkgs.jq}/bin/jq -c --slurpfile want ${desktopSettings} '. + $want[0]' > "$tmp"; then
        mv "$tmp" "$f"
      else
        rm -f "$tmp"
        exit 1
      fi
    ) || echo "t3code-desktop: couldn't apply the Nix settings to $f" >&2
    export T3CODE_DESKTOP_LAUNCHER_PATH="/run/current-system/sw/bin/t3code-desktop"
    ${lib.optionalString desktopBackend "export T3CODE_PORT=${toString cfg.port}"}
    ${lib.optionalString (devicePath != [ ]) ''export PATH="$PATH:${lib.makeBinPath devicePath}"''}
    ${lib.concatStrings (lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}\n") deviceEnv)}
    ${lib.optionalString android ''export ANDROID_USER_HOME="$HOME/.android"''}
    exec ${t3code}/bin/t3code-desktop "$@"
  '');

  # Every harness T3 Code supports: its driver id in the managed policy, the module providing its
  # CLI (claude/opencode/antigravity) or the nixpkgs package to install (null when there's none)
  harnessDefs = {
    claude      = { driver = "claudeAgent"; title = "Claude Code"; module = "claude"; default = true; };
    opencode    = { driver = "opencode"; title = "OpenCode"; module = "opencode"; };
    codex       = { driver = "codex"; title = "Codex"; package = "codex"; module = "codex"; default = true; };
    cursor      = { driver = "cursor"; title = "Cursor (`cursor-agent`)"; package = "cursor-cli"; };
    grok        = { driver = "grok"; title = "Grok Build (`grok`)"; };
    kiro        = { driver = "kiro"; title = "Kiro (`kiro-cli`)"; package = "kiro-cli"; };
    pi          = { driver = "pi"; title = "Pi"; package = "pi-coding-agent"; };
    muse        = { driver = "muse"; title = "Muse Code (`muse`)"; };
    fx          = { driver = "fx"; title = "fx (`fx`)"; };
    antigravity = { driver = "antigravity"; title = "Antigravity (`agy`)"; module = "antigravity"; };
    acpRegistry = { driver = "acpRegistry"; title = "ACP Registry agents (installed by T3 Code)"; };
  };
  enabledHarnesses = lib.filterAttrs (name: _: cfg.harnesses.${name}.enable) harnessDefs;

  # Declared shortcuts as T3 Code stores them: no `when` key when it applies everywhere
  keybindingsJson = pkgs.writeText "t3code-keybindings.json" (builtins.toJSON
    (map (b: { inherit (b) key command; } // lib.optionalAttrs (b.when != null) { inherit (b) when; })
      cfg.keybindings));

  # Where Ctrl+Left/Right step through the right panel's tabs rather than moving by word
  tabKeysWhen =
    "rightPanelOpen && (rightPanelFocus || !editableFocus || (composerFocus && composerEmpty))";

  # Commands from dropped patches, whose rules are removed from keybindings.json
  retiredCommands = pkgs.writeText "t3code-retired-commands.json" (builtins.toJSON
    [ "thread.recent" "thread.recentReverse" ]);

  # Themes shipped with T3 Code; custom theme ids may not reuse them
  builtInThemes = [ "t3-chat" "grove" "ocean" "ember" "iris" ];
in
{
  options = {
    # `domains`/`whichDomains`: zones `sharing.linkedEnvironments` serves on (types/caddy_domains.nix)
    apps.dev.t3code = (import ../../../types/caddy_domains.nix { inherit lib; }) // {
      enable = lib.mkEnableOption "Install and configure T3 Code";

      desktop.enable = lib.mkOption {
        description = "Install the desktop app; off for headless hosts (see the header's Roles)";
        type = bool;
        default = true;
      };

      port = lib.mkOption {
        description = "Port the server, or the desktop app's own backend, listens on";
        type = port;
        default = 3773;
      };

      # See the header's Sharing section
      sharing = {
        lan = {
          enable = lib.mkOption {
            description = "Accept paired devices directly over the LAN instead of localhost only";
            type = bool;
            default = true;
          };

          openFirewall = lib.mkOption {
            description = "Open `port` in the firewall for LAN clients (only with `lan.enable`)";
            type = bool;
            default = true;
          };

          interfaces = lib.mkOption {
            description = "Interfaces `openFirewall` opens `port` on; empty opens it on all";
            type = listOf str;
            default = [ ];
          };
        };

        connect.enable = lib.mkOption {
          description = "Allow T3 Connect, the hosted relay that reaches this machine remotely";
          type = bool;
          default = false;
        };

        tailscale = {
          enable = lib.mkOption {
            description = "Serve T3 Code over HTTPS on the tailnet with Tailscale Serve";
            type = bool;
            default = false;
          };

          port = lib.mkOption {
            description = "HTTPS port for Tailscale Serve";
            type = port;
            default = 443;
          };
        };

        previewTunnel.enable = lib.mkOption {
          description = "Let paired clients reach this machine's loopback ports through previews";
          type = bool;
          default = true;
        };

        guestLinks.enable = lib.mkOption {
          description = "Allow guest links that share this machine's threads (upstream beta)";
          type = bool;
          default = false;
        };

        linkedEnvironments = {
          enable = lib.mkOption {
            description = ''
              Let agents here use linked T3 Code machines and be used by them (upstream beta). Both
              machines need it on; links are made by hand with a pairing code. Also serves this
              machine at `https://<subdomain>.<hostname>.<zone>` through `services.native.caddy`
              (enabled along with it), which links need (see the header's Sharing section)
            '';
            type = bool;
            default = false;
          };

          serve = lib.mkOption {
            description = ''
              Serve this machine over HTTPS so other machines can link to it. Turn off on hosts
              without a stable LAN address (e.g. roaming laptops) that only link out to others
            '';
            type = bool;
            default = true;
          };

          subdomain = lib.mkOption {
            description = ''
              Name T3 Code is served at under `<hostname>.<zone>`, for each zone `whichDomains` picks
            '';
            type = str;
            default = "t3";
          };
        };
      };

      # See the header's Devices section
      devices = {
        enable = lib.mkEnableOption "the Device panel for emulators and phones (Settings → Devices)";

        agents.enable = lib.mkOption {
          description = "Let agents open and drive devices (Settings → Devices → Agents can use devices)";
          type = bool;
          default = true;
        };

        android.enable = lib.mkOption {
          description = ''
            Use local Android emulators and phones: turns on `apps.dev.android` with its emulator
            (configure the SDK, system image and AVD there)
          '';
          type = bool;
          default = true;
        };
      };

      harnesses = lib.mapAttrs (name: def: {
        enable = lib.mkOption {
          description = "Let T3 Code run ${def.title} (driver `${def.driver}`) and provide its CLI";
          type = bool;
          default = def.default or false;
        };
      } // lib.optionalAttrs (!(def ? module) || name == "codex") {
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
          # Command added by patches/0002-feat-right-panel-switch.patch
          { key = "ctrl+tab"; command = "rightPanel.switch"; }
          # Commands added by patches/0009-feat-right-panel-tab-traversal.patch
          { key = "ctrl+arrowleft"; command = "rightPanel.previousTab"; when = tabKeysWhen; }
          { key = "ctrl+arrowright"; command = "rightPanel.nextTab"; when = tabKeysWhen; }
          # Command added by patches/0006-feat-thread-rename-shortcut.patch
          { key = "f2"; command = "thread.rename"; when = "!terminalFocus"; }
          # Command added by patches/0016-feat-thread-clear.patch, replacing upstream's
          # `thread.copyReference` on this key
          { key = "mod+shift+c"; command = "thread.clear"; when = "!terminalFocus"; }
          # Upstream commands. Spelled `mod+` so the merge replaces T3 Code's own rules for these keys
          { key = "mod+n"; command = "chat.new"; when = "!terminalFocus"; }
          { key = "mod+shift+t"; command = "terminal.new"; when = "terminalFocus"; }
          { key = "mod+shift+t"; command = "view.reopenClosed"; when = "!terminalFocus"; }
          # Moved off Ctrl+Shift+C, which `thread.clear` takes
          { key = "ctrl+alt+c"; command = "thread.copyReference"; when = "!terminalFocus"; }
        ]
        # Commands added by patches/0010-feat-thread-jump-working.patch
        ++ map (n: {
          key = "ctrl+shift+${toString n}";
          command = "thread.jumpWorking.${toString n}";
          when = "!usagePageOpen";
        }) (lib.range 1 9);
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
        enable = lib.mkOption {
          description = "Run the T3 Code server (`t3 serve`) as the admin's user service";
          type = bool;
          default = true;
        };

        uid = lib.mkOption {
          description = "Uid of the user the server runs as; the admin's name is a runtime secret";
          type = int;
          default = config.system.users.admin.uid;
          defaultText = lib.literalExpression "config.system.users.admin.uid";
        };
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enable) {

      assertions = [
        {
          assertion = cfg.desktop.enable || cfg.server.enable;
          message = "apps.dev.t3code needs apps.dev.t3code.desktop.enable or server.enable";
        }
        {
          assertion = !sharing.tailscale.enable || config.services.tailscale.enable;
          message = "apps.dev.t3code.sharing.tailscale.enable needs services.tailscale.enable";
        }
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
      environment.systemPackages = (
        if cfg.desktop.enable then [ t3code desktopLauncher ] else [ t3Cli ]
      ) ++ lib.concatLists (lib.mapAttrsToList (name: def:
        lib.optional (!(def ? module) && cfg.harnesses.${name}.package != null)
          cfg.harnesses.${name}.package
      ) enabledHarnesses);

      environment.etc."t3code/policy.json".text = builtins.toJSON ({
        schemaVersion = 1;
        organization = "NixOS";                         # Shown in Settings as "Managed by NixOS"
        limits = {
          inherit clients;
          inherit (cfg.policy) telemetry webhookTasks browserCookieImport;
          connect = sharing.connect.enable;
          previewTunnel = sharing.previewTunnel.enable;
          updates.mode = cfg.policy.updates;
        } // lib.optionalAttrs (enabledHarnesses != { }) {
          providers.allowedDrivers = lib.mapAttrsToList (_: def: def.driver) enabledHarnesses;
        };
        settings = {
          sidebarAutoSettleAfterDays = { value = cfg.autoSettleAfterDays; locked = false; };
          enablePreviewTunnel = { value = sharing.previewTunnel.enable; locked = true; };
          guestSharingEnabled = { value = sharing.guestLinks.enable; locked = true; };
          linkedEnvironmentsEnabled = { value = sharing.linkedEnvironments.enable; locked = true; };
        } // lib.optionalAttrs devices.enable {
          # Unlocked defaults: toggling them in the app still wins (see the header's Devices section)
          enableDeviceSupport = { value = true; locked = false; };
          enableAgentDeviceAccess = { value = devices.agents.enable; locked = false; };
          # Skips the panel's first-run setup, whose only question Nix answers
          deviceOnboardingCompleted = { value = true; locked = false; };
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
          if ${pkgs.jq}/bin/jq --slurpfile want ${keybindingsJson} --slurpfile retired ${retiredCommands} \
              '($want[0] | map(.key)) as $keys
                | map(select((.key as $k | $keys | index($k) | not)
                    and (.command as $c | $retired[0] | index($c) | not))) + $want[0]' \
              "$f" > "$tmp" && ! ${pkgs.diffutils}/bin/cmp -s "$tmp" "$f"; then
            mv "$tmp" "$f"
          else
            rm -f "$tmp"
          fi
        fi
      '';

      networking.firewall = lib.mkIf (sharing.lan.enable && sharing.lan.openFirewall) (
        if sharing.lan.interfaces == [ ] then { allowedTCPPorts = [ cfg.port ]; }
        else { interfaces = lib.genAttrs sharing.lan.interfaces (_: { allowedTCPPorts = [ cfg.port ]; }); }
      );

      environment.sessionVariables = lib.mkIf (!cfg.policy.telemetry) {
        T3CODE_TELEMETRY_ENABLED = "false";
      };
    })

    # See the header's Sharing section
    (lib.mkIf (cfg.enable && sharing.linkedEnvironments.enable && sharing.linkedEnvironments.serve) {
      services.native.caddy.enable = lib.mkDefault true;
      # Each zone's `<hostname>.<zone>` becomes its own Caddy zone (see the header's Sharing section)
      services.native.caddy.domains = f.caddyProxies
        (cfg // { domains = map (zone: "${config.networking.hostName}.${zone}") cfg.domains; })
        [ { inherit (sharing.linkedEnvironments) subdomain; inherit (cfg) port; } ];
      assertions = [{
        assertion = cfg.domains != [ ];
        message = "apps.dev.t3code.sharing.linkedEnvironments requires 'domains', normally "
          + "forwarded from 'host.network.domains'";
      }];
    })

    (lib.mkIf (cfg.enable && cfg.harnesses.claude.enable) {
      apps.dev.claude.enable = true;
    })

    (lib.mkIf (cfg.enable && cfg.harnesses.codex.enable) {
      apps.dev.codex.enable = true;
      apps.dev.codex.package = lib.mkDefault cfg.harnesses.codex.package;
    })

    (lib.mkIf (cfg.enable && cfg.harnesses.opencode.enable) {
      apps.dev.opencode.enable = true;
    })

    (lib.mkIf (cfg.enable && cfg.harnesses.antigravity.enable) {
      apps.dev.antigravity.enable = true;
    })

    (lib.mkIf (cfg.enable && android) {
      apps.dev.android = { enable = true; emulator.enable = true; };
    })

    (lib.mkIf (cfg.enable && cfg.server.enable) {
      assertions = [
        {
          assertion = config.system.users.admin.enable;
          message = "apps.dev.t3code.server.enable runs as the admin user and needs system.users.admin.enable";
        }
      ];

      # Start the user manager at boot so the server runs without anyone logged in. `users.users`
      # can't declare it, the admin's name isn't known at evaluation. Dropping the server leaves it
      # on: `sudo loginctl disable-linger <user>`.
      systemd.services.t3code-linger = {
        description = "Let the T3 Code server's user manager run without a login";
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-logind.service" "linger-users.service" ];
        requires = [ "systemd-logind.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${config.systemd.package}/bin/loginctl enable-linger ${toString cfg.server.uid}";
        };
      };

      systemd.user.services.t3code = {
        description = "T3 Code server";
        wantedBy = [ "default.target" ];
        unitConfig.ConditionUser = toString cfg.server.uid;
        # Agents need the user's tools: the harness CLIs, git, systemd-run, sudo wrappers
        path = [ "/run/wrappers" "/run/current-system/sw" ] ++ devicePath;
        environment = deviceEnv
          # The session's ANDROID_USER_HOME (see apps.dev.android), %h being the user's home
          // lib.optionalAttrs android { ANDROID_USER_HOME = "%h/.android"; }
          // lib.optionalAttrs (!cfg.policy.telemetry) { T3CODE_TELEMETRY_ENABLED = "false"; };
        serviceConfig = {
          ExecStart = lib.concatStringsSep " " ([
            "${t3code}/bin/t3" "serve"
            "--port" (toString cfg.port)
          ] ++ (if sharing.lan.enable then [ "--lan" ] else [ "--host" "127.0.0.1" ])
            ++ lib.optionals sharing.tailscale.enable [
              "--tailscale-serve" "--tailscale-serve-port" (toString sharing.tailscale.port)
            ]);
          # Agents share the unit's cgroup; one being OOM-killed must not stop the server
          OOMPolicy = "continue";
          Restart = "always";
          RestartSec = 5;
        };
      };
    })
  ];
}
