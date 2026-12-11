# Rojo Studio plugin
#
# The `Rojo.rbxm` plugin from the Rojo GitHub release matching nixpkgs' `rojo` CLI. The plugin and
# CLI refuse to connect across versions, and the Creator Store copy auto-updates past nixpkgs, so
# this pins the plugin to the CLI instead. When nixpkgs bumps `rojo` the assertion below fails the
# build; bump `version` and `hash` to match.
#---------------------------------------------------------------------------------------------------
{ lib, fetchurl, rojo }:
let
  version = "7.7.1";
in
assert lib.assertMsg (rojo.version == version)
  "roblox: Rojo plugin ${version} doesn't match nixpkgs rojo ${rojo.version}; bump package.nix";
fetchurl {
  name = "rojo-plugin-${version}.rbxm";
  url = "https://github.com/rojo-rbx/rojo/releases/download/v${version}/Rojo.rbxm";
  hash = "sha256-UKjYPbh96rTWX9YQDrdDlt4jI1WxronGQQNdAsSdtvQ=";
}
