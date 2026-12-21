# Jellyfin server and web client with local patches
#
# Every `patches/server/*.patch` is applied to the server source and every `patches/web/*.patch` to
# jellyfin-web, each in name order, hence the numbered `NNNN-` prefixes; a new patch needs no
# change here. The server serves the patched web client (`--webdir`) to every browser and to
# jellyfin-desktop, which loads it from the server rather than bundling its own. Patching means
# both are built locally rather than fetched from the binary cache (`nugetDeps`/`npmDepsHash` are
# unaffected - no dependency changes).
#
# When a Jellyfin upgrade fails to apply one, rebase it or drop it if upstream now covers it:
#   - server/0001-fix-library-collage-parental-limits: a library's auto-generated collage image
#     only uses titles every enabled user who can open that library may see (lowest max parental
#     rating among them, plus their blocked unrated item kinds and blocked tags). Upstream builds
#     it once with no user, so a kids account sees artwork from titles above its limit
#     (jellyfin#10195, jellyfin#12855; PR jellyfin#18777 only covers blocked tags). Music libraries
#     and allowed-tag rules are unchanged. Collages refresh every 7 days, so a user restriction
#     change shows up then, or at once by deleting the library's image and running a library scan
#   - web/0001-feat-escape-goes-back: Escape goes back in the desktop layout like Alt+Left (upstream
#     only in the TV layout), except in a text field, in fullscreen, on the video player and with
#     nothing to go back to (src/scripts/keyboardNavigation.js). Clients pick it up on reload
#---------------------------------------------------------------------------------------------------
{ jellyfin, jellyfin-web, lib }:
let
  patchesIn = dir: map (name: dir + "/${name}") (builtins.attrNames (lib.filterAttrs
    (name: type: type == "regular" && lib.hasSuffix ".patch" name) (builtins.readDir dir)));

  web = jellyfin-web.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ patchesIn ./patches/web;
  });
in
(jellyfin.override { jellyfin-web = web; }).overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ patchesIn ./patches/server;
  passthru = (old.passthru or { }) // { jellyfin-web = web; };
})
