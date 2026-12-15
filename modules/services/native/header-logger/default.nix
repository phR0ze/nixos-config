# Header Logger
#
# ### Description
# Temporary diagnostic that logs what actually reaches a backend through Caddy and Pangolin: every
# request's method, path, headers and source address, one JSON line each in the journal. Built to
# check that a claude.ai custom connector's static `Authorization: Bearer <token>` header and
# Anthropic source IP survive Pangolin, before exposing a real MCP server the same way. It isn't an
# MCP server and answers every request with an error. See ./header-logger.py for exactly what's
# logged; the `Authorization` value and cookie values never are.
#
# ### Deployment notes
# 1. Listens on `127.0.0.1:<port>` only, behind Caddy at `<subdomain>.<zone>` on the zones picked
#    by `whichDomains`. Runs as a `DynamicUser` with `IPAddressAllow = localhost`, so it can only
#    answer Caddy and can't open connections anywhere else.
# 2. Requests must carry `Authorization: Bearer <token>` or `X-Auth-Token: <token>`, where
#    `<token>` is `tokenSecretRef` in the host's secrets (`mcp-proxy/token` by default). A match gets
#    404, anything else 401. It shares the key with mcp-proxy's Caddy gate, so the same connector
#    works against either.
# 3. Through Pangolin it's a public resource with SSO left on and `allowAnthropic`, so only
#    Anthropic's connector ranges skip the login (modules/services/oci/newt.nix "Blueprints").
#    `GET /healthz` answers 200 without a token for Newt's probe; set the resource's
#    `healthCheck.path` to it, since an unhealthy target is pulled from Traefik.
# 4. Remove it after the test: disable it here. Keep the Pangolin resource and token if mcp-proxy
#    takes over the same subdomain; otherwise set the resource to `enabled: false` and delete it in
#    the dashboard (blueprints never delete resources).
#
# ### Verify
#  systemctl status header-logger
#  curl -s http://127.0.0.1:<port>/healthz                     # ok
#  curl -si http://127.0.0.1:<port>/mcp | head -1              # 401, logged with auth.present false
#  journalctl -u header-logger -f -o cat | jq .
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.services.native.header-logger;

  logger = pkgs.writers.writePython3Bin "header-logger" { flakeIgnore = [ "E501" ]; }
    (builtins.readFile ./header-logger.py);
in
{
  options = {
    # `domains`/`whichDomains`: which Caddy zones it's served on, see modules/types/caddy_domains.nix
    services.native.header-logger = (import ../../../types/caddy_domains.nix { inherit lib; }) // {
      enable = lib.mkEnableOption "Run the temporary request header logger";

      port = lib.mkOption {
        type = types.nullOr types.port;
        default = null;
        description = "Loopback port the logger listens on, behind Caddy.";
      };

      subdomain = lib.mkOption {
        type = types.str;
        default = "mcp";
        description = ''
          Subdomain Caddy serves the logger at on each zone picked by `whichDomains`. Must match the
          Pangolin resource's `subdomain` (its key by default).
        '';
      };

      sopsFile = lib.mkOption {
        type = types.nullOr types.path;
        default = null;
        description = ''
          sops file holding `tokenSecretRef`. Forwarded from `host.sopsFile` by
          `modules/default.nix`.
        '';
      };

      tokenSecretRef = lib.mkOption {
        type = types.str;
        default = "mcp-proxy/token";
        description = ''
          Key path within `sopsFile` holding the bare token (no `Bearer ` prefix) that requests
          must send as `Authorization: Bearer <token>`.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      { assertion = cfg.port != null;
        message = "services.native.header-logger requires 'port' to be set"; }
      { assertion = cfg.sopsFile != null;
        message = "services.native.header-logger requires 'sopsFile', normally forwarded from 'host.sopsFile'"; }
      (f.caddyDomainsAssert "native.header-logger" cfg)
    ];

    # Env file rendered at activation, keeping the token out of the store and unit command line
    secret.templates."header-logger" = {
      filemode = "0400";
      content = ''
        HEADER_LOGGER_TOKEN=${config.secret.ref.${cfg.tokenSecretRef}}
      '';
      secrets.${cfg.tokenSecretRef}.sopsFile = cfg.sopsFile;
      # EnvironmentFile is only read at unit start, so a rotated token needs a restart
      restartUnits = [ "header-logger.service" ];
    };

    systemd.services.header-logger = {
      description = "Temporary request header logger";
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStart = "${lib.getExe logger} 127.0.0.1 ${toString cfg.port}";
        EnvironmentFile = config.secret.templates."header-logger".path;
        Restart = "on-failure";

        # Loopback only: answers Caddy, opens nothing (note 1)
        DynamicUser = true;
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" "~@privileged" ];
      };
    };

    services.native.caddy.enable = lib.mkDefault true;
    services.native.caddy.domains = f.caddyProxies cfg [ { inherit (cfg) subdomain port; } ];
  };
}
