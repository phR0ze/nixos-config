# dconf options
#
# ### Details
# - implemented in nixpkgs/nixos/modules/programs/dconf.nix
# - run `dconf watch /` to monitor changes
#
# ### Color scheme
# Apps that follow the desktop's light/dark preference (Electron apps like T3 Code, Firefox, GTK4)
# read it from the XDG settings portal's `org.freedesktop.appearance color-scheme`, not from the
# GTK theme name. The portal's Settings come from the xapp backend, then gtk, which read
# `org.x.apps.portal` and `org.gnome.desktop.interface` respectively, so `colorScheme` sets both.
# These are defaults: a value the user sets (e.g. with gsettings) still wins.
# - Check what apps see: gdbus call --session --dest org.freedesktop.portal.Desktop
#   --object-path /org/freedesktop/portal/desktop
#   --method org.freedesktop.portal.Settings.ReadOne org.freedesktop.appearance color-scheme
#   (1 = dark, 2 = light, 0 = no preference, which apps treat as light)
#---------------------------------------------------------------------------------------------------
{ config, lib, ... }: with lib.types;
let
  cfg = config.system.dconf;

  # Dark GTK themes (Arc-Dark, Adwaita-dark, ...) imply a dark preference
  darkGtkTheme = lib.hasInfix "dark" (lib.toLower config.system.x11.xft.gtkTheme);

in
{
  options = {
    system.dconf = { 
      enable = lib.mkEnableOption "Enable dconf";
      gtk = {
        orderDirsFirst = lib.mkOption {
          type = types.bool;
          default = true;
          description = "Order directories before files in file pickers";
        };
      };
      colorScheme = lib.mkOption {
        type = enum [ "default" "prefer-dark" "prefer-light" ];
        default = if darkGtkTheme then "prefer-dark" else "default";
        defaultText = lib.literalExpression
          ''if system.x11.xft.gtkTheme contains "dark" then "prefer-dark" else "default"'';
        description = "Light/dark preference the desktop portal reports to apps (see header)";
      };
    };
  };

  config = lib.mkIf (cfg.enable) {
    # Inspiration
    # https://github.com/eribertto/wimpy-nix-config/blob/28a66113895abce9baa20a70f85d3ced0148a9c1/nixos/_mixins/desktop/gnome/default.nix#L52
    programs.dconf = {
      enable = true;
      profiles = {
        user.databases = [{
          settings = {
            "ca/desrt/dconf-editor" = {
              show-warning = false;
            };

            # GTK 3 support
            "org/gtk/settings/file-chooser" = {
              show-hidden = true;
              sort-directories-first = true;
            };

            # GTK 4 support
            "org/gtk/gtk4/settings/file-chooser" = {
              show-hidden = true;
              sort-directories-first = true;
            };

            # Portal color scheme (see header): xapp backend, then gtk
            "org/x/apps/portal".color-scheme = cfg.colorScheme;
            "org/gnome/desktop/interface".color-scheme = cfg.colorScheme;
          };
        }];
      };
    };
  };
}
