# Blender with Roblox's "Upload to Roblox" add-on
#
# The add-on (https://github.com/Roblox/roblox-blender-plugin) uploads meshes to Roblox through
# Open Cloud as packages. Upstream pip-installs its Python deps into its own folder on first use,
# which can't work from the read-only store, so the deps come from nixpkgs via `withPackages`
# instead and an empty `dependencies_public` folder tells the add-on they're already installed.
# Blender finds the add-on through `BLENDER_SYSTEM_SCRIPTS`, whose startup script enables it once
# per user.
#---------------------------------------------------------------------------------------------------
{ lib, blender, fetchzip, fetchPypi, stdenvNoCC, symlinkJoin, makeWrapper }:
let
  version = "1.0.5";
  addon = "roblox-blender-plugin";

  # Only dependency missing from nixpkgs
  pyjwt-key-fetcher = blender.pythonPackages.buildPythonPackage rec {
    pname = "pyjwt-key-fetcher";
    version = "0.8.0";
    pyproject = true;
    src = fetchPypi {
      pname = "pyjwt_key_fetcher";
      inherit version;
      hash = "sha256-ag8KldZQO+zn+qQ2ubn1lTIZ8ituJF6aHlG/yTILAUg=";
    };
    build-system = [ blender.pythonPackages.poetry-core ];
    dependencies = with blender.pythonPackages; [ aiocache aiohttp cachetools pyjwt ];
    pythonRelaxDeps = [ "cachetools" ];
    pythonImportsCheck = [ "pyjwt_key_fetcher" ];
  };

  scripts = stdenvNoCC.mkDerivation {
    pname = "blender-roblox-addon";
    inherit version;
    src = fetchzip {
      url = "https://github.com/Roblox/${addon}/releases/download/v${version}/upload-to-roblox-v${lib.replaceStrings [ "." ] [ "-" ] version}.zip";
      hash = "sha256-/q0I3ZPCRDyO9/qX7gwjDPfLh32z3QQ0UKpgqIKan4I=";
    };
    installPhase = ''
      mkdir -p $out/addons $out/startup
      cp -r . $out/addons/${addon}
      mkdir $out/addons/${addon}/dependencies_public

      cat > $out/startup/enable_roblox_addon.py <<'EOF'
      # Enables the Roblox add-on once per user; after that the user's preferences decide
      import addon_utils
      import bpy

      def _enable():
          if "${addon}" not in bpy.context.preferences.addons:
              addon_utils.enable("${addon}", default_set=True, persistent=True)
              bpy.context.preferences.is_dirty = True

      def register():
          bpy.app.timers.register(_enable, first_interval=1.0)

      def unregister():
          pass
      EOF
    '';
  };

  blenderWithDeps = blender.withPackages (ps: with ps; [
    aiohttp aiolimiter certifi cryptography pyjwt pyjwt-key-fetcher python-dateutil six
    urllib3
  ] ++ pyjwt.optional-dependencies.crypto);
in
symlinkJoin {
  name = "blender-${blender.version}";
  paths = [ blenderWithDeps ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    wrapProgram $out/bin/blender --set BLENDER_SYSTEM_SCRIPTS ${scripts}
  '';
  passthru = { inherit scripts; };
  inherit (blender) meta;
}
