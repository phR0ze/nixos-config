# Ghost container images
#
# Ghost and its MySQL, each pinned by tag, manifest digest and Nix hash, and fetched by Nix
# (`dockerTools.pullImage`), which checks the hash at build time. The module `podman load`s them
# from the store with `pull = "never"`, so nothing changes under a tag at runtime. `tag` only names
# what gets loaded, so bump all three together from the prefetch's `imageDigest` and `hash`:
#   nix run nixpkgs#nix-prefetch-docker -- --image-name docker.io/library/ghost --image-tag <tag>
#   nix run nixpkgs#nix-prefetch-docker -- --image-name docker.io/library/mysql --image-tag <tag>
#
# MySQL tracks the major upstream's ghost-docker compose pins rather than the newest release; a
# major bump needs a dump/restore.
#
# Each entry: `name` (registry path), `tag`, `digest`, `image` (`name:tag`) and `file` (the image).
#---------------------------------------------------------------------------------------------------
{ dockerTools }:
let
  pin = { name, tag, digest, hash }: {
    inherit name tag digest;
    image = "${name}:${tag}";
    file = dockerTools.pullImage {
      imageName = name;
      imageDigest = digest;
      inherit hash;
      finalImageTag = tag;
    };
  };
in
{
  ghost = pin {
    name = "docker.io/library/ghost";
    tag = "6.81.0";
    digest = "sha256:f28d0e4365f3d3e8993b641f04f01e36e32c454defba15dcda8a530e24f6570d";
    hash = "sha256-5Djl5jOQrdF97ytUOc85f/7bWA4LZmXkq6HI5xPmcPo=";
  };

  mysql = pin {
    name = "docker.io/library/mysql";
    tag = "8.0.46";
    digest = "sha256:7dcddc01f13bab2f15cde676d44d01f61fc9f99fe7785e86196dfc07d358ae2b";
    hash = "sha256-q7J8LvZpAJbvkvF3FeOLJ/IVjDe9XQLkVcGrWo0YZTA=";
  };
}
