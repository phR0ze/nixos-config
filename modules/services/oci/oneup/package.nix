# OneUp container image
#
# Pinned by release tag, manifest digest and Nix hash, and fetched by Nix (`dockerTools.pullImage`),
# which checks the hash at build time. The module `podman load`s it from the store with
# `pull = "never"`, so nothing changes under the tag at runtime. `tag` only names what gets loaded,
# so bump all three together. OneUp's `just release` publishes `:<version>`; copy the prefetch's
# `imageDigest` and `hash` into `digest` and `hash` below:
#   nix run nixpkgs#nix-prefetch-docker -- --image-name ghcr.io/phr0ze/oneup --image-tag <version>
#
# Attributes: `name` (registry path), `tag`, `digest`, `image` (`name:tag`) and `file` (the image).
#---------------------------------------------------------------------------------------------------
{ dockerTools }:
let
  name = "ghcr.io/phr0ze/oneup";
  tag = "0.2.1";
  digest = "sha256:5e3ffaca1e339fb7cfcd95154f6e4e78d283c89626211345e22e2b4ad577b350";
  hash = "sha256-QUmxf1dEzQx9ju1oTR19idPSLRwSCddULyQM7Q/FBR8=";
in
{
  inherit name tag digest;
  image = "${name}:${tag}";
  file = dockerTools.pullImage {
    imageName = name;
    imageDigest = digest;
    inherit hash;
    finalImageTag = tag;
  };
}
