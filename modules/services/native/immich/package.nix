# Immich with its machine-learning service on onnxruntime's CUDA execution provider
#
# Only onnxruntime is rebuilt with `cudaSupport` (swapped into the ML service's Python set, so
# rapidocr and immich-model pick it up too) rather than importing nixpkgs with a global
# `cudaSupport`, which would rebuild far more of the closure. The server derivation is untouched -
# only its `machine-learning` passthru, which the upstream module runs, is replaced.
#
# `cudaCapabilities` narrows the GPU generations compiled for by overriding the `config` of
# onnxruntime's own `cudaPackages` scope, leaving the rest of the package set alone. Empty keeps
# nixpkgs' default (every Turing+ generation; cuDNN 9.11+ dropped Maxwell/Pascal/Volta, so
# there's no point targeting an older card).
#
# NCCL is disabled: it only serves multi-GPU collectives, which single-GPU inference never uses, and
# skipping it avoids a long compile. It also dodges nixpkgs' nccl 2.32.3-1 src hash mismatch
# (GitHub `export-subst` drift, fixed upstream in NixOS/nixpkgs@f20ba3c6).
#
# onnxruntime's built-in TensorRT provider is disabled too: Immich never selects it (it uses CUDA,
# or TensorRT-RTX via the separate `onnxruntime_ep_nv_tensorrt_rtx` plugin), and the TensorRT
# 11.3 redist crashes patchelf (`shiftFile: Assertion splitIndex == -1`) in addDriverRunpath.
#
# The ML service is taken from `immichMl` (default: `immich`), which the module passes in from the
# separate `nixpkgs-immich-ml` flake input. Any nixpkgs bump changes onnxruntime's dependency hashes
# and forces the long CUDA recompile even when nothing ML-related changed, so the server follows
# `nixpkgs-unstable` while ML stays on a pin that's already built. Server and ML only talk over
# HTTP, so a patch-level version skew between them is fine; bump the ML pin when an Immich release
# changes `machine-learning/`.
#
# Every `patches/*.patch` is applied to the server/web source in name order, hence the numbered
# `NNN-` prefixes; a new patch needs no change here. Patching the source means Immich is built
# locally rather than fetched from the binary cache (`pnpmDeps` is unaffected - no lockfile edits).
# When an Immich upgrade fails to apply one, rebase it or drop it if upstream now covers it:
#   - 000-shared-person-inherit: a shared person's name/birth date follows the sharer's edits
#     until the recipient sets their own (upstream only copies them once, when shared), after
#     which the sharer's value shows as an "aka". No schema change: "inherited" means empty or
#     still equal to the sharer's value.
#   - 001-shared-person-hidden-inherit: the same for hidden/favorite (upstream keeps them strictly
#     per-user). Booleans have no "unset", so inherited only means equal to the sharer's value.
#   - 002-shared-person-read-only: owning a copy of a shared person is capped by the role it was
#     shared with, so a Read share blocks the recipient from renaming, birth date, hide, favorite,
#     merge, delete and face reassignment (upstream only limits access to the sharer's copy).
#     The web UI has no role picker and always shared as Admin; it now always shares as Read.
#   - 003-shared-link-password-required: every shared link (album or individual assets) needs a
#     password, since they're published through immich-public-proxy. Creating one without, or
#     clearing it on edit, is rejected. Links from before the rule keep working but can't be edited
#     until given one. List them with
#     `sudo -u immich psql immich -c "select id, \"createdAt\" from shared_link where coalesce(password, '') = ''"`
#   - 004-shared-link-no-slug: shared links can't have a custom URL (slug). A slug is guessable,
#     so a link is only reachable by its random 50-byte key, and immich-public-proxy also refuses
#     `/s/<slug>`. Saving an existing slug link requires clearing the field, which removes it. List
#     them with `sudo -u immich psql immich -c "select id, slug from shared_link where slug is not null"`
#   - 005-duplicates-path-tooltip: hovering a duplicates-utility row shows its tooltip (the full,
#     untruncated path on the Path row) instead of the row's label. Upstream added the tooltip in
#     #31468, then #31269 swapped it back to `title ?? tooltip`, which never reaches it; still
#     unfixed upstream as of v4.0.0-rc.1 (issue #30925)
#   - 006-external-capture-date: single-asset date edits also update embedded capture tags in
#     writable external JPEG, MP4 and MOV originals. Web details compares the original with
#     Immich and lets the owner repair an older mismatch one file at a time. Rolling back the
#     package stops future writes but leaves changes to originals in place.
#     The original is updated in place, with nothing created beside it. The edit is prepared and
#     verified in `<mediaLocation>/capture-date/` first and removed afterwards. A folder left there
#     with a `restore-to` file means the write was interrupted: copy the image or video next to it
#     over the path in that file. Without a `restore-to` the original was never touched and the
#     folder can be deleted. On an SMB share forced to another uid the modified time becomes the
#     time of the edit, since only a file's owner can set it.
#---------------------------------------------------------------------------------------------------
{ immich, lib, cudaCapabilities ? [ ], immichMl ? immich }:
let
  machine-learning = immichMl.machine-learning.override (old: {
    python3 = old.python3.override {
      packageOverrides = pyfinal: pyprev: {
        onnxruntime = pyprev.onnxruntime.override (o: {
          onnxruntime = o.onnxruntime.override (ort: {
            cudaSupport = true;
            ncclSupport = false;
            tensorrtSupport = false;
          } // lib.optionalAttrs (cudaCapabilities != [ ]) {
            cudaPackages = ort.cudaPackages.override (cp: {
              config = cp.config // { inherit cudaCapabilities; };
            });
          });
        });
      };
    };
  });
  patches = map (name: ./patches + "/${name}") (builtins.attrNames (lib.filterAttrs
    (name: type: type == "regular" && lib.hasSuffix ".patch" name) (builtins.readDir ./patches)));
in
immich.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ patches;
  passthru = old.passthru // { inherit machine-learning; };
})
