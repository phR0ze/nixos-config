# OneUp container image
#
# Pinned by manifest digest and Nix hash, and fetched by Nix (`dockerTools.pullImage`), which
# checks the hash at build time. The module `podman load`s it from the store with
# `pull = "never"`, so nothing changes under the floating `latest` tag at runtime.
# `services.native.alerts.imageUpdates` reports when `latest` moves to a new digest on ghcr.io. To
# update, copy the prefetch's `imageDigest` and `hash` into `digest` and `hash` below:
#   nix run nixpkgs#nix-prefetch-docker -- --image-name ghcr.io/phr0ze/oneup --image-tag latest
#
# Attributes: `name` (registry path), `tag`, `digest`, `image` (`name:tag`) and `file` (the image).
#---------------------------------------------------------------------------------------------------
{ dockerTools }:
let
  name = "ghcr.io/phr0ze/oneup";
  tag = "latest";
  digest = "sha256:dc58bbd52d89461637aacdcd714afd4339dc88f676e6784e1296fa476b28d3bb";
  hash = "sha256-5fqohzRnJgw6eIrI2wgPKlVi2HWdkBlQ85wa8+vxmkQ=";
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
