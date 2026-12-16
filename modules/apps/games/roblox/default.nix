# Roblox player via Sober (Flatpak) and/or Roblox Studio via Vinegar (Flatpak, runs under Wine)
#
# Set `player` and/or `studio`; `enable` follows from them. Studio doesn't need the player since
# Play and Test run inside Studio.
#
# ### Studio
# Studio also installs the Rojo toolchain for file-based development:
# - rojo, wally, selene, stylua, luau-lsp and lune from nixpkgs, run natively; the Rojo plugin
#   inside Studio reaches `rojo serve` on localhost:34872 since the Vinegar sandbox shares the host
#   network
# - The Rojo Studio plugin pinned to the CLI version (see package.nix), copied into Vinegar's Wine
#   prefix at login once Studio has been launched for the first time
# - Vinegar gets access to `projectsDir` so Studio can open places built by `rojo build`
#
# ### Studio MCP
# Studio has a built-in MCP server reached through its Windows helper `StudioMCP.exe`.
# `roblox-studio-mcp` runs that helper under Vinegar's Wine as a stdio MCP server:
# 1. In Studio: Assistant > ... > Manage MCP Servers > Enable Studio as MCP server
#    (skip Quick connect, it looks for Windows clients)
# 2. With `services.native.mcp-proxy` on this host (it also serves remote clients):
#      claude mcp add -s user --transport http Roblox_Studio http://127.0.0.1:<port>/mcp
#    Without it: claude mcp add -s user --transport stdio Roblox_Studio -- roblox-studio-mcp
#    Not both: each `roblox-studio-mcp` is another StudioMCP.exe client, and several at once have
#    hung Studio's main thread.
# Studio must be running before the client starts. The helper is wrapped in mcp-discover-shim.py,
# which hides the `server/discover` probe that StudioMCP.exe answers with the wrong protocol version.
# It runs in its own systemd scope, so a wineserver it starts doesn't die with its caller.
# This module points mcp-proxy's `command` at `roblox-studio-mcp` and `readyCheck` at
# `roblox-studio-running`.
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }:
let
  cfg = config.apps.games.roblox;
  rojoPlugin = pkgs.callPackage ./package.nix {};

  # Hides `server/discover` from StudioMCP.exe, which mishandles it (see the script's header)
  discoverShim = pkgs.writers.writePython3 "mcp-discover-shim" { flakeIgnore = [ "E501" ]; }
    (builtins.readFile ./mcp-discover-shim.py);

  # Prints the newest live Vinegar sandbox instance. `flatpak ps` still lists a sandbox whose bwrap
  # has exited while a leftover process (e.g. a wineserver started in it) holds it open, so keep
  # only instances whose bwrap pid is alive.
  studioInstance = ''
    flatpak ps --columns=instance,pid,application \
      | awk '$3 == "org.vinegarhq.Vinegar" && system("test -d /proc/" $2) == 0 { i = $1 } END { print i }'
  '';

  # Exits 0 while Studio (Vinegar's flatpak sandbox) is running
  studioRunning = pkgs.writeShellApplication {
    name = "roblox-studio-running";
    runtimeInputs = [ config.services.flatpak.package pkgs.gawk ];
    text = ''
      [ -n "$(${studioInstance})" ]
    '';
  };

  # Runs inside the running Vinegar sandbox (flatpak enter) to share Studio's wineserver, since each
  # flatpak sandbox has its own /tmp and a fresh one would start a second wineserver on the prefix.
  studioMcp = pkgs.writeShellApplication {
    name = "roblox-studio-mcp";
    runtimeInputs = [ config.services.flatpak.package pkgs.gawk pkgs.systemd ];
    text = ''
      app=org.vinegarhq.Vinegar
      data="$HOME/.var/app/$app/data/vinegar"

      instance=$(${studioInstance})
      if [ -z "$instance" ]; then
        echo "roblox-studio-mcp: Roblox Studio isn't running, start it first" >&2
        exit 1
      fi

      # Newest Studio version's helper
      exe=""
      for f in "$data"/versions/*/StudioMCP.exe; do
        if [ -f "$f" ] && { [ -z "$exe" ] || [ "$f" -nt "$exe" ]; }; then exe="$f"; fi
      done
      if [ -z "$exe" ]; then
        echo "roblox-studio-mcp: StudioMCP.exe not found under $data/versions" >&2
        exit 1
      fi

      # Own transient scope: a wineserver started here outlives this helper and serves Studio too,
      # so it must not land in the caller's cgroup, where restarting e.g. mcp-proxy kills Studio.
      # The scope keeps this process in place, so the caller still owns its stdio.
      exec systemd-run --user --scope --collect --quiet --unit="roblox-studio-mcp-$$" -- \
        ${discoverShim} flatpak enter "$instance" env \
          WINEPREFIX="$data/prefixes/studio" \
          WINEDEBUG=-all \
          "$data/kombucha/bin/wine" "$exe"
    '';
  };

  # Same PulseAudio socket workaround Sober needs to get sound
  pulseEnv.PULSE_SERVER = "unix:/run/user/1000/pulse/native";
in
{
  options = {
    apps.games.roblox = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = cfg.player || cfg.studio;
        defaultText = lib.literalExpression "player || studio";
        description = "Whether the Roblox module is active; on whenever player or studio is set.";
      };
      player = lib.mkEnableOption "Install the Roblox player via Sober";
      studio = lib.mkEnableOption "Install Roblox Studio via Vinegar along with the Rojo toolchain";
      projectsDir = lib.mkOption {
        type = lib.types.str;
        default = "~/Projects/roblox";
        description = "Home-relative folder for Rojo projects that Studio is granted access to.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      assertions = [{
        assertion = cfg.player || cfg.studio;
        message = "apps.games.roblox needs player and/or studio enabled";
      }];
      apps.system.flatpak.enable = true;
    })
    (lib.mkIf (cfg.enable && cfg.player) {
      apps.system.flatpak.packages = [{
        appId = "org.vinegarhq.Sober";
        env = pulseEnv;
      }];
    })
    (lib.mkIf (cfg.enable && cfg.studio) {
      assertions = [{
        assertion = lib.hasPrefix "~/" cfg.projectsDir;
        message = "apps.games.roblox.projectsDir must be home-relative (start with ~/)";
      }];

      apps.system.flatpak.packages = [{
        appId = "org.vinegarhq.Vinegar";
        env = pulseEnv;
        filesystems = [ cfg.projectsDir ];
      }];

      environment.systemPackages = with pkgs; [
        rojo          # Syncs files on disk into Studio and builds place files
        wally         # Package manager
        selene        # Linter
        stylua        # Formatter
        luau-lsp      # Language server
        lune          # Standalone Luau runtime for scripts
      ] ++ [ studioMcp ];

      services.native.mcp-proxy = {
        command = lib.mkDefault (lib.getExe studioMcp);
        readyCheck = lib.mkDefault (lib.getExe studioRunning);
      };

      # Creates the projects folder and installs the pinned Rojo plugin into Vinegar's Studio
      # prefix. The prefix only exists after Studio's first launch, so until then this skips.
      systemd.user.services.roblox-rojo-plugin = {
        description = "Install the Rojo plugin into Roblox Studio";
        wantedBy = [ "default.target" ];
        serviceConfig.Type = "oneshot";
        script = ''
          mkdir -p "$HOME/${lib.removePrefix "~/" cfg.projectsDir}"

          roblox="$HOME/.var/app/org.vinegarhq.Vinegar/data/vinegar/prefixes/studio/drive_c/users/$USER/AppData/Local/Roblox"
          if [ ! -d "$roblox" ]; then
            echo "Studio prefix not created yet, launch Studio once then log in again"
            exit 0
          fi
          install -D -m 644 ${rojoPlugin} "$roblox/Plugins/Rojo.rbxm"
        '';
      };
    })
  ];
}
