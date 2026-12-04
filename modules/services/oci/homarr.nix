# Homarr configuration
# - https://github.com/homarr-labs/homarr
# - https://homarr.dev/docs/getting-started/installation/docker
#
# ### Description
# A modern and easy to use dashboard. 30+ integrations. 10K+ icons built in. Authentication out of 
# the box. No YAML, drag and drop configuration
#
# 🖌️ Highly customizable with an extensive drag and drop grid system
# ✨ Integrates seamlessly with your favorite self-hosted applications
# 📌 Easy and fast app management - no YAML involved
# 👤 Detailed and easy to use user management with permissions and groups
#
# ### Deployment Details
# - App data is persisted at /var/lib/$APP
# - Generate key with: openssl rand -hex 32
# - Get status with: sudo systemctl status podman-homarr
# - Browse to: https://home.<domain> (or http://<IP>:<port> with `caddy = false`)
#
# ### Backup process
# - `<backupDir>/homarr` gets a nightly snapshot at `backupTime` of `/var/lib/homarr/appdata`: the container
#   is stopped, the data dir rsynced over, then the container restarted. Each run overwrites the last
# - Homarr keeps its SQLite DB in `appdata/db/`, so stopping is the simplest way to get a consistent copy
#
# **Trigger backup**
# sudo systemctl start backup-homarr
#
# ### Manual Backup
# 1. Stop the service
#    sudo systemctl stop podman-homarr
#
# 2. Run the backup
#    sudo rsync -a --delete /var/lib/homarr/appdata/ /mnt/Apps/homelab/homarr/
#
# 3. Start the service backup
#    sudo systemctl start podman-homarr
#
# #### Restore
# The backup share doesn't preserve ownership or modes (everything comes back with the mount's
# forced owner and modes), so the restore copies content only (`-rlt`, leaving the live dirs'
# modes alone) and then resets ownership recursively.
#
# 1. Stop the service
#    sudo systemctl stop podman-homarr
#
# 2. Restore the data
#    sudo rsync -rlt --delete <backupDir>/homarr/ /var/lib/homarr/appdata/
#
# 3. Reset ownership to the app user the container runs as (`user.uid`/`user.gid`)
#    sudo chown -R homarr:homarr /var/lib/homarr/appdata
#
# 4. Start the service
#    sudo systemctl start podman-homarr
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.services.oci.homarr;
  image = "ghcr.io/homarr-labs/homarr";

  # Every hostname this host's Caddy serves, pinned to the bridge gateway (where Caddy listens) so
  # Homarr's server-side app status pings reach Caddy here. Otherwise the container resolves them
  # via public DNS (Pangolin on the VPS, not AdGuard's LAN rewrite) or the host's copied
  # /etc/hosts, where e.g. Nextcloud pins its own name to 127.0.0.1, i.e. the container itself.
  gateway = f.hostInSubnet cfg.subnet 1;
  caddyHosts = lib.optionals config.services.native.caddy.enable (lib.concatMap
    (zone: map (p: "${p.subdomain}.${zone.name}") (lib.filter (p: p.subdomain != null) zone.proxies))
    (lib.attrValues config.services.native.caddy.domains));
in
{
  options.services.oci.homarr = (import ../../types/service.nix {
    inherit lib; defaults = { name = "homarr"; caddy = true; subdomain = "home"; };
  }) // {
    encKey = lib.mkOption {
      description = ''
        Encryption key used to encrypt secrets in database. Only used as a fallback when
        `sopsFile` is unset -- prefer `sopsFile` (sops-encrypted, decrypted only at activation)
        over this (baked into the Nix store).
      '';
      type = types.str;
      example = "Create with `open ssl rand -hex 32`";
      default = "";
    };

    backupDir = lib.mkOption {
      description = ''
        Parent directory to snapshot `/var/lib/<name>/appdata` into nightly, as `<backupDir>/<name>`,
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
      default = "23:30";
      example = "Sun 02:30";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      # Have services.native.alerts check this image for new upstream releases
      services.native.alerts.imageUpdates.images.${cfg.name} = { tag = cfg.tag; repo = "homarr-labs/homarr"; inherit image; };

      assertions = f.ociAsserts cfg ++ [
        { assertion = cfg.caddy -> cfg.subdomain != null;
          message = "services.oci.homarr: 'caddy' requires 'subdomain' to be set";
        }
      ];

      virtualization.podman.enable = true;
      users.users.${cfg.user.name} = f.createUser cfg.user;
      users.groups.${cfg.user.group} = f.createGroup cfg.user;

      # Create persistent directories for application
      # - Args: type, path, mode, user, group, expiration
      # - No group specified, i.e `-` defaults to root
      # - No age specified, i.e `-` defaults to infinite
      systemd.tmpfiles.rules = [
        "d /var/lib/${cfg.name}/appdata 0750 ${toString cfg.user.uid} ${toString cfg.user.gid} -"
      ];

      # Decrypted at activation to sops-nix's default path (config.secret.templates."homarr-<name>".path,
      # normally /run/secrets/rendered/homarr-<name>), never touching the Nix store
      secret.templates = lib.mkIf (cfg.sopsFile != null) {
        "homarr-${cfg.name}" = {
          filemode = "0400";
          content = ''
            SECRET_ENCRYPTION_KEY=${config.secret.ref."homarr/encKey"}
          '';
          secrets."homarr/encKey".sopsFile = cfg.sopsFile;
          # The container reads SECRET_ENCRYPTION_KEY from this env file at start only
          restartUnits = [ "podman-${cfg.name}.service" ];
        };
      };

      # Generate the "podman-${cfg.name}" service unit for the container
      virtualisation.oci-containers.containers."${cfg.name}" = {
        # Direct non-root is not supported
        #user = "${toString cfg.user.uid}:${toString cfg.user.gid}";
        image = "${image}:${cfg.tag}";
        autoStart = true;
        hostname = "${cfg.name}";
        networks = [ (f.contNetwork cfg.name cfg.name) ];  # Isolated network, named veth
        # Loopback-only when fronted by Caddy, otherwise published on the LAN
        ports = [ "${lib.optionalString cfg.caddy "127.0.0.1:"}${toString cfg.port}:7575" ];
        volumes = [
          "/var/lib/${cfg.name}/appdata:/appdata:rw"
        ];
        extraOptions = [ "--ip=${cfg.ip}" ] ++ map (h: "--add-host=${h}:${gateway}") caddyHosts;

        # Configure app via overrides
        # - ENABLE_DNS_CACHING: v2.7.0 made Homarr's own DNS cache the default for status pings and
        #   integration checks, which can bypass /etc/hosts and so the `--add-host` pins above
        environment = {
          "PUID" = "${toString cfg.user.uid}";    # Change to non-root
          "PGID" = "${toString cfg.user.gid}";    # Change to non-root
          "ENABLE_DNS_CACHING" = "false";         # Use native DNS so `caddyHosts` pins apply
        } // lib.optionalAttrs (cfg.sopsFile == null) { "SECRET_ENCRYPTION_KEY" = cfg.encKey; };
        environmentFiles = lib.optionals (cfg.sopsFile != null) [ config.secret.templates."homarr-${cfg.name}".path ];
      };

      # Create podmane network and extend service to use it
      systemd.services."podman-network-${cfg.name}" = f.createContNetwork { name = cfg.name; subnet = cfg.subnet; };
      systemd.services."podman-${cfg.name}" = f.extendContService { name = cfg.name; };

      networking.firewall.allowedTCPPorts = lib.optional (!cfg.caddy) cfg.port;
    })

    # Nightly stop -> rsync -> start snapshot of the data dir
    # - Runs as root since it has to stop/start the service; rsync -a keeps the app user's ownership
    # - The EXIT trap restarts the container even if rsync fails, but only if it was running beforehand
    # - No wantedBy on the service itself so it never fires (and takes homarr down) at boot
    (lib.mkIf (cfg.enable && cfg.backupDir != null) (let
      dataDir = "/var/lib/${cfg.name}";
      unit = "podman-${cfg.name}.service";
      backupDir = "${cfg.backupDir}/${cfg.name}";
    in {
      assertions = [
        { assertion = !(lib.hasPrefix "${dataDir}/" "${backupDir}/");
          message = "services.oci.homarr.backupDir must be outside ${dataDir}"; }
      ];

      # Have services.native.alerts watch this backup
      services.native.alerts.enable = lib.mkDefault true;
      services.native.alerts.backup.services = [ cfg.name ];

      systemd.tmpfiles.rules = [
        "d ${backupDir} 0750 ${toString cfg.user.uid} ${toString cfg.user.gid} -"
      ];

      systemd.services."backup-${cfg.name}" = {
        description = "Backup Homarr data dir";
        path = [ pkgs.rsync config.systemd.package ];
        serviceConfig.Type = "oneshot";
        script = ''
          set -euo pipefail
          if systemctl is-active --quiet ${unit}; then
            trap 'systemctl start ${unit}' EXIT
            systemctl stop ${unit}
          fi
          rsync -a --delete ${dataDir}/appdata/ ${backupDir}/
        '';
      };

      systemd.timers."backup-${cfg.name}" = {
        description = "Backup Homarr nightly";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.backupTime;
          Persistent = true;
        };
      };
    }))

    # Contribute a proxy entry on each zone it's served on (see `whichDomains`) rather than
    # requiring it be listed separately in the machine's configuration.nix
    (lib.mkIf (cfg.enable && cfg.caddy) {
      services.native.caddy.enable = lib.mkDefault true;
      services.native.caddy.domains = f.caddyProxies cfg [ { inherit (cfg) subdomain port; } ];
      assertions = [ (f.caddyDomainsAssert "oci.${cfg.name}" cfg) ];
    })
  ];
}

