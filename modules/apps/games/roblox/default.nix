# Roblox via Sober (Flatpak), with optional Roblox Studio via Vinegar (Flatpak, runs under Wine)
#
{ config, lib, ... }:
let
  cfg = config.apps.games.roblox;
in
{
  options = {
    apps.games.roblox = {
      enable = lib.mkEnableOption "Install and config roblox";
      studio = lib.mkEnableOption "Install Roblox Studio via Vinegar";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      apps.system.flatpak = {
        enable = true;
        packages = [{
          appId = "org.vinegarhq.Sober";
          env.PULSE_SERVER = "unix:/run/user/1000/pulse/native";
        }];
      };
    })
    (lib.mkIf (cfg.enable && cfg.studio) {
      apps.system.flatpak.packages = [{ appId = "org.vinegarhq.Vinegar"; }];
    })
  ];
}
