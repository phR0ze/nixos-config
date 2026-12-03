{
  inputs = {
    # nixos-unstable from 2026.10.30
    nixpkgs.url = "github:nixos/nixpkgs/1c89083e451e891152365b799595cf7790a43325";

    # nixos-unstable from 2026.11.17, kept ahead of nixpkgs for the packages overlaid in
    # modules/nixpkgs.nix
    nixpkgs-unstable.url = "github:nixos/nixpkgs/04906337b6d53e8bb0eaf0470ae9f070a4d4eb55";

    # nixos-unstable from 2026.10.23 (Immich ML 3.3.5), only used by homelab's CUDA Immich
    # machine-learning. Pinned apart from nixpkgs-unstable so a server bump doesn't recompile
    # onnxruntime with CUDA; bump it only when the ML service itself needs to move.
    nixpkgs-immich-ml.url = "github:nixos/nixpkgs/3ec636362e1816bc2f0888fa0fa2c69f1bc9e504";

    # Flake inputs can't be conditional on which host so declared here, but only gets used by macbook
    # nixos-hardware from 2026.12.01. Its apple-t2 kernel pins its own source and t2linux patch set,
    # so a nixpkgs kernel bump no longer breaks the patches. Its nixpkgs input is only for its own
    # checks; following ours avoids fetching a second copy.
    nixos-hardware.url = "github:nixos/nixos-hardware/274a526859231d19c0de183ffb3b97857461b6c8";
    nixos-hardware.inputs.nixpkgs.follows = "nixpkgs";

    # Hermes Agent v0.23.5 from 2026.11.28, see modules/apps/dev/hermes. Built against our nixpkgs
    # rather than its own pin; its other inputs already follow its nixpkgs. home-manager is only
    # used by its own flake checks, so it's nulled out rather than locked and fetched.
    hermes-agent.url = "github:NousResearch/hermes-agent/a428f5344f777ccafe389c79d5b09384abef1437";
    hermes-agent.inputs.nixpkgs.follows = "nixpkgs";
    hermes-agent.inputs.home-manager.follows = "";

    nix-weave.url = "github:phR0ze/nix-weave";
    nix-weave.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, ... }@inputs: let
    _args = import ./args.nix;
    lib = nixpkgs.lib;

    system = _args.host.arch;

    # Minimal, overlay-free pkgs used only for eval-time JSON/YAML helpers in mergeArgs below -
    # the shared nixpkgs.config/overlays (see ./modules/nixpkgs.nix) don't need to be built for this.
    f = (import nixpkgs { inherit system; }).callPackage ./funcs {};

    # Compose the argument overrides for the given hostname
    # ----------------------------------------------------------------------------------------------
    # Layering (lowest to highest priority): root args.nix -> root args.dec.yaml ->
    # hosts/<hostname>/args.nix -> hosts/<hostname>/args.dec.yaml. `host.name` and
    # `host.git.comment` are then always set authoritatively so no per-host file needs to declare
    # them: `host.name` is simply the hosts/ directory name being built, and `host.git.comment`
    # comes straight from flake introspection (self.rev), not a value written into a tracked file.
    mergeArgs = hostname: let
      isolated = builtins.pathExists (./hosts + "/${hostname}/.isolated");
      hostArgsFile = ./hosts/${hostname}/args.nix;
      hostDecArgsFile = ./hosts/${hostname}/args.dec.yaml;
      hostArgs = if builtins.pathExists hostArgsFile then (import hostArgsFile) else {};
      hostDecArgs = if builtins.pathExists hostDecArgsFile then f.fromYAML hostDecArgsFile else {};
      baseArgsFile = ./args.dec.yaml;
      baseArgs = if isolated then {} else (if builtins.pathExists baseArgsFile then f.fromYAML baseArgsFile else {});
      rootArgs = if isolated then {} else _args;
    in lib.recursiveUpdate (lib.recursiveUpdate (lib.recursiveUpdate rootArgs baseArgs) (lib.recursiveUpdate hostArgs hostDecArgs)) {
      host.name = hostname;
      host.git.comment = self.rev or "dirty";
    };

    # Used by the install/iso outputs, which have no per-host directory to derive from
    _bootstrapArgs = lib.recursiveUpdate _args { host.git.comment = self.rev or "dirty"; };

    hostNames = builtins.attrNames (lib.filterAttrs (n: v: v == "directory") (builtins.readDir ./hosts));

    mkHost = hostname: lib.nixosSystem {
      inherit system;
      specialArgs = { inherit inputs f; args = mergeArgs hostname; };
      modules = [ ./modules/nixpkgs.nix inputs.nix-weave.nixosModules.default ./modules (./hosts + "/${hostname}/configuration.nix") ];
    };
  in
  {
    # Lazy attrset, evaluating `.#<hostname>` only forces that host's mkHost body - other
    # (still-encrypted) hosts' args are never touched.
    # ----------------------------------------------------------------------------------------------
    nixosConfigurations = lib.genAttrs hostNames mkHost // {

      # Generic install host configuration based on a generic layer bundle, used to bootstrap a
      # brand new host before it has its own hosts/<hostname> directory.
      # --------------------------------------------------------------------------------------------
      install = lib.nixosSystem {
        inherit system; specialArgs = { inherit inputs f; args = _bootstrapArgs; };
        modules = [ ./modules/nixpkgs.nix ./hardware-configuration.nix (./. + "/" + _args.host.target) ];
      };

      # Defines configuration for building an ISO
      # - specialArgs is being carefully constructed to exclude secrets
      # - re-using layers/iso.nix to set defaults otherwise set in secrets
      # --------------------------------------------------------------------------------------------
      iso = lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit f inputs;
          args = lib.recursiveUpdate _bootstrapArgs (import ./layers/iso_args.nix);
        };
        modules = [ ./modules/nixpkgs.nix inputs.nix-weave.nixosModules.default ./modules ./layers/iso.nix ];
      };
    };
  };
}
