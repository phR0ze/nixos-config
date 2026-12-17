# satty options
# - Screenshot annotation tool: crop, draw and copy a capture before pasting it elsewhere
#
# ### Details
# - Satty doesn't capture; `satty-shot` pipes a `maim` capture into it, and the annotated image is
#   copied with xclip, which keeps serving the X11 clipboard after satty exits
# - Enter/Ctrl+C copy and exit, Ctrl+S saves to `saveDir`/`saveName` and exits, Ctrl+Shift+S opens a
#   Save As dialog, Esc exits
# - The generated config.toml is deployed to ~/.config/satty for plain `satty` launches and also
#   passed to `satty-shot` with `--config`, so the hotkeys never depend on the deployed copy
#
# ### Satty 0.22 limits
# - The startup color is the first palette entry; the palette is config-file only (no CLI flag)
# - The startup size preset is hard-coded to Medium. `size` maps onto `annotation-size-factor`,
#   which scales every preset: 0.6 makes Medium's line width match Small's
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.media.satty;
  xfce = config.system.desktop.xfce;

  hexColor = "^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$";
  sizeFactors = { small = 0.6; medium = 1.0; large = 1.4; };
  saveDir = lib.removeSuffix "/" cfg.saveDir;

  # saveDir as a shell word, with a leading ~/ expanded to $HOME
  shellSaveDir =
    if lib.hasPrefix "~/" saveDir
    then ''"$HOME"/${lib.escapeShellArg (lib.removePrefix "~/" saveDir)}''
    else lib.escapeShellArg saveDir;

  # Requested color first so satty starts on it, then the rest without duplicates
  palette = [ cfg.color ]
    ++ lib.filter (c: lib.toLower c != lib.toLower cfg.color) cfg.palette;

  configFile = (pkgs.formats.toml { }).generate "satty-config.toml" {
    general = {
      annotation-size-factor =
        if cfg.sizeFactor != null then cfg.sizeFactor else sizeFactors.${cfg.size};
      copy-command = "${pkgs.xclip}/bin/xclip -selection clipboard -t image/png";
      actions-on-enter = [ "save-to-clipboard" ];
      output-filename = "${saveDir}/${cfg.saveName}";
    };
    color-palette.palette = palette;
  };

  # Capture with maim and annotate in satty; copy or save closes satty
  sattyShot = pkgs.writeShellApplication {
    name = "satty-shot";
    runtimeInputs = with pkgs; [ maim xdotool xclip satty ];
    text = ''
      # satty's save is a bare write, so make sure the Ctrl+S target exists
      mkdir -p ${shellSaveDir}

      annotate() {
        satty --config ${configFile} --filename - --early-exit copy,save "$@"
      }

      case "''${1:-region}" in
        region) maim | annotate --fullscreen --initial-tool crop ;;
        screen) maim | annotate --fullscreen --initial-tool arrow ;;
        window) maim --window "$(xdotool getactivewindow)" | annotate --initial-tool arrow ;;
        *)
          echo "Usage: satty-shot [region|screen|window]" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  options = {
    apps.media.satty = {
      enable = lib.mkEnableOption "Install and configure satty with the satty-shot capture script";

      color = lib.mkOption {
        type = str;
        default = "#eb4d4bff";
        description = ''
          Default annotation color as `#RRGGBB` or `#RRGGBBAA`. Becomes the first palette entry,
          which satty selects on startup. Defaults to satty's red.
        '';
      };

      palette = lib.mkOption {
        type = listOf str;
        default = [ "#f0932bff" "#6ab04cff" "#22a6b3ff" "#130f40ff" ];
        description = ''
          Remaining toolbar colors after `color` (keys 2-0), as `#RRGGBB` or `#RRGGBBAA`. An entry
          equal to `color` is dropped. Defaults to satty's own palette minus red.
        '';
      };

      size = lib.mkOption {
        type = enum [ "small" "medium" "large" ];
        default = "small";
        description = ''
          Default annotation size. Satty 0.22 always starts on its Medium preset, so this sets
          `annotation-size-factor` (0.6/1.0/1.4) to make Medium draw at roughly the named size. The
          toolbar still shows Medium selected, and the other presets scale too.
        '';
      };

      sizeFactor = lib.mkOption {
        type = nullOr float;
        default = null;
        example = 0.8;
        description = "Raw `annotation-size-factor`; overrides `size` when set";
      };

      saveDir = lib.mkOption {
        type = str;
        default = "~/Downloads";
        description = ''
          Folder Ctrl+S saves to: an absolute path, or `~/` for the user's home. Created by
          `satty-shot` if missing.
        '';
      };

      saveName = lib.mkOption {
        type = str;
        default = "satty-%Y%m%d-%H%M%S.png";
        description = "File name Ctrl+S saves as; supports chrono `%` formats and must end in .png";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        {
          assertion = lib.all (c: builtins.match hexColor c != null) palette;
          message = "apps.media.satty.color and palette entries must be #RRGGBB or #RRGGBBAA";
        }
        {
          assertion = lib.hasPrefix "/" saveDir || lib.hasPrefix "~/" saveDir;
          message = "apps.media.satty.saveDir must be an absolute path or start with ~/";
        }
        {
          assertion = lib.hasSuffix ".png" cfg.saveName;
          message = "apps.media.satty.saveName must end in .png, the only format satty saves";
        }
      ];

      environment.systemPackages = with pkgs; [ satty maim xdotool sattyShot ];

      files.all.".config/satty/config.toml".copy = configFile;
    }

    # On XFCE, satty-shot replaces xfce4-screenshooter on the screenshot keys
    (lib.mkIf xfce.enable {
      environment.xfce.excludePackages = [ pkgs.xfce4-screenshooter ];

      system.desktop.xfce.shortcuts.commands = {
        "Print" = "satty-shot region";
        "<Shift>Print" = "satty-shot screen";
        "<Alt>Print" = "satty-shot window";
        "<Super>p" = "satty-shot region";
      };
    })
  ]);
}
