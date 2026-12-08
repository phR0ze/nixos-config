# OneUp configuration
# - https://github.com/phR0ze/oneup
#
# ### Description
# Flutter application for tracking points
#
# ### Deployment Features
# The reference for hardening a `services.oci.*` service, written up as guidelines in tech-docs
# `homelab/security/container_hardening/README.md`.
# - Get status with: `systemctl status podman-oneup`
# - Rootless: the `oneup` user's own podman runs it (`podman.user`, lingering for its /run/user dir),
#   so a container escape lands as that unprivileged user rather than root. `keep-id` maps the
#   image's user (65532) onto it, so the data dir stays owned by `user.uid` on the host. Its images
#   live in `/var/lib/oneup/.local/share/containers`: `sudo -u oneup podman images`
# - Networking is pasta with no podman network: the only way in is the published port, on loopback
#   when fronted by Caddy, so nothing but local processes can reach 8080
# - Read-only rootfs without podman's default exec-able /run and /var/tmp tmpfs; the only writable
#   paths, a 16 MiB /tmp and the data dir, are noexec/nosuid/nodev, so dropped binaries can't run
# - Capped at 256 MiB (two concurrent Argon2 hashes of 64 MiB fit) and 128 pids
#
# ### Image pinning
# The image is pinned by release tag, digest and hash in package.nix (which has the update steps),
# fetched by Nix and `podman load`ed from the store at start. Nothing is pulled at runtime
# (`pull = "never"`), so the container can't silently change under the same tag. Every host runs
# the same pin. `services.native.alerts.imageUpdates` reports a newer GitHub release of
# `phR0ze/oneup` once its tag is on ghcr.io.
#
# ### Client addresses
# Behind Caddy, `TRUST_PROXY` rate limits by the last `X-Forwarded-For` address. Caddy resolves the
# client through its `trustedProxies` (each Newt instance) and sends only that address
# (`forwardClientIp`), so Pangolin clients get their own budgets instead of all sharing Newt's.
# That's only safe because 8080 is reachable from Caddy alone (see above).
#
# ### Egress containment
# OneUp makes no outbound connections and its image comes from the Nix store, so a break-in gets
# no command-and-control or exfiltration path, nor a foothold on the LAN. Rootless podman's pasta
# turns the container's connections into host sockets owned by the `oneup` user, so the
# `oneup-egress` nftables table matches by socket owner: `user.uid` and its subordinate ids. That holds even after a container escape, since an escaped process runs as
# those ids too (short of a kernel exploit to root). The subordinate ids are pinned above NixOS's
# automatic ranges (`f.rootlessUser`) so the rule can name them. Every new outbound connection
# is rejected, DNS included; only replies to inbound ones (Caddy's requests) get through.
# - Debug: `sudo nft list table inet oneup-egress`; a blocked dial fails at once (TCP reset or
#   ICMP admin-prohibited) rather than timing out
#
# ### Device pairing
# `authRequired` is on by default, so unpaired clients get nothing but the health check, setup,
# login and pairing. On a fresh data dir, first-run setup pairs the first device with the setup key
# printed in `journalctl -u podman-oneup`; pair the rest from it with a one-time code from
# `Settings > Devices` (admin password required). If every device gets removed, turn
# `authRequired` off to pair one again, then back on.
# - Browsers keep their device token in a `Secure` HttpOnly cookie, so the web app can only pair
#   over HTTPS (`caddy`); with `caddy` off only the phone apps can pair
#
# ### Logging
# `logLevel` sets `RUST_LOG` here rather than trusting the image's default. At `debug` the server
# logs every request and response body (user emails included) except those of the endpoints
# carrying passwords and tokens, so keep it at `info` outside of troubleshooting.
#
# ### Backup process
# - `<backupDir>/oneup` gets a nightly snapshot at `backupTime` of `/var/lib/oneup/data`: the container is
#   stopped, the data dir rsynced over, then the container restarted. Each run overwrites the last
# - Stopping is the simplest way to get a consistent copy of the app's database
#
# **Trigger backup**
# sudo systemctl start backup-oneup
# 
# ### Manual Backup
# 1. Stop the service
#    sudo systemctl stop podman-oneup
#
# 2. Run the backup
#    sudo rsync -a --delete /var/lib/oneup/data/ /mnt/Apps/homelab/oneup/
#
# 3. Start the service backup
#    sudo systemctl start podman-oneup
#
# #### Restore
# The backup share doesn't preserve ownership or modes (everything comes back with the mount's
# forced owner and modes), so the restore copies content only (`-rlt`, leaving the live dirs'
# modes alone) and then resets ownership recursively.
#
# 1. Stop the service
#    sudo systemctl stop podman-oneup
#
# 2. Restore the data
#    sudo rsync -rlt --delete <backupDir>/oneup/ /var/lib/oneup/data/
#
# 3. Reset ownership to the app user the container runs as (`user.uid`/`user.gid`)
#    sudo chown -R oneup:oneup /var/lib/oneup/data
#
# 4. Start the service
#    sudo systemctl start podman-oneup
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.services.oci.oneup;

  image = pkgs.callPackage ./package.nix { };   # See "Image pinning"
in
{
  # `subdomains` (below) replaces the shared single `subdomain`; rootless on pasta, so no
  # podman network `subnet`/`ip`; the image and tag come from package.nix
  options.services.oci.oneup = (removeAttrs (import ../../../types/service.nix {
    inherit lib;
    defaults = {
      name = "oneup";
      caddy = true;
      capDropAll = true;
      noNewPrivileges = true;
      readOnlyRootfs = true;
    };
  }) [ "tag" "subdomain" "subnet" "ip" ]) // {
    subdomains = lib.mkOption {
      description = ''
        Subdomains OneUp is served at when `caddy` is enabled - every entry gets its own hostname
        matcher on each served zone's wildcard block, all routed to the same backend. List more
        than one to give it a distinct name for a Pangolin private resource (see "Private
        resources" in modules/services/oci/newt.nix).
      '';
      type = types.listOf types.str;
      default = [ "oneup" ];
      example = [ "oneup" "oneup-vpn" ];
    };

    authRequired = lib.mkOption {
      description = ''
        Require a paired device for every API call except the health check, login and pairing
        (`AUTH_REQUIRED`). Turning it off lets anyone who can reach the server read every user and
        change points and rewards, see "Device pairing" above.
      '';
      type = types.bool;
      default = true;
    };

    logLevel = lib.mkOption {
      description = ''
        Server log level (`RUST_LOG`). `debug` and `trace` log request and response bodies, see
        "Logging" above.
      '';
      type = types.enum [ "off" "error" "warn" "info" "debug" "trace" ];
      default = "info";
    };

    backupDir = lib.mkOption {
      description = ''
        Parent directory to snapshot `/var/lib/<name>/data` into nightly, as `<backupDir>/<name>`,
        overwriting the previous run - see the backup process notes above. Forwarded from
        `host.backupDir` by `modules/default.nix`. Must be outside `/var/lib/<name>`. `null`
        disables backups.
      '';
      type = types.nullOr types.str;
      default = null;
      example = "/mnt/Apps/homelab";
    };

    backupTime = lib.mkOption {
      description = ''
        When the nightly `backupDir` snapshot runs, as a systemd `OnCalendar` expression. The
        container is stopped for the duration of the run.
      '';
      type = types.str;
      default = "00:00";
      example = "Sun 02:30";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = f.ociAsserts cfg ++ [
        { assertion = cfg.caddy -> cfg.subdomains != [ ];
          message = "services.oci.oneup: 'caddy' requires at least one 'subdomains' entry";
        }
        { assertion = config.networking.nftables.enable;
          message = "services.oci.oneup requires networking.nftables.enable — its egress containment is nftables-only";
        }
        (f.rootlessAssert "oci.oneup" cfg)
      ];

      virtualization.podman.enable = true;

      # Have services.native.alerts report new builds of the pinned tag, see "Image pinning"
      services.native.alerts.imageUpdates.images.${cfg.name} = {
        inherit (image) tag digest;
        repo = "phR0ze/oneup";
        image = image.name;
      };
      # keep-id maps the container's other ids into its subordinate range, pinned rather than
      # automatic so the egress rule can name it
      users.users.${cfg.user.name} = f.createUser cfg.user // f.rootlessUser cfg.user;
      users.groups.${cfg.user.group} = f.createGroup cfg.user;

      # Create persistent directories for application
      # - Args: type, path, mode, user, group, expiration
      # - No group specified, i.e `-` defaults to root
      # - No age specified, i.e `-` defaults to infinite
      systemd.tmpfiles.rules = [
        "d /var/lib/${cfg.name}/data 0750 ${toString cfg.user.uid} ${toString cfg.user.gid} -"
      ];

      # Generate the "podman-${cfg.name}" service unit for the container, see "Deployment Features"
      virtualisation.oci-containers.containers."${cfg.name}" = {
        hostname = "${cfg.name}";
        inherit (image) image;
        imageFile = image.file;
        pull = "never";
        autoStart = true;
        podman.user = cfg.user.name;
        # Loopback-only when fronted by Caddy, otherwise published on the LAN
        ports = [ "${lib.optionalString cfg.caddy "127.0.0.1:"}${toString cfg.port}:8080" ];
        volumes = [ "/var/lib/${cfg.name}/data:/app/data:rw,noexec,nosuid,nodev" ];
        environment = {
          "PORT" = "8080";
          "AUTH_REQUIRED" = lib.boolToString cfg.authRequired;
          "RUST_LOG" = cfg.logLevel;    # See "Logging"
          # Only Caddy can reach it then, see "Client addresses"
          "TRUST_PROXY" = lib.boolToString cfg.caddy;
        };
        # 65532 is the image's own user (the distroless "nonroot" ID)
        extraOptions = [
          "--userns=keep-id:uid=65532,gid=65532"
          "--memory=256m"
          "--pids-limit=128"
        ] ++ f.contHardening { inherit cfg; tmpSize = "16m"; };
      };

      systemd.services."podman-${cfg.name}" = f.extendContService { name = cfg.name; rootless = true; };

      networking.firewall.allowedTCPPorts = lib.optional (!cfg.caddy) cfg.port;

      # See "Egress containment" above
      networking.nftables.tables."${cfg.name}-egress" = f.userEgress { uids = f.rootlessUids cfg.user; };
    }

    # Nightly stop -> rsync -> start snapshot of the data dir
    # - Runs as root since it has to stop/start the service; rsync -a keeps the app user's ownership
    # - The EXIT trap restarts the container even if rsync fails, but only if it was running beforehand
    # - No wantedBy on the service itself so it never fires (and takes oneup down) at boot
    (lib.mkIf (cfg.backupDir != null) (let
      dataDir = "/var/lib/${cfg.name}";
      unit = "podman-${cfg.name}.service";
      backupDir = "${cfg.backupDir}/${cfg.name}";
    in {
      assertions = [
        { assertion = !(lib.hasPrefix "${dataDir}/" "${backupDir}/");
          message = "services.oci.oneup.backupDir must be outside ${dataDir}"; }
      ];

      # Have services.native.alerts watch this backup
      services.native.alerts.enable = lib.mkDefault true;
      services.native.alerts.backup.services = [ cfg.name ];

      systemd.tmpfiles.rules = [
        "d ${backupDir} 0750 ${toString cfg.user.uid} ${toString cfg.user.gid} -"
      ];

      systemd.services."backup-${cfg.name}" = {
        description = "Backup OneUp data dir";
        path = [ pkgs.rsync config.systemd.package ];
        serviceConfig.Type = "oneshot";
        script = ''
          set -euo pipefail
          if systemctl is-active --quiet ${unit}; then
            trap 'systemctl start ${unit}' EXIT
            systemctl stop ${unit}
          fi
          rsync -a --delete ${dataDir}/data/ ${backupDir}/
        '';
      };

      systemd.timers."backup-${cfg.name}" = {
        description = "Backup OneUp nightly";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.backupTime;
          Persistent = true;
        };
      };
    }))

    # Contribute a proxy entry on each zone it's served on (see `whichDomains`) rather than
    # requiring it be listed separately in the machine's configuration.nix
    # - forwardClientIp: see "Client addresses" above
    # - noStore: the Flutter assets carry a 1980 `Last-Modified` and no ETag, which browsers cache
    #   for years and can't revalidate, so updates never showed up on other machines
    (lib.mkIf cfg.caddy {
      services.native.caddy.enable = lib.mkDefault true;
      services.native.caddy.domains = f.caddyProxies cfg
        (map (sub: { subdomain = sub; inherit (cfg) port; noStore = true; forwardClientIp = true; }) cfg.subdomains);
      assertions = [ (f.caddyDomainsAssert "oci.${cfg.name}" cfg) ];
    })
  ]);
}
