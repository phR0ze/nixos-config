# Jellyfin server with local patches
#
# Every `patches/*.patch` is applied to the server source in name order, hence the numbered
# `NNNN-` prefixes; a new patch needs no change here. Patching the source means the server is built
# locally rather than fetched from the binary cache (`nugetDeps` is unaffected - no package
# reference changes). jellyfin-web is a separate package and stays cached.
#
# When a Jellyfin upgrade fails to apply one, rebase it or drop it if upstream now covers it:
#   - 0001-fix-library-collage-parental-limits: a library's auto-generated collage image only uses
#     titles every enabled user who can open that library may see (lowest max parental rating
#     among them, plus their blocked unrated item kinds and blocked tags). Upstream builds it once
#     with no user, so a kids account sees artwork from titles above its limit (jellyfin#10195,
#     jellyfin#12855; PR jellyfin#18777 only covers blocked tags). Music libraries and allowed-tag
#     rules are unchanged. Collages refresh every 7 days, so a user restriction change shows up
#     then, or at once by deleting the library's image and running a library scan
#---------------------------------------------------------------------------------------------------
{ jellyfin, lib }:
let
  patches = map (name: ./patches + "/${name}") (builtins.attrNames (lib.filterAttrs
    (name: type: type == "regular" && lib.hasSuffix ".patch" name) (builtins.readDir ./patches)));
in
jellyfin.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ patches;
})
