# MCP Proxy
# - https://github.com/sparfenyuk/mcp-proxy
#
# ### Description
# Serves a local stdio MCP server over Streamable HTTP (`/mcp`, plus legacy SSE at `/sse`) so a
# remote client can reach it, e.g. Roblox Studio's MCP for a claude.ai custom connector. Runs as a
# user service in the graphical session, since the stdio server usually needs the desktop user's
# apps (Studio under Vinegar's flatpak). mcp-proxy spawns the stdio server once at startup.
#
# ### Security
# mcp-proxy 0.13.0's server mode has no auth and no Host header check: anyone who reaches the port
# drives the stdio server. So:
# - Only `allowFrom` (the Caddy host, from args) gets past the firewall to `port`
# - Auth lives in front of it: on the Caddy host, the proxy entry sets `tokenSecretRef`
#   (modules/types/caddy_proxy.nix), checking `X-Auth-Token` and stripping it before this hop
# - The LAN hop is plain HTTP and carries no token
#
# ### Deployment notes
# 1. This host: `services.native.mcp-proxy = { enable = true; port = <port>; };`.
#    `apps.games.roblox.studio` defaults `command` to `roblox-studio-mcp` and `readyCheck` to
#    Studio running. `allowFrom` goes in args.enc.yaml, keeping LAN IPs untracked:
#      services: native: mcp-proxy: allowFrom: [ "<caddy-host-ip>/32" ]
# 2. Caddy host's args.enc.yaml, `host.services.native.caddy.proxies`:
#      - { subdomain: mcp, host: <this-host-ip>, port: <port>, tokenSecretRef: mcp-proxy/token }
#    with `mcp-proxy/token` in its secrets.enc.yaml (header-logger's default key too).
# 3. Pangolin (Newt on the Caddy host): `mcp: { allowAnthropic: true, healthCheck: { enable: false } }`.
#    The probe would get 401 from the token gate, and an unhealthy target is pulled from Traefik.
# 4. claude.ai connector: `https://mcp.<zone>/mcp`, No sign-in, header `x-auth-token: <token>`.
#
# ### Lifecycle
# With `readyCheck` set, the service waits for it before starting mcp-proxy. It exits once the
# check fails or the stdio server dies (polled every 10s; mcp-proxy 0.13.0 keeps running without it
# and fails every request), so systemd restarts it and it waits again. That way it follows Studio
# being opened, closed or restarted instead of keeping a dead stdio server.
#
# ### Verify
#  systemctl --user status mcp-proxy
#  journalctl --user -u mcp-proxy -f
#  curl -s http://127.0.0.1:<port>/status                       # from this host, no token needed
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.services.native.mcp-proxy;

  launcher = pkgs.writeShellApplication {
    name = "mcp-proxy-launcher";
    runtimeInputs = [ pkgs.mcp-proxy pkgs.coreutils pkgs.procps ];
    text = ''
      ready() { ${if cfg.readyCheck == null then "true" else lib.escapeShellArg cfg.readyCheck}; }

      until ready; do sleep 5; done

      # --pass-environment: the stdio server gets the session's env (XDG_RUNTIME_DIR, DBus, ...)
      mcp-proxy --host 0.0.0.0 --port ${toString cfg.port} --pass-environment \
        -- ${lib.escapeShellArgs ([ cfg.command ] ++ cfg.args)} &
      pid=$!
      trap 'kill "$pid" 2>/dev/null' EXIT

      # mcp-proxy outlives its stdio server and then fails every request, so watch the child too
      sleep 10
      while kill -0 "$pid" 2>/dev/null && pgrep -P "$pid" >/dev/null && ready; do sleep 10; done
      echo "mcp-proxy: proxy or stdio server exited, or no longer ready; restarting" >&2
      exit 1
    '';
  };
in
{
  options = {
    services.native.mcp-proxy = {
      enable = lib.mkEnableOption "Serve a local stdio MCP server over Streamable HTTP to the LAN";

      port = lib.mkOption {
        type = nullOr port;
        default = null;
        description = "Port mcp-proxy listens on, open in the firewall to `allowFrom` only.";
      };

      command = lib.mkOption {
        type = nullOr str;
        default = null;
        example = lib.literalExpression ''"''${pkgs.some-mcp}/bin/some-mcp"'';
        description = ''
          Stdio MCP server to run. Set by `apps.games.roblox.studio` to `roblox-studio-mcp`.
        '';
      };

      args = lib.mkOption {
        type = listOf str;
        default = [ ];
        description = "Arguments passed to `command`.";
      };

      readyCheck = lib.mkOption {
        type = nullOr str;
        default = null;
        description = ''
          Executable that exits 0 while `command` can run (e.g. its app is open). mcp-proxy waits
          for it before starting and is restarted once it fails. `null` starts right away.
        '';
      };

      allowFrom = lib.mkOption {
        type = listOf str;
        default = [ ];
        example = [ "192.168.1.10/32" ];
        description = ''
          IPv4 addresses/CIDRs let through the firewall to `port`, normally only the Caddy host
          fronting it. Forwarded from `host.services.native.mcp-proxy.allowFrom` in args.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      { assertion = cfg.port != null;
        message = "services.native.mcp-proxy requires 'port' to be set"; }
      { assertion = cfg.command != null;
        message = "services.native.mcp-proxy requires 'command', or apps.games.roblox.studio to set it"; }
      { assertion = cfg.allowFrom != [ ];
        message = "services.native.mcp-proxy requires 'allowFrom', normally from host.services.native.mcp-proxy.allowFrom in args: it has no auth of its own"; }
      { assertion = config.networking.nftables.enable;
        message = "services.native.mcp-proxy requires networking.nftables.enable for its allowFrom rule"; }
    ];

    # Not in allowedTCPPorts: only allowFrom may connect
    networking.firewall.extraInputRules = ''
      ip saddr { ${lib.concatStringsSep ", " cfg.allowFrom} } tcp dport ${toString cfg.port} accept
    '';

    systemd.user.services.mcp-proxy = {
      description = "MCP stdio server over Streamable HTTP";
      after = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      wantedBy = [ "graphical-session.target" ];
      unitConfig.StartLimitIntervalSec = 0;   # Keep restarting across Studio sessions
      serviceConfig = {
        ExecStart = lib.getExe launcher;
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
