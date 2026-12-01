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

    # 5.1 LPCM over HDMI -> TV -> eARC -> 5.1.4 soundbar: dialog gets the real center channel, and
    # the loudness filter is stereo only, so it would fold the client's surround back down to 2.0
    apps.media.jellyfin.loudness.enable = false;
    services.native.smb.enable = true;
    services.native.keyd.enable = true;

    apps.dev.rust.enable = true;
    apps.dev.flutter.enable = true;
    apps.games.hedgewars.enable = true;
    apps.games.superTuxKart.enable = true;
  };
}
