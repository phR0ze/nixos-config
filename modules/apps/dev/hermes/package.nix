# Hermes Agent package
#
# The `hermes` CLI and TUI, built against this repo's nixpkgs and overlaid as `pkgs.hermes-agent` in
# modules/nixpkgs.nix. Rather than repeat upstream's build, this calls its own nix/packages.nix (a
# flake-parts module) with the inputs its flake would pass, each loaded through its project's
# non-flake entry point, and takes the same `default` package the flake exports (`full`, with all
# portable integrations).
#
# This file is both the pins and the package: an attrset whose `__functor` is the callPackage
# function, so `callPackage ./package.nix {}` builds it while `(import ./package.nix).src` gives
# default.nix the source (for upstream's config merge script). Everything is fetched with
# `builtins.fetchTarball`: uv2nix reads Hermes' uv.lock while evaluating, so `fetchFromGitHub`
# would be import-from-derivation.
#
# ### Bumping
# Prefer tagged releases over `main` or canaries: upstream treats Nix as a best-effort platform.
# 1. Set `rev` to the release tag's commit, and `version`/`lastModified` to match
# 2. Update each hash: `nix flake prefetch github:<owner>/<repo>/<rev> --json | jq -r .hash`
#    (that also prints `.locked.lastModified`)
# 3. Copy the `inputs` revs from the new rev's flake.lock and prefetch their hashes the same way
#---------------------------------------------------------------------------------------------------
let
  fetch = { owner, repo, rev, hash }: builtins.fetchTarball {
    url = "https://github.com/${owner}/${repo}/archive/${rev}.tar.gz";
    sha256 = hash;
  };

  version = "0.23.5"; # The release `rev` is tagged as; upstream's pyproject says 0.0.0, so nothing checks it
  rev = "a428f5344f777ccafe389c79d5b09384abef1437"; # 2026.11.28
  lastModified = 1795830528;
  src = fetch {
    owner = "NousResearch";
    repo = "hermes-agent";
    inherit rev;
    hash = "sha256-m+OPOynOphNSD8keZwUpqCQzkQEJYKDMbP1sWgY0NuI=";
  };

  # Hermes' own flake inputs, as its flake.lock pins them at `rev`
  inputs = {
    uv2nix = fetch {
      owner = "pyproject-nix";
      repo = "uv2nix";
      rev = "0fdaa03ea3c3c16dbb1fe4d69108f07227a4b42d";
      hash = "sha256-UWo7wDPi00YXOI1Io7g4vGKuCSPJ863kHJVDzsgqtoM=";
    };
    pyproject-nix = fetch {
      owner = "pyproject-nix";
      repo = "pyproject.nix";
      rev = "ddc400a6883b042646d0940e65971bb7f7e96107";
      hash = "sha256-vcCAvhtA7hG+/gOge29hYHy7I/dLkIsr5nLx4sFEQic=";
    };
    pyproject-build-systems = fetch {
      owner = "pyproject-nix";
      repo = "build-system-pkgs";
      rev = "a17819c85163988e063806ffc4f6d2716bc8ead8";
      hash = "sha256-mGOkvueuMGSRiD75ccxFzfEvSlIU9ztjFluHMKOtogY=";
    };
  };
in
{
  inherit version rev src;

  __functor = _: { lib, pkgs }:
    let
      pyproject-nix = import inputs.pyproject-nix { inherit lib; };
      uv2nix = import inputs.uv2nix { inherit lib pyproject-nix; };
      pyproject-build-systems = import inputs.pyproject-build-systems { inherit lib uv2nix pyproject-nix; };

      upstream = import "${src}/nix/packages.nix" {
        inputs = {
          inherit uv2nix pyproject-nix pyproject-build-systems;
          # Read for the version stamp and update check, as from the flake's own `self`
          self = { inherit rev lastModified; };
        };
      };
    in
    (upstream.perSystem { inherit pkgs lib; inputs' = { }; }).packages.default;
}
