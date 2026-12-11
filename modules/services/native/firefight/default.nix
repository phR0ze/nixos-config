# firefight
#
# ### Purpose
# Timers that run commands and sounds on a fleet of Linux machines. Each part is enabled on its own:
# - `server`   - firefight-server system service with admin token, enrollment key and declared timers
# - `serverUi` - the control deck, pointed at the server (on and autostarted with `server`)
# - `client`   - firefight-agent, self-enrolling with the shared key. By default a root system
#                service from boot (`client.system`) that runs actions in the session on the screen
# - `clientUi` - the client display, run by the agent in the session and kept in the system tray
#
# ### Secrets
# From this host's sops file (`sopsFile`), readable by `wheel`. Every host shares the same values:
#   ```yaml
#   firefight:
#     adminToken: <random>   # server + control decks, e.g. `openssl rand -hex 32`
#     enrollKey: <random>    # server + clients
#   ```
#
# ### Example
#   ```nix
#   services.native.firefight.server.enable = true;   # server host
#   services.native.firefight.client.enable = true;   # client hosts, named by hostname
#   ```
#   Declare timers in `server.timers`, then assign them to clients in the control deck.
#
# ### Server address
# Defaults to this host when the server runs here. Otherwise set it in build-time args, which
# modules/default.nix forwards to `client.server` and `serverUi.server`:
#   ```yaml
#   host: { services: { native: { firefight: { server: server-host:7878 } } } }
#   ```
#
# ### Built-in actions
# Run as root on a system-mode client: `login` has LightDM autologin `client.login.user` (the
# admin account by default) once, unless a graphical session is already open on the screen;
# `logout` and `lock` act on the session on the screen (skipped if nobody is logged in);
# `unlock` unlocks every session; `shutdown` runs `systemctl poweroff`.
#
# The deck also has per-client and all-client buttons for the same, outside of any timer.
#
# ### Notes
# - Declared timers are rewritten on every server start and deleted when removed; timers created
#   in the deck are kept. Declaring any timer replaces the example defaults.
# - Plain HTTP/WebSocket; trusted LAN only.
# - Agents ignore an assignment whose timers use actions they don't know (`login`/`unlock` need
#   0.5, `logout`/`lock`/`shutdown` 0.7); the deck's client buttons need 0.6.
# - Switching a client between user and system mode re-enrolls it; delete the old one in the deck.
# - The tray needs a StatusNotifierItem host (XFCE, KDE; GNOME needs the AppIndicator extension).
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.services.native.firefight;
  firefight = pkgs.firefight;

  secretPath = key: config.secret.files.${key}.path;
  usesSecrets = cfg.server.enable || cfg.client.enable || cfg.serverUi.enable;

  # Same address the agent and the deck use when the server runs on this host
  localServer = if cfg.server.enable then "localhost:${toString cfg.server.port}" else "";

  # Server address with the default port appended when none is given, so a bare `host` works
  defaultPort = 7878;
  withPort = addr: if addr == "" || lib.hasInfix ":" addr then addr else "${addr}:${toString defaultPort}";

  weekdays = [ "Mon" "Tue" "Wed" "Thu" "Fri" "Sat" "Sun" ];

  actionType = submodule {
    options = {
      type = lib.mkOption {
        description = ''
          What each assigned client does: play a sound, run a shell command (`sh -c`), or one of
          the built-ins: `login` (see `client.login`), `logout` or `lock` (the session on the
          screen), `unlock` (every session) or `shutdown`
        '';
        type = enum [ "sound" "command" "login" "logout" "lock" "unlock" "shutdown" ];
      };
      sound = lib.mkOption {
        description = "Bundled sound (gong, chime, bell) or an absolute path on the client";
        type = str;
        default = "gong";
      };
      volume = lib.mkOption {
        description = "Sound volume, 0.0 - 1.0";
        type = numbers.between 0.0 1.0;
        default = 0.8;
      };
      duration = lib.mkOption {
        description = ''
          Repeat the sound for this many seconds, then stop; `null` plays it once. Resetting the
          timer in the control deck stops it early. The control deck offers 5, 10, 15 and 30.
        '';
        type = nullOr ints.positive;
        default = 5;
      };
      cmd = lib.mkOption {
        description = "Shell command to run, for `type = \"command\"`";
        type = str;
        default = "";
      };
      afterPrevious = lib.mkOption {
        description = "Wait for the previous action to finish instead of starting together with it";
        type = bool;
        default = false;
      };
    };
  };

  timerType = submodule ({ name, ... }: {
    options = {
      name = lib.mkOption {
        description = "Name shown on the timer's card, defaults to its attribute name (the key)";
        type = str;
        default = name;
      };
      type = lib.mkOption {
        description = "`countdown` runs for `duration` once started; `atTime` fires at `time`";
        type = enum [ "countdown" "atTime" ];
        default = "countdown";
      };
      duration = lib.mkOption {
        description = "Countdown length in seconds";
        type = nullOr ints.positive;
        default = null;
        example = 900;
      };
      time = lib.mkOption {
        description = "Wall-clock time `HH:MM` in the server's timezone, for `atTime`";
        type = nullOr (strMatching "([01][0-9]|2[0-3]):[0-5][0-9]");
        default = null;
        example = "17:30";
      };
      repeat = lib.mkOption {
        description = "When an `atTime` timer recurs; `days` uses the `days` list";
        type = enum [ "once" "daily" "weekdays" "days" ];
        default = "once";
      };
      days = lib.mkOption {
        description = "Days for `repeat = \"days\"`";
        type = listOf (enum weekdays);
        default = [ ];
        example = [ "Mon" "Wed" ];
      };
      focusOnFire = lib.mkOption {
        description = "Bring the client display to the front when the timer fires";
        type = bool;
        default = true;
      };
      actions = lib.mkOption {
        description = "What each assigned client does when the timer finishes, in order";
        type = listOf actionType;
        default = [ ];
      };
    };
  });

  # The server's --config JSON, see the firefight README's "Pre-configured deployment"
  timerJson = key: t: {
    inherit key;
    inherit (t) name;
    kind = if t.type == "countdown"
      then { type = "countdown"; duration_secs = t.duration; }
      else {
        type = "at_time";
        inherit (t) time;
        repeat = { type = t.repeat; } // lib.optionalAttrs (t.repeat == "days") { inherit (t) days; };
      };
    actions = map (a: {
      # Built-ins take no fields
      kind = {
        sound = { type = "sound"; inherit (a) sound volume; duration_secs = a.duration; };
        command = { type = "command"; inherit (a) cmd; };
      }.${a.type} or { inherit (a) type; };
      mode = if a.afterPrevious then "after_previous" else "parallel";
    }) t.actions;
    focus_on_fire = t.focusOnFire;
  };

  serverConfig = pkgs.writeText "firefight-server.json" (builtins.toJSON {
    timers = lib.mapAttrsToList timerJson cfg.server.timers;
  });

  timerAssertions = lib.concatLists (lib.mapAttrsToList (key: t: [
    {
      assertion = t.type != "countdown" || t.duration != null;
      message = "services.native.firefight.server.timers.${key}: countdown timers need `duration`";
    }
    {
      assertion = t.type != "atTime" || t.time != null;
      message = "services.native.firefight.server.timers.${key}: atTime timers need `time`";
    }
    {
      assertion = t.repeat != "days" || t.days != [ ];
      message = "services.native.firefight.server.timers.${key}: `repeat = \"days\"` needs `days`";
    }
    {
      assertion = lib.all (a: a.type != "command" || a.cmd != "") t.actions;
      message = "services.native.firefight.server.timers.${key}: command actions need `cmd`";
    }
  ]) cfg.server.timers);

  # The agent launches the client display itself, adding its mode and agent port
  displayArgs = lib.optionals cfg.clientUi.enable ([ "--display" "${firefight.app}/bin/firefight" ]
    ++ lib.optionals cfg.clientUi.startHidden [ "--display-arg" "--start-hidden" ]
    ++ lib.optionals (!cfg.clientUi.tray) [ "--display-arg" "--no-tray" ]);

  agentArgs = [
    "${firefight.agent}/bin/firefight-agent"
    "--server" (withPort cfg.client.server)
    "--name" (lib.escapeShellArg cfg.client.name)
    "--ui-port" (toString cfg.client.uiPort)
  ] ++ lib.optionals (cfg.enrollKeySecretRef != null) [
    "--enroll-key-file" (secretPath cfg.enrollKeySecretRef)
  ] ++ displayArgs;

  # Timer commands run through `sh -c` and expect the usual system tools; in system mode the
  # agent also needs `loginctl` to follow the session on the screen
  agentPath = [ "/run/wrappers" "/run/current-system/sw" ];

  # One-off LightDM autologin for the `login` action, see "Built-in actions" above. The drop-in
  # LightDM reads is an empty runtime file except while a login is in progress.
  loginDropIn = "/run/firefight-login/autologin.conf";
  autologinConf = user: ''
    [Seat:*]
    autologin-user = ${user}
    autologin-user-timeout = 0
    autologin-session = ${toString config.services.displayManager.defaultSession}
  '';
  loginConf = if cfg.client.login.user != null
    then pkgs.writeText "firefight-login.conf" (autologinConf cfg.client.login.user)
    else config.secret.templates."firefight-login".path;
  loginScript = pkgs.writeShellApplication {
    name = "firefight-login";
    runtimeInputs = [ config.systemd.package pkgs.coreutils ];
    text = ''
      # A graphical user session on the screen's seat, even one switched away from
      session_open() {
        local id
        while read -r id _; do
          [ "$(loginctl show-session "$id" -p Seat --value)" = seat0 ] || continue
          [ "$(loginctl show-session "$id" -p Class --value)" = user ] || continue
          case "$(loginctl show-session "$id" -p Type --value)" in x11|wayland) ;; *) continue ;; esac
          [ "$(loginctl show-session "$id" -p State --value)" != closing ] || continue
          return 0
        done < <(loginctl list-sessions --no-legend)
        return 1
      }

      # Restarting the display manager would end it
      if session_open; then
        echo "someone is already logged in" >&2
        exit 0
      fi

      # LightDM reads the drop-in when it starts; empty it again whatever happens next
      trap ': > ${loginDropIn}' EXIT
      cat ${loginConf} > ${loginDropIn}
      systemctl restart display-manager.service
      for _ in $(seq 60); do
        if session_open; then
          echo "logged in" >&2
          exit 0
        fi
        sleep 0.5
      done
      echo "no session started within 30s of restarting the display manager" >&2
      exit 1
    '';
  };

  # Control deck command line, shared by its desktop entry and autostart entry
  deckExec = "${firefight.app}/bin/firefight --mode=server --server=${withPort cfg.serverUi.server}"
    + " --token-file=${secretPath cfg.adminTokenSecretRef}";
in
{
  options = {
    services.native.firefight = {
      sopsFile = lib.mkOption {
        description = ''
          Path to this host's sops-encrypted secrets file holding the admin token and enrollment
          key. Nullable so modules/default.nix can forward `host.sopsFile` here unconditionally -
          required via an assertion when a part that uses the secrets is enabled.
        '';
        type = nullOr path;
        default = null;
      };

      adminTokenSecretRef = lib.mkOption {
        description = "Key path within `sopsFile` holding the admin token";
        type = str;
        default = "firefight/adminToken";
      };

      enrollKeySecretRef = lib.mkOption {
        description = ''
          Key path within `sopsFile` holding the shared enrollment key. `null` disables enrollment:
          new clients then wait for approval in the control deck.
        '';
        type = nullOr str;
        default = "firefight/enrollKey";
      };

      server = {
        enable = lib.mkEnableOption "Run firefight-server as a system service";

        port = lib.mkOption {
          description = "Port the server listens on";
          type = port;
          default = defaultPort;
        };

        bind = lib.mkOption {
          description = "Address the server listens on";
          type = str;
          default = "0.0.0.0";
        };

        openFirewall = lib.mkOption {
          description = "Open `port` in the firewall for clients and remote control decks";
          type = bool;
          default = true;
        };

        timers = lib.mkOption {
          description = ''
            Timers managed by this config, keyed by a stable key the timer id is derived from.
            Rewritten on every server start; removing one deletes it. The defaults are examples
            and only apply while a host declares no timers: declaring any replaces the whole set
            (and the server then deletes the example timers).
          '';
          type = attrsOf timerType;
          default = {
            login = {
              name = "Login";
              duration = 1;
              focusOnFire = false;
              actions = [ { type = "login"; } ];
            };
            warning = {
              name = "Warning";
              duration = 45 * 60;
              focusOnFire = false;
              actions = [ { type = "sound"; sound = "chime"; duration = 5; } ];
            };
            lock = {
              name = "Lock";
              duration = 50 * 60;
              focusOnFire = false;
              actions = [
                { type = "sound"; sound = "chime"; duration = 5; }
                { type = "lock"; afterPrevious = true; }
              ];
            };
            shutdown = {
              name = "Shutdown";
              duration = 1;
              focusOnFire = false;
              actions = [ { type = "shutdown"; } ];
            };
          };
        };
      };

      client = {
        enable = lib.mkEnableOption "Run firefight-agent on this machine";

        system = lib.mkOption {
          description = ''
            Run the agent as a root system service from boot that follows the desktop session on
            the screen, instead of as a user service inside the session. Needed for `login`.
          '';
          type = bool;
          default = true;
        };

        server = lib.mkOption {
          description = "Server address as `host:port`, or `host` for the default port 7878";
          type = str;
          default = localServer;
          defaultText = lib.literalExpression ''"localhost:''${server.port}" when server.enable'';
          example = "server-host:7878";
        };

        name = lib.mkOption {
          description = "Name this client shows up as in the control deck";
          type = str;
          default = config.host.name;
          defaultText = lib.literalExpression "config.host.name";
        };

        uiPort = lib.mkOption {
          description = "Loopback port the agent serves the client display on";
          type = port;
          default = 7879;
        };

        autoStart = lib.mkOption {
          description = "Start the agent at boot (`system`) or with the graphical session";
          type = bool;
          default = true;
        };

        login = {
          enable = lib.mkOption {
            description = "Let the `login` timer action log `login.user` in through LightDM autologin";
            type = bool;
            default = cfg.client.system && config.services.xserver.displayManager.lightdm.enable;
            defaultText = lib.literalExpression "client.system && services.xserver.displayManager.lightdm.enable";
          };

          user = lib.mkOption {
            description = ''
              User the `login` action logs in. `null` logs in the admin account (`system.users.admin`),
              whose name is only known once sops-nix has decrypted it.
            '';
            type = nullOr str;
            default = null;
          };
        };
      };

      serverUi = {
        enable = lib.mkOption {
          description = "Install the control deck, pointed at `serverUi.server`";
          type = bool;
          default = cfg.server.enable;
          defaultText = lib.literalExpression "server.enable";
        };

        server = lib.mkOption {
          description = "Server address the control deck connects to, as `host:port` (or `host` for port 7878)";
          type = str;
          default = localServer;
          defaultText = lib.literalExpression ''"localhost:''${server.port}" when server.enable'';
          example = "server-host:7878";
        };

        autoStart = lib.mkOption {
          description = "Start the control deck with the desktop session (at boot with autologin)";
          type = bool;
          default = cfg.server.enable;
          defaultText = lib.literalExpression "server.enable";
        };
      };

      clientUi = {
        enable = lib.mkOption {
          description = ''
            Have the agent run the client display: it starts with the agent (in system mode, when
            someone logs in, as that user), is relaunched if it exits, and cannot be quit while
            the agent runs
          '';
          type = bool;
          default = cfg.client.enable;
          defaultText = lib.literalExpression "client.enable";
        };

        startHidden = lib.mkOption {
          description = "Start in the system tray instead of showing the window";
          type = bool;
          default = false;
        };

        tray = lib.mkOption {
          description = "Closing the window hides it to the system tray instead of minimizing it";
          type = bool;
          default = true;
        };
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf usesSecrets {
      assertions = [
        {
          assertion = cfg.sopsFile != null;
          message = "services.native.firefight.sopsFile must be set when the server, client or serverUi is enabled";
        }
      ];
    })

    # Admin token: the server, and decks on this host
    (lib.mkIf (cfg.server.enable || cfg.serverUi.enable) {
      secret.files.${cfg.adminTokenSecretRef} = {
        sopsFile = cfg.sopsFile;
        group = "wheel";
        filemode = "0440";
      };
    })

    # Enrollment key: the server, and the agent on this host
    (lib.mkIf ((cfg.server.enable || cfg.client.enable) && cfg.enrollKeySecretRef != null) {
      secret.files.${cfg.enrollKeySecretRef} = {
        sopsFile = cfg.sopsFile;
        group = "wheel";
        filemode = "0440";
      };
    })

    (lib.mkIf cfg.server.enable {
      assertions = timerAssertions;

      networking.firewall.allowedTCPPorts = lib.optional cfg.server.openFirewall cfg.server.port;

      # Binding needs no network, so per this repo's networking rules it doesn't wait for one
      systemd.services.firefight-server = {
        description = "firefight timer server";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          DynamicUser = true;
          StateDirectory = "firefight";
          # Root-owned secrets handed to the dynamic user under $CREDENTIALS_DIRECTORY (%d)
          LoadCredential = [ "admin-token:${secretPath cfg.adminTokenSecretRef}" ]
            ++ lib.optional (cfg.enrollKeySecretRef != null) "enroll-key:${secretPath cfg.enrollKeySecretRef}";
          ExecStart = lib.concatStringsSep " " ([
            "${firefight.server}/bin/firefight-server"
            "--bind" "${cfg.server.bind}:${toString cfg.server.port}"
            "--data-dir" "%S/firefight"
            "--admin-token-file" "%d/admin-token"
            "--config" "${serverConfig}"
          ] ++ lib.optionals (cfg.enrollKeySecretRef != null) [ "--enroll-key-file" "%d/enroll-key" ]);
          Restart = "on-failure";
          RestartSec = 2;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
        };
      };
    })

    (lib.mkIf cfg.client.enable {
      assertions = [
        {
          assertion = cfg.client.server != "";
          message = "services.native.firefight.client.server must be set when the server isn't on this host";
        }
      ];

      environment.systemPackages = [ firefight.agent ];
    })

    # System mode: root from boot, following the session on the screen. It retries the server
    # with a backoff, so per this repo's networking rules it doesn't wait for the network.
    # Credentials once enrolled live in /var/lib/firefight-agent/agent.toml.
    (lib.mkIf (cfg.client.enable && cfg.client.system) {
      systemd.services.firefight-agent = {
        description = "firefight agent";
        after = [ "systemd-logind.service" ];
        wantedBy = lib.optional cfg.client.autoStart "multi-user.target";
        path = agentPath;
        serviceConfig = {
          ExecStart = lib.concatStringsSep " " (agentArgs ++ [ "--system" ]
            ++ lib.optionals cfg.client.login.enable [ "--login-command" "${lib.getExe loginScript}" ]);
          StateDirectory = "firefight-agent";
          StateDirectoryMode = "0700";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
    })

    # User mode: runs in the graphical session so sounds and session commands (loginctl
    # lock-session) work. Credentials once enrolled live in ~/.config/firefight/agent.toml.
    (lib.mkIf (cfg.client.enable && !cfg.client.system) {
      systemd.user.services.firefight-agent = {
        description = "firefight agent";
        after = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        wantedBy = lib.optional cfg.client.autoStart "graphical-session.target";
        path = agentPath;
        serviceConfig = {
          ExecStart = lib.concatStringsSep " " agentArgs;
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
    })

    (lib.mkIf (cfg.client.enable && cfg.client.login.enable) (lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.client.system;
            message = "services.native.firefight.client.login needs client.system: only a root agent can log a user in";
          }
          {
            assertion = config.services.xserver.displayManager.lightdm.enable;
            message = "services.native.firefight.client.login logs in through LightDM autologin and needs LightDM";
          }
          {
            assertion = config.services.displayManager.defaultSession != null;
            message = "services.native.firefight.client.login needs services.displayManager.defaultSession to be set";
          }
          {
            assertion = cfg.client.login.user != null || config.system.users.admin.enable;
            message = "services.native.firefight.client.login logs in the admin account unless login.user is set, and needs system.users.admin.enable";
          }
        ];

        # Always present and empty unless a login is in progress, so LightDM never reads a dangling
        # drop-in. Root-only: it names the user to log in.
        systemd.tmpfiles.rules = [
          "d /run/firefight-login 0700 root root -"
          "f ${loginDropIn} 0600 root root -"
        ];
        environment.etc."lightdm/lightdm.conf.d/60-firefight-login.conf".source = loginDropIn;
      }

      # The admin account's name is a sops secret, so its drop-in is rendered at activation
      (lib.mkIf (cfg.client.login.user == null) {
        secret.templates."firefight-login" = {
          content = autologinConf config.secret.ref.${config.system.users.admin.userSecretRef};
          secrets.${config.system.users.admin.userSecretRef}.sopsFile = cfg.sopsFile;
        };
      })
    ]))

    (lib.mkIf cfg.serverUi.enable {
      assertions = [
        {
          assertion = cfg.serverUi.server != "";
          message = "services.native.firefight.serverUi.server must be set when the server isn't on this host";
        }
      ];

      environment.systemPackages = [
        firefight.app
        (pkgs.makeDesktopItem {
          name = "firefight-deck";
          desktopName = "Firefight Control Deck";
          comment = "Configure and control firefight timers";
          exec = deckExec;
          icon = "alarm-symbolic";
          categories = [ "Utility" ];
        })
      ];

      # Runs as a user service in the graphical session, restarted if it fails (e.g. the server or
      # its token secret isn't up yet) and logging to `journalctl --user -u firefight-deck`.
      # Waits for the panel's StatusNotifierWatcher first, otherwise the tray icon can be missed
      # (the agent waits similarly before starting the client display). The `-` lets the deck
      # start anyway if no tray shows up in time. Without `autoStart` it can still be started with
      # `systemctl --user start firefight-deck`.
      systemd.user.services.firefight-deck = {
        description = "firefight control deck";
        after = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        wantedBy = lib.optional cfg.serverUi.autoStart "graphical-session.target";
        startLimitIntervalSec = 120;
        startLimitBurst = 5;
        serviceConfig = {
          ExecStartPre = "-${lib.getExe' pkgs.glib "gdbus"} wait --session --timeout 30 org.kde.StatusNotifierWatcher";
          ExecStart = deckExec;
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    })

    (lib.mkIf cfg.clientUi.enable {
      assertions = [
        {
          assertion = cfg.client.enable;
          message = "services.native.firefight.clientUi needs client.enable, since the agent runs it";
        }
      ];
    })
  ];
}
