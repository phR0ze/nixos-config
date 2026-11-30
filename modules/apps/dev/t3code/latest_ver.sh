#!/usr/bin/env nix-shell
#!nix-shell -p cacert curl jq bash --pure -i bash

# Show the latest T3 Code release, for bumping `version` in unwrapped.nix.
# See package.nix's header comment for the full update workflow (hashes, nixpkgs packaging PRs).
release=$(curl -s https://api.github.com/repos/pingdotgg/t3code/releases/latest | jq -r '.tag_name')
echo "Latest T3 Code release: ${release}"
