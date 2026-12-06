# oversight
#
# ### Purpose
# Runs the oversight agent, health and security monitoring for this fleet, through upstream's own
# NixOS module (`services.oversight`, imported from the source pinned in package.nix). Upstream's
# module does the sandboxing, the Pangolin database helper and the build-time config check; this
# module only adds this repo's conventions:
# - The package is `pkgs.oversight` (package.nix, overlaid in modules/nixpkgs.nix)
# - On a Pangolin host (`services.oci.pangolin.enable`) it adds the `pangolinLogs`,
#   `pangolinStatus` and `pangolinClients` sources. All three poll Pangolin's database through
#   upstream's `oversight-pangolin-db` helper, so nothing needs setting up in Pangolin itself and no
#   secret or open port is needed.
# - The admin user joins the agent's group, so `oversight events`, `oversight checks` etc. work
#   without sudo
#
# The logs source keeps the ID `pangolin` of the `pangolinWebhook` source it replaced, so it
# resumes where that event stream left off.
#
# ### Example
#   ```nix
#   apps.security.oversight.enable = true;
#   ```
#   Then check it with `systemctl status oversight oversight-pangolin-db.socket`, `oversight checks`
#   and `oversight events -f` while opening a Pangolin resource.
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.security.oversight;
  pangolin = config.services.oci.pangolin;
  pinned = import ./package.nix;
  dbPath = "/var/lib/${pangolin.name}/config/db/db.sqlite";
in
{
  # Upstream's `self` only feeds the default of `services.oversight.package`, which is always set
  # below, so it's never needed
  imports = [ (import "${pinned.src}/nix/module.nix" { self = null; }) ];

  options = {
    apps.security.oversight = {
      enable = lib.mkEnableOption "Run the oversight agent";

      role = lib.mkOption {
        description = "`hub` for publicly reachable hosts, `edge` for hosts behind NAT";
        type = enum [ "hub" "edge" ];
        default = "hub";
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
      services.oversight.settings.sources = [
        { type = "pangolinLogs"; id = "pangolin"; inherit dbPath; }
        { type = "pangolinStatus"; id = "pangolin-status"; inherit dbPath; }
        { type = "pangolinClients"; id = "pangolin-clients"; inherit dbPath; }
      ];
    })
  ]);
}
