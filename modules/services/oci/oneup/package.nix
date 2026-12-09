# OneUp container image
#
# Pinned by release tag, manifest digest and Nix hash, and fetched by Nix (`dockerTools.pullImage`),
# which checks the hash at build time. The module `podman load`s it from the store with
# `pull = "never"`, so nothing changes under the tag at runtime. `tag` only names what gets loaded,
# so bump all three together. OneUp's `just release` publishes `:<version>`; copy the prefetch's
# `imageDigest` and `hash` into `digest` and `hash` below:
#   nix run nixpkgs#nix-prefetch-docker -- --image-name ghcr.io/phr0ze/oneup --image-tag <version>
#
# The image is built with Nix from the same nixpkgs pin as this config, so its layers name the same
# glibc/libgcc store paths as skopeo's closure. Nix rejects a fixed-output derivation that refers
# to its inputs, so those references are discarded: the image never uses host store paths, and the
# hash still pins its contents.
#
# Attributes: `name` (registry path), `tag`, `digest`, `image` (`name:tag`) and `file` (the image).
#---------------------------------------------------------------------------------------------------
{ dockerTools }:
let
  name = "ghcr.io/phr0ze/oneup";
  tag = "0.2.4";
  digest = "sha256:39dc221c40288532ba2ad6dd12bb14a0b4f12efffc0cc37e028f64da810316da";
  hash = "sha256-gVp+E0k5S2/UC3i2WpJp1GPrXPiRzVAr84T5uypOqi4=";
in
{
  inherit name tag digest;
  image = "${name}:${tag}";
  file = (dockerTools.pullImage {
    imageName = name;
    imageDigest = digest;
    inherit hash;
    finalImageTag = tag;
  }).overrideAttrs {
    __structuredAttrs = true;
    unsafeDiscardReferences.out = true;
  };
}
