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
          Keep HDMI outputs streaming silence when idle. A TV/soundbar (especially over ARC/eARC)
          needs a few seconds to re-lock onto the audio stream whenever it stops, swallowing the
          start of whatever plays next, e.g. the first seconds after every unpause. Not suspending
          alone still pauses the device when idle, which stops the stream just the same. And pure
          digital silence (all zeros) still reads as "no signal" to some soundbars, so a few bits
          of inaudible dither noise are added too. May keep some soundbars from auto-standby.
        '';
      };

      headroomNodes = lib.mkOption {
        type = types.listOf types.str;
        default = [ "~alsa_(input|output).usb-Plantronics_Plantronics_BT300M.*" ];
        description = ''
          ALSA node names (`~` prefix for regex) given 1024 frames of extra buffer headroom. Some
          USB devices, e.g. the Plantronics BT300M (16 kHz mono), underrun endlessly ("snd_pcm_avail
          after recover: Broken pipe") when a client asks for low latency, as Chromium/Electron
          always does. The sink then never runs, silently stalling every Web Audio graph on it,
          which breaks voice input in Electron apps like T3 Code.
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
        actions.update-props = {
          "session.suspend-timeout-seconds" = 0;  # WirePlumber: don't close the device when idle
          "node.pause-on-idle" = false;           # PipeWire: keep feeding it silence when idle
          "dither.noise" = 2;                     # Inaudible noise: digital zeros still idle soundbars
        };
      }];
    })

    (lib.mkIf (cfg.enable && cfg.headroomNodes != [ ]) {
      services.pipewire.wireplumber.extraConfig."50-alsa-headroom"."monitor.alsa.rules" = [{
        matches = map (name: { "node.name" = name; }) cfg.headroomNodes;
        actions.update-props."api.alsa.headroom" = 1024;
      }];
    })

    (lib.mkIf cfg.usbAdapter {
      boot.kernelModules = [ "snd-usb-audio" ];
    })
  ];
}
