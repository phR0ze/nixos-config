# T3 Code SnapShots helper for X11 sessions (e.g. XFCE) - local, not from nixpkgs or upstream
#
# Upstream's Linux SnapShots only support Wayland desktops. This helper finds and captures the
# focused X11 window and watches modifier-pair shortcuts; patches/0001-feat-snapshot-x11-capture.patch
# wires it into the desktop app through T3CODE_X11_CAPTURE_HELPER_PATH (set in package.nix).
#
# ### Test it outside T3 Code
# nix build -f ./build.nix x11SnapShot
# ./result/bin/t3-x11-snap-shot active
# ./result/bin/t3-x11-snap-shot capture <id from active> /tmp/capture.png
# ./result/bin/t3-x11-snap-shot watch-pair shift      # press both Shift keys, Ctrl+C to stop
#---------------------------------------------------------------------------------------------------
{
  lib,
  rustPlatform,
}:

rustPlatform.buildRustPackage {
  pname = "t3-x11-snap-shot";
  version = "0.1.0";

  # Only the crate sources: a local `target/` from an editor or cargo build must not leak in
  src = lib.fileset.toSource {
    root = ./x11-snap-shot;
    fileset = lib.fileset.unions [
      ./x11-snap-shot/Cargo.toml
      ./x11-snap-shot/Cargo.lock
      ./x11-snap-shot/src
    ];
  };
  cargoLock.lockFile = ./x11-snap-shot/Cargo.lock;

  meta = {
    description = "X11 window capture helper for T3 Code SnapShots";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "t3-x11-snap-shot";
  };
}
