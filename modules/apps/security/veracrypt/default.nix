# veracrypt configuration
# Free Open-Source filesystem encryption
#
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.security.veracrypt;

in
{
  options = {
    apps.security.veracrypt = {
      enable = lib.mkEnableOption "Install and configure Veracyrpt";
    };
  };
 
  config = lib.mkIf (cfg.enable) {
    environment.systemPackages = with pkgs; [ veracrypt ];

    # Place veracrypt in the correct XFCE menu
    system.xdg.menu.itemOverrides = [
      {
        categories = "System";
        source = "${pkgs.veracrypt}/share/applications/veracrypt.desktop";
      }
    ];
  };
}
