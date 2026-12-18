# vps configuration
#
# ### Features
# - Minimal headless command line system
# - Isolated from shared fleet config/secrets
# - Hardened for public internet consuption
# --------------------------------------------------------------------------------------------------
{ ... }:

{

  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    layers.console.server = {
      enable = true;
      harden = true;
      lowMemory = true;
    };
    services.oci.pangolin = {
      enable = true;
      pangolinTag = "ee-1.28.3";
      gerbilTag = "1.6.1";
      traefikTag = "v3.8.3";
      crowdsecTag = "v1.8.3";  # agent only, major.minor must not be newer than the host LAPI
      badgerPluginVersion = "v1.8.0";
      crowdsecPluginVersion = "v1.8.4";
      webdavSubdomains = [ "nextcloud" "nextcloud-vpn" ]; # homelab's Nextcloud, see crowdsecAppsecExclusionsText
      mcpSubdomains = [ "mcp" ];                          # homelab's mcp-proxy for family11's Roblox Studio
    };
    apps.security.oversight.enable = true;
  };
}
