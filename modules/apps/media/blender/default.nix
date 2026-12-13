# Blender 3D modeling, animation and rendering suite
#
# ### Roblox
# With `roblox` set (the default when Roblox Studio is installed), Blender ships Roblox's "Upload to
# Roblox" add-on with its deps (see package.nix), enabled on first launch. Press N in the 3D view,
# open the Roblox tab and log in to upload meshes to Roblox as packages. To import FBX files with
# Studio's 3D importer instead, save them under `apps.games.roblox.projectsDir`, the only folder
# Studio's sandbox can read.
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }:
let
  cfg = config.apps.media.blender;
in
{
  options = {
    apps.media.blender = {
      enable = lib.mkEnableOption "Install Blender 3D creation suite";
      roblox = lib.mkOption {
        type = lib.types.bool;
        default = config.apps.games.roblox.enable && config.apps.games.roblox.studio;
        defaultText = lib.literalExpression
          "config.apps.games.roblox.enable && config.apps.games.roblox.studio";
        description = "Include Roblox's Upload to Roblox add-on.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      (if cfg.roblox then pkgs.callPackage ./package.nix {} else pkgs.blender)
    ];
  };
}
