# Shared `nixpkgs.config`/`nixpkgs.overlays` for every host, plus `install` and `iso`. Expressed as
# an ordinary NixOS module (rather than pre-building `pkgs` externally in flake.nix) so that a
# host's own configuration.nix can add to `nixpkgs.config`/`nixpkgs.overlays` itself - the module
# system merges nixpkgs.config key-wise and nixpkgs.overlays as a list, so per-host additions
# (e.g. an extra permittedInsecurePackages entry) compose for free without flake.nix needing to
# know about them.
{ inputs, ... }:
{
  nixpkgs.config = {
    allowUnfreePredicate = pkg: true;
    android_sdk.accept_license = true;
    nvidia.acceptLicense = true;
  };

  nixpkgs.overlays = [
    (final: prev: {
      # Include custom packages in the global pkgs variable to make them available throughout the
      # codebase rather than having to call them with a full path. Note package.nix is used rather
      # than default.nix, as default.nix is reserved for option definitions.
      clu = final.callPackage ./system/env/clu/package.nix { src = inputs.self; };
      arcologout = final.callPackage ../packages/arcologout {};
      desktop-assets = final.callPackage ../packages/desktop-assets {};
      opencode = final.callPackage ../modules/apps/dev/opencode/package.nix {};
      rdutil = final.callPackage ../modules/apps/dev/rdutil/package.nix {};
      rustdesk-flutter = final.callPackage ../modules/apps/network/rustdesk/package.nix {
        rustdesk-flutter = prev.rustdesk-flutter;
      };
      tinymediamanager = final.callPackage ../modules/apps/media/tinymediamanager/package.nix {};
      hermes-agent = final.callPackage ../modules/apps/dev/hermes/package.nix {};
      oversight = final.callPackage ../modules/apps/security/oversight/package.nix {};
    } // (let
      pkgsUnstable = import inputs.nixpkgs-unstable {
        system = prev.stdenv.hostPlatform.system;
        config.allowUnfreePredicate = pkg: true;
        config.android_sdk.accept_license = true;
        config.nvidia.acceptLicense = true;
      };
      in {
        firefight = pkgsUnstable.callPackage ../modules/services/native/firefight/package.nix {};
        t3code = pkgsUnstable.callPackage ../modules/apps/dev/t3code/package.nix {};

        # antigravity-cli: T3 Code needs 1.5.1+ and recommends 1.5.22+, nixpkgs' is older
        # caddy/postgresql_17: security fixes (Caddy 2.11.8 path bypasses, PostgreSQL 17.12) ahead of nixpkgs
        # crowdsec: host LAPI ahead of nixpkgs; the Pangolin stack's agent container must not be a newer major.minor
        antigravity-cli = pkgsUnstable.antigravity-cli;
        caddy = pkgsUnstable.caddy;
        codex = pkgsUnstable.codex;
        crowdsec = pkgsUnstable.crowdsec;
        immich = pkgsUnstable.immich;
        postgresql_17 = pkgsUnstable.postgresql_17;
        vscode = pkgsUnstable.vscode;
        zed-editor = pkgsUnstable.zed-editor;
        zoom-us = pkgsUnstable.zoom-us;
        rust-analyzer = pkgsUnstable.rust-analyzer;
        rust-lang.rust-analyzer = pkgsUnstable.vscode-extensions.rust-lang.rust-analyzer;
        vadimcn.vscode-lldb = pkgsUnstable.vscode-extensions.vadimcn.vscode-lldb;
        vaultwarden = pkgsUnstable.vaultwarden;
        yt-dlp = pkgsUnstable.yt-dlp;
      })
    )
  ];
}
