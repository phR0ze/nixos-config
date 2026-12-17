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
# - `package.nix` pins satty 0.23.0 ahead of nixpkgs (0.22.0) for the `[style]` config section
#
# ### Style
# - The startup color is the first palette entry; the palette is config-file only (no CLI flag)
# - `size` sets the shared `[style] size` (line width of pen, brush, line, arrow, rectangle and
#   ellipse) to that S/M/L preset. Text, marker, highlighter and the blur tools keep their own
#   presets and start on Medium
# - Crop finishes when the drag is released; Enter always copies, Esc always exits, and Ctrl+Z
#   undoes a crop
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.media.satty;
  xfce = config.system.desktop.xfce;

  satty = pkgs.callPackage ./package.nix { };

  hexColor = "^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$";

  # Satty's shared S/M/L presets; the toolbar shows the preset matching `[style] size` pressed
  sizePresets = { small = 3; medium = 5; large = 7; };
  saveDir = lib.removeSuffix "/" cfg.saveDir;

  # Requested color first so satty starts on it, then the rest without duplicates
  palette = [ cfg.color ]
    ++ lib.filter (c: lib.toLower c != lib.toLower cfg.color) cfg.palette;

  configFile = (pkgs.formats.toml { }).generate "satty-config.toml" {
    general = {
      copy-command = "${pkgs.xclip}/bin/xclip -selection clipboard -t image/png";
      actions-on-enter = [ "save-to-clipboard" ];
      # No title bar/borders on the non-fullscreen window capture either
      no-window-decoration = true;
      output-filename = "${saveDir}/${cfg.saveName}";
    } // lib.optionalAttrs (cfg.sizeFactor != null) {
      annotation-size-factor = cfg.sizeFactor;
    };
    style.size = sizePresets.${cfg.size};
    color-palette.palette = palette;
  };

  # Capture with maim and annotate in satty; copy or save closes satty
  sattyShot = pkgs.writeShellApplication {
    name = "satty-shot";
    runtimeInputs = [ satty ] ++ (with pkgs; [ maim xdotool xclip ]);
    text = ''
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
        description = "Line width preset satty starts on (satty's shared S/M/L: 3/5/7 px)";
      };

      sizeFactor = lib.mkOption {
        type = nullOr float;
        default = null;
        example = 0.8;
        description = ''
          Raw `annotation-size-factor`, scaling the line and font sizes once at startup; unset
          keeps 1.0
        '';
      };

      saveDir = lib.mkOption {
        type = str;
        default = "~/Downloads";
        description = ''
          Folder Ctrl+S saves to: an absolute path, or `~/` for the user's home. Satty creates it
          if missing.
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

      environment.systemPackages = [ satty sattyShot ] ++ (with pkgs; [ maim xdotool ]);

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
