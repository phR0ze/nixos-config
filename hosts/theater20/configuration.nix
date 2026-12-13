# Theater20 configuration
#
# ### Features
# - Theater focused desktop deployment
# --------------------------------------------------------------------------------------------------
{ ... }:
{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    host.boot.efi = true;
    host.autologin = false;
    host.nix.cache.enable = true;
    host.desktop.xfce.theater = true;

    devices.gpu.intel.enable = true;

    services.native.smb.enable = true;
    services.native.keyd.enable = true;
    services.native.firefight = { client.enable = true; clientUi.enable = false; };

    apps.dev.rust.enable = true;
    apps.dev.flutter.enable = true;
    apps.media.blender.enable = true;
    apps.games.hedgewars.enable = true;
    apps.games.superTuxKart.enable = true;
    apps.games.steam.remotePlay.client.enable = true;
  };
}
