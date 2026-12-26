# oversight package
#
# The `oversight` binary (agent and CLI), built by upstream's nix/package.nix against this repo's
# nixpkgs and overlaid as `pkgs.oversight` in modules/nixpkgs.nix. The test suite is skipped: it
# runs in the oversight repo, and isn't worth building on small VPSes.
#
# This file is both the pin and the package: an attrset whose `__functor` is the callPackage
# function, so `callPackage ./package.nix {}` builds it while `(import ./package.nix).src` gives
# default.nix the source without `pkgs`. default.nix needs that to import upstream's NixOS module,
# since imports are resolved before `pkgs` exists. The source is fetched with
# `builtins.fetchTarball` for the same reason: `fetchFromGitHub` would be import-from-derivation.
#
# ### Bumping
# Set `rev` to the new commit and `version` to its Cargo.toml workspace version, then update `hash`:
#   nix flake prefetch github:phR0ze/oversight/<rev> --json | jq -r .hash
#---------------------------------------------------------------------------------------------------
let
  version = "0.8.0";
  rev = "4f13f4c75a1a4f0413dbde18269d1359dcf2b6b6"; # 2026.12.10
  src = builtins.fetchTarball {
    url = "https://github.com/phR0ze/oversight/archive/${rev}.tar.gz";
    sha256 = "sha256-pHJppf4kwsQfdWX3ytqxwM27tweB6A4I4jp6tW2unHQ=";
  };
in
{
  inherit version rev src;

  __functor = _: { lib, callPackage }:
    let
      pkg = callPackage "${src}/nix/package.nix" { inherit src; };
    in
    assert lib.assertMsg (pkg.version == version)
      "oversight: package.nix says ${version} but the pinned Cargo.toml is ${pkg.version}";
    pkg.overrideAttrs { doCheck = false; };
}
