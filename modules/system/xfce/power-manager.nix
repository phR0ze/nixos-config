# XFCE Power Manager options
#
# Generate the ~/.config/xfce/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml configuration file
#---------------------------------------------------------------------------------------------------
{ options, config, lib, pkgs, f, ... }: with lib.types;
let
  xfce = config.system.desktop.xfce;
  cfg = xfce.powerManager;

  xmlfile = lib.mkIf xfce.enable
    (pkgs.writeText "xfce4-power-manager.xml" ''
      <?xml version="1.0" encoding="UTF-8"?>
      <channel name="xfce4-power-manager" version="1.0">
        <property name="xfce4-power-manager" type="empty">
          <property name="show-tray-icon" type="bool" value="false"/>
          <property name="presentation-mode" type="bool" value="${f.boolToStr cfg.presentationMode}"/>
          <property name="power-button-action" type="uint" value="4"/>
          <property name="sleep-button-action" type="uint" value="1"/>
          <property name="hibernate-button-action" type="uint" value="2"/>
          <property name="battery-button-action" type="uint" value="1"/>
          <property name="dpms-enabled" type="bool" value="${f.boolToStr cfg.manageDisplayPower}"/>
          <property name="general-notification" type="bool" value="${f.boolToStr cfg.statusNotifications}"/>
        </property>
      </channel>
    '');
in
{
  options = {
    system.desktop.xfce.powerManager = {
      presentationMode = lib.mkOption {
        type = types.bool;
        default = true;
        description = "Enable presentation mode";
      };
      manageDisplayPower = lib.mkOption {
        type = types.bool;
        default = false;
        description = "Enable xfce display power management i.e. dpms";
      };
      statusNotifications = lib.mkOption {
        type = types.bool;
        default = false;
        description = ''
          Show a notification on every battery state change (charging, discharging, fully charged).
          Critical/low battery warnings are shown regardless.
        '';
      };
    };
  };

  # Install the generated xml file
  config = lib.mkIf xfce.enable {
    powerManagement.enable = true;            # Indirectly installs xfce4-power-manager
    files.all.".config/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml".copy = xmlfile;
  };
}
