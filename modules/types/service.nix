# Declares the option set shared by every `services.oci.<name>` module
#
# ### Usage
# Spliced into a module's own options with `//`, exactly the way a native service declares its
# options inline (see modules/services/native/jellyfin/default.nix):
#
# ```nix
#   options.services.oci.homarr = (import ../../types/service.nix {
#     inherit lib; defaults = { name = "homarr"; };
#   }) // { encKey = lib.mkOption { ... }; };
# ```
#
# `defaults` is the module's own static defaults - never host args. Anything a host needs to
# override comes either from its `configuration.nix` or from `host.services.oci.<name>.*`,
# forwarded by modules/default.nix's `ociForward`, the same as every native service.
#---------------------------------------------------------------------------------------------------
{ lib, defaults, ... }: with lib.types;
# `domains`/`whichDomains`: which Caddy zones the service is served on, see caddy_domains.nix
(import ./caddy_domains.nix { inherit lib; }) // {
  enable = lib.mkEnableOption "Deploy ${defaults.name or "target"} service";

  name = lib.mkOption {
    description = "Service name. Useful for automation";
    type = types.nullOr types.str;
    default = defaults.name or null;
  };

  # No floating default: every host pins an explicit image version
  tag = lib.mkOption {
    description = "Service image 'tag' to use - an explicit version, never 'latest'";
    type = types.str;
    example = "1.2.3";
  } // lib.optionalAttrs (defaults ? tag) { default = defaults.tag; };

  user = lib.mkOption {
    description = "User options for service";
    type = types.nullOr (types.submodule (import ./user.nix {
      inherit lib;
      defaults = { name = defaults.name or null; } // (defaults.user or { });
    }));
    default = { };
  };

  sopsFile = lib.mkOption {
    description = ''
      Path to this host's sops-encrypted secrets file, holding whatever `secret.files`/
      `secret.templates` entries this service declares. Nullable so modules/default.nix can
      forward `host.sopsFile` here unconditionally - a module that actually requires it expresses
      that with its own `enable`-gated assertion.
    '';
    type = types.nullOr types.path;
    default = null;
    example = "./secrets.enc.yaml";
  };

  port = lib.mkOption {
    description = "Service port to use";
    type = types.int;
    default = defaults.port or 80;
  };

  caddy = lib.mkOption {
    description = ''
      Front this service with `services.native.caddy` (enabled by default along with it) at
      `<subdomain>.<zone>` for each zone picked by `whichDomains`. Only honored by modules that
      implement it (e.g. `oneup`).
    '';
    type = types.bool;
    default = defaults.caddy or false;
  };

  subdomain = lib.mkOption {
    description = ''
      Front this service with `services.native.caddy` at `<subdomain>.<zone>`. Leave `null` to not
      expose it via Caddy.
    '';
    type = types.nullOr types.str;
    default = defaults.subdomain or null;
  };

  # Fixed subnet/IP rather than netavark's auto-IPAM. Podman/netavark have a long-standing bug
  # (containers/podman#27516, containers/netavark#302) where the hostport DNAT rule for a
  # stopped container is never removed — a new rule is just appended on every restart, and the
  # stale one (pointing at a dead container IP) wins because nftables evaluates in insertion
  # order. Auto-IPAM compounds this: if the network itself ever gets recreated (not just the
  # container), it can land on a *different* subnet than before, leaving the host bridge
  # interface holding a stale address for a subnet nothing routes to anymore. Pinning `subnet` keeps
  # the network's addressing stable across recreation; pinning `ip` makes a leftover stale rule
  # harmless even when netavark fails to clean it up, since it ends up identical to the live one
  # instead of pointing at a dead address. See `funcs/service.nix`'s
  # `createContNetwork`/`hostInSubnet`.
  subnet = lib.mkOption {
    description = "Fixed CIDR (e.g. `10.89.101.0/24`) for this service's isolated podman network";
    type = types.nullOr types.str;
    default = defaults.subnet or null;
  };

  ip = lib.mkOption {
    description = "Fixed IP address (within `subnet`) for this service's container";
    type = types.nullOr types.str;
    default = defaults.ip or null;
  };

  # Shared container-hardening fields, matching the baseline Newt already runs with (see
  # `newt.nix`): cap-drop=ALL, no-new-privileges, read-only rootfs. Modules turn them into podman
  # flags with `f.contHardening` (funcs/service.nix), never by hand. The full set for an exposed
  # service (rootless, egress containment, image pinning) is in tech-docs
  # `homelab/security/container_hardening/README.md`, with `oci/oneup` as its reference.
  # All default to `false` — a no-op for any module that doesn't opt in — because none of them are
  # safe to flip on blind.
  # In particular, any app whose entrypoint runs as root and drops privileges itself via
  # PUID/PGID (Homarr, Stirling-PDF — search for that pattern before enabling these there) needs
  # capabilities like CAP_CHOWN/CAP_SETUID/CAP_SETGID during that startup dance, and often writes
  # to its own rootfs at boot (Stirling-PDF re-downloads its jar every start) — cap-drop=ALL or
  # read-only would break that the same way this session's systemd sandboxing broke podman's own
  # internals, just one layer down (container capabilities instead of the host unit). Only safe
  # to enable for a service that already runs as a fixed non-root `user = "uid:gid"` with no
  # startup-time chown/setuid step of its own — verify per-module before flipping any of these on.
  capDropAll = lib.mkOption {
    description = ''
      Run the container with `--cap-drop=ALL`. Only safe for a service that never needs a Linux
      capability at runtime — verify the image doesn't do its own root-then-drop-privileges
      startup dance (PUID/PGID-style entrypoints) before enabling.
    '';
    type = types.bool;
    default = defaults.capDropAll or false;
  };

  noNewPrivileges = lib.mkOption {
    description = "Run the container with `--security-opt=no-new-privileges`.";
    type = types.bool;
    default = defaults.noNewPrivileges or false;
  };

  readOnlyRootfs = lib.mkOption {
    description = ''
      Run the container with `--read-only` and a noexec/nosuid/nodev `/tmp` tmpfs as its only
      scratch space: `--read-only-tmpfs=false` drops podman's default writable (and executable)
      /run and /var/tmp and leaves /dev/shm read-only. Only safe for a service that never writes
      outside its declared `volumes` and `/tmp` at runtime — verify the image doesn't
      download/generate anything into its own rootfs, /run or /var/tmp at startup before enabling.
    '';
    type = types.bool;
    default = defaults.readOnlyRootfs or false;
  };
}
