# Audio configuration
#
# ### Details
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.devices.audio;
in
{
  options = {
    devices.audio = {
      enable = lib.mkEnableOption "Install and configure audio";

      usbAdapter = lib.mkEnableOption ''
        loading snd-usb-audio at boot for a USB-to-3.5mm audio adapter (e.g. C-Media Unitek
        Y-247A). The module doesn't always autoload, leaving only the adapter's HID control
        interface bound and its analog output silent
      '';

      hdmiKeepAwake = lib.mkOption {
        type = types.bool;
        default = true;
        description = ''
          Keep HDMI outputs open instead of letting WirePlumber suspend them after 5 idle seconds.
          A TV/soundbar (especially over ARC/eARC) needs a few seconds to re-lock onto the audio
          stream every time it resumes, swallowing the start of whatever plays next, e.g. the
          first seconds after every unpause. May keep some soundbars from auto-standby.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      # Enable the realtime service for scheduling user processes like pipewire for realtime access
      security.rtkit.enable = true;

      # Enable pipewire as the goforward audio solution
      services.pipewire = {
        enable = true;
        alsa.enable = true;               # Enable ALSA support
        pulse.enable = true;              # Enable pulse emulation
      };

      # Additional supporting packages
      environment.systemPackages = with pkgs.xfce // pkgs; [
        pavucontrol                       # Xfce default, pulse audio controller
      ];
    })

    (lib.mkIf (cfg.enable && cfg.hdmiKeepAwake) {
      services.pipewire.wireplumber.extraConfig."50-hdmi-keep-awake"."monitor.alsa.rules" = [{
        matches = [ { "node.name" = "~alsa_output.*hdmi.*"; } ];
        actions.update-props."session.suspend-timeout-seconds" = 0;
      }];
    })

    (lib.mkIf cfg.usbAdapter {
      boot.kernelModules = [ "snd-usb-audio" ];
    })
  ];
}
