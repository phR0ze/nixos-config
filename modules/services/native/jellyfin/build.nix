# Used for building directly for local tests, against the same nixpkgs this repo pins
#
# ### Build locally
# cd ~/Projects/nixos-config/modules/services/native/jellyfin
# nix build -f ./build.nix
#---------------------------------------------------------------------------------------------------
let
  lock = (builtins.fromJSON (builtins.readFile ../../../../flake.lock)).nodes.nixpkgs.locked;
  pkgs = import (builtins.fetchTarball {
    url = "https://github.com/nixos/nixpkgs/archive/${lock.rev}.tar.gz";
    sha256 = lock.narHash;
  }) {};
in pkgs.callPackage ./package.nix {}
