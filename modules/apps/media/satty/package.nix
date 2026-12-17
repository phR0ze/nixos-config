# satty pinned ahead of nixpkgs
#
# 0.23.0 adds the `[style]` config section (startup size, presets, per-tool styles), which the
# module uses to start on the small line width. nixpkgs still ships 0.22.0.
#
# ### Updating
# 1. Bump `version`, set both hashes to ""
# 2. Build, and copy each reported hash in (src first, then cargoDeps)
#---------------------------------------------------------------------------------------------------
{ satty, fetchFromGitHub, rustPlatform, libxkbcommon }:

satty.overrideAttrs (finalAttrs: old: {
  version = "0.23.0";

  src = fetchFromGitHub {
    owner = "Satty-org";
    repo = "Satty";
    rev = "v${finalAttrs.version}";
    hash = "sha256-TYGbFSME0CEdezN5yEB2OXrq8WQ3Wvv9Eb0NIUSCaE4=";
  };

  cargoDeps = rustPlatform.fetchCargoVendor {
    inherit (finalAttrs) pname version src;
    hash = "sha256-V/lk+wodk3/FNvcIK5JLGqk3P3iruaPRRuT+a3VWP+k=";
  };

  # 0.23 keybinding tests link xkbcommon (dev-dependency)
  buildInputs = old.buildInputs ++ [ libxkbcommon ];
})
