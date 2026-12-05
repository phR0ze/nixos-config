# oversight
#
# ### Purpose
# Runs the oversight agent, health and security monitoring for this fleet, through upstream's own
# NixOS module (`services.oversight`, imported from the source pinned in package.nix). Upstream's
# module does the sandboxing, the Pangolin database helper and the build-time config check; this
# module only adds this repo's conventions:
# - The package is `pkgs.oversight` (package.nix, overlaid in modules/nixpkgs.nix)
# - On a Pangolin host (`services.oci.pangolin.enable`) it adds the `pangolinWebhook` and
#   `pangolinClients` sources. The webhook listens on the stack bridge's gateway address and the
#   firewall opens its port only to the pangolin container, the same way Pangolin's own module
#   opens the host LAPI.
# - The admin user joins the agent's group, so `oversight events`, `oversight checks` etc. work
#   without sudo
#
# ### Secrets
# The webhook's bearer token comes from this host's sops secrets (`sopsFile`, forwarded from
# `host.sopsFile` by modules/default.nix). It stays readable by root only; systemd hands it to the
# agent as a credential:
#   ```yaml
#   oversight:
#     pangolinToken: <random>   # e.g. `openssl rand -hex 32`
#   ```
#
# ### Pangolin setup (manual, once per host)
# In the Pangolin UI: Logs & Analytics -> Event Streaming -> HTTP Webhook, with
# - URL `http://<gateway>:<port>`, e.g. `http://10.89.130.1:9872` for the default `subnet`. Use the
#   gateway address, not `host.containers.internal`: the webhook listens on the gateway only.
# - Bearer token: the `pangolinToken` secret above
# - Payload format: JSON array
# Pangolin only streams what it records after the destination exists.
#
# ### Example
#   ```nix
#   apps.security.oversight.enable = true;
#   ```
#   Then check it with `systemctl status oversight oversight-pangolin-db.socket`, `oversight checks`
#   and `oversight events -f` while opening a Pangolin resource.
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.apps.security.oversight;
  pangolin = config.services.oci.pangolin;
  pinned = import ./package.nix;

  # Same addressing as the Pangolin module: gateway .1, pangolin .2
  bridge = f.contBridge pangolin.name;
  gatewayIp = f.hostInSubnet pangolin.subnet 1;
  pangolinIp = f.hostInSubnet pangolin.subnet 2;
  dbPath = "/var/lib/${pangolin.name}/config/db/db.sqlite";
in
{
  # Upstream's `self` only feeds the default of `services.oversight.package`, which is always set
  # below, so it's never needed
  imports = [ (import "${pinned.src}/nix/module.nix" { self = null; }) ];

  options = {
    apps.security.oversight = {
      enable = lib.mkEnableOption "Run the oversight agent";

      sopsFile = lib.mkOption {
        description = ''
          Path to this host's sops-encrypted secrets file holding the webhook token. Nullable so
          modules/default.nix can forward `host.sopsFile` here unconditionally - required via an
          assertion on a Pangolin host.
        '';
        type = nullOr path;
        default = null;
      };

      role = lib.mkOption {
        description = "`hub` for publicly reachable hosts, `edge` for hosts behind NAT";
        type = enum [ "hub" "edge" ];
        default = "hub";
      };

      port = lib.mkOption {
        description = "Port the Pangolin webhook listens on, from 1024 up";
        type = ints.between 1024 65535;
        default = 9872;
      };

      tokenSecretRef = lib.mkOption {
        description = "Key path within `sopsFile` holding the Pangolin webhook's bearer token";
        type = str;
        default = "oversight/pangolinToken";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      services.oversight = {
        enable = true;
        package = pkgs.oversight;
        settings.role = cfg.role;
      };

      system.users.admin.extraGroups = [ config.services.oversight.group ];
    }

    (lib.mkIf pangolin.enable {
      assertions = [
        {
          assertion = cfg.sopsFile != null;
          message = "apps.security.oversight.sopsFile must be set on a Pangolin host, for the webhook token";
        }
      ];

      secret.files.${cfg.tokenSecretRef} = {
        sopsFile = cfg.sopsFile;
        restartUnits = [ "oversight.service" ];
      };

      services.oversight.settings.sources = [
        {
          type = "pangolinWebhook";
          id = "pangolin";
          listen = "${gatewayIp}:${toString cfg.port}";
          tokenFile = config.secret.files.${cfg.tokenSecretRef}.path;
          inherit dbPath;
        }
        {
          type = "pangolinClients";
          id = "pangolin-clients";
          inherit dbPath;
        }
      ];

      networking.firewall.extraInputRules = ''
        iifname "${bridge}" ip saddr ${pangolinIp} tcp dport ${toString cfg.port} accept
      '';
    })
  ]);
}
