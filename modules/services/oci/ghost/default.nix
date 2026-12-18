# Ghost configuration
# - https://ghost.org/docs/
# - https://hub.docker.com/_/ghost
# - https://github.com/TryGhost/ghost-docker (upstream's own compose, the reference for this stack)
#
# ### Description
# Ghost is a Node.js publishing platform for blogs and newsletters: a fast themed public site, an
# editor/admin app, and built-in memberships with email sign-up, paid subscriptions and newsletters.
#
# ### Deployment Details
# Two containers run rootless under the `<name>` user's own podman (`podman.user`), so a container
# escape lands as that unprivileged user rather than root. Neither touches the host's shared
# postgres:
# - `<name>-db`: MySQL 8 - the only production database Ghost supports (no MariaDB/Postgres;
#   SQLite is dev-only). Pinned in package.nix to the major Ghost's own compose tests against,
#   and tuned for a small footprint. It owns the pair's network namespace (pasta, no podman network),
#   so it also publishes Ghost's port, on `127.0.0.1:<port>` behind Caddy.
# - `<name>`: Ghost, joining the DB's network namespace (`--network=container:<name>-db`, a pod
#   without the infra container), so it reaches MySQL on 127.0.0.1:3306 and nothing outside the
#   pair can. Both already share rootless podman's own user namespace under the default mapping,
#   so there's no `--userns=container:` - crun can't setns into the namespace it runs in (EINVAL).
# Both run as `user.uid` inside with every capability dropped - neither image needs root when
# started with `--user` against data dirs it already owns. They use rootless podman's default
# mapping rather than `--userns=keep-id`, so on the host the data dirs are owned by the
# subordinate id that `user.uid`/`user.gid` map to (`f.rootlessHostId`), not by the `ghost` user.
# keep-id's non-default mapping made podman copy-chown every file of each new Ghost image before
# starting it, ~9 minutes of downtime per bump; the default mapping matches how images are stored.
# Each container's pre-start re-owns anything in its data dir still owned by `user.uid` (the
# keep-id layout, or a restore), so `chown -R ghost:ghost` stays a valid restore step.
#
# - App data is persisted at /var/lib/$APP/{content,mysql}; the images live in the user's own
#   store under /var/lib/$APP/.local/share/containers: `sudo -u ghost podman images`
# - Get status with: sudo systemctl status podman-ghost podman-ghost-db
# - Logs go to stdout, so: journalctl -u podman-ghost
# - The DB owning the namespace ties their lifecycles: restarting `podman-ghost-db` restarts Ghost
#   too, and its pre-start removes a leftover Ghost container (`rm --depend`) so a crashed DB can
#   come back, Ghost's own `Restart=always` following it. Ghost restarts on its own freely.
#
# ### Deployment notes
# 1. Ghost redirects every request to its one canonical `url`, so the usual `<app>` + `<app>-vpn`
#    subdomain pair doesn't fit. Instead the public site is `<subdomain>.<zone>` and the admin app
#    is `<adminSubdomain>.<zone>` (Ghost's `admin__url`). With the two on different hosts Ghost
#    only mounts `/ghost` (the admin app and Admin API) on the admin host, and redirects
#    `<subdomain>.<zone>/ghost` there.
# 2. Pangolin (Newt's `pangolin.resources`, see "Blueprints" in modules/services/oci/newt.nix):
#    `blog: { sso: false }` for the public site, as visitors have no account (like `photos`), and
#    `blog-admin: { public: false, private: true }` so the admin is reachable only from Pangolin
#    clients or the LAN. As with Vaultwarden note 5, a Pangolin server under another zone needs
#    `whichDomains = "all"` and that zone in `host.network.domains`.
# 3. Secrets, in this host's `secrets.enc.yaml` (`sopsFile`, forwarded from `host.sopsFile`):
#    - `ghost/dbPassword`: the `ghost` MySQL user's password. Only read by MySQL on first init of
#      an empty data dir, so changing it later means `ALTER USER` inside the DB as well
#    - `ghost/mail/{host,port,user,pass,from}`: SMTP for staff invites, password resets, member
#      magic links and new-device login codes, when `mail.enable`. Any transactional provider
#      works; bulk newsletters additionally need Mailgun, configured in Ghost's admin settings
# 4. First run: browse to `https://<adminSubdomain>.<zone>/ghost` and create the owner account
#    straight away - until then anyone who can reach the admin host can claim the site.
# 5. Not wired up: Ghost 6's Network (ActivityPub) needs the proxy to route `/.ghost/activitypub/*`
#    and `/.well-known/{webfinger,nodeinfo}` to an ActivityPub service, and Traffic Analytics needs
#    Tinybird. Neither is configured, so leave Network off under Settings in the admin app.
# 6. Moving from the earlier rootful deployment needs no data migration (same uid, same dirs). The
#    old images stay in root's store until removed: `sudo podman rmi ghost mysql`
#
# ### Hardening
# - Containers: rootless, non-root `--user`, `--cap-drop=ALL`, `no-new-privileges`, read-only
#   rootfs and memory/pids caps, so a runaway upload or compromise can't starve the host's other
#   services. The only writable paths, the data volumes and tmpfs scratch dirs, are
#   noexec/nosuid/nodev, so a dropped binary can't run. `readOnlyRootfs = false` backs out the
#   read-only rootfs.
# - Egress (`<name>-egress`, `f.userEgress`): pasta turns the pair's connections into host sockets
#   owned by the `<name>` user, so the table matches by socket owner (`user.uid` and its
#   subordinate ids), which still holds after an escape. Allowed: DNS to the host's resolver (via
#   pasta's forwarder), Caddy on host loopback port 443 (Ghost's own URLs, pinned there with
#   `--add-host` through pasta's `--map-host-loopback`) and the public internet (SMTP,
#   oEmbed/bookmark previews, updates). Never any other host address, nor a private/LAN range - an
#   editor pasting a LAN URL into a bookmark card can't turn Ghost's link-preview fetcher into an
#   SSRF probe of the homelab. MySQL shares Ghost's sockets, so it's held to the same rules rather
#   than none, but nothing outside the pair can reach it.
# - Images: pinned by tag, digest and hash in package.nix (which has the update steps), fetched by
#   Nix and `podman load`ed from the store at start. Nothing is pulled at runtime
#   (`pull = "never"`), so a tag can't silently change underneath. Every host runs the same pins.
# - Privacy: no Explore "phone home" (it reports the site URL, theme and post counts), no Gravatar
#   lookups (hashed staff/member emails) and no Ping-O-Matic pings on publish. The update check
#   stays on - it sends only the Ghost version and surfaces security notices in the admin.
# - Real client IPs: Caddy discards client-supplied `X-Forwarded-For` and only trusts Newt's, so
#   Ghost's built-in login/magic-link brute-force limits key on the real visitor.
# - Admin side (stored in the DB, so set in the admin app, not here): staff 2FA rides on
#   `mail.enable` (new-device codes); give staff the lowest role that works since Administrators
#   can add site-wide Code Injection (stored XSS by design); revoke unused custom integrations
#   (an Admin API key is full admin); only upload trusted themes; and set Membership → Subscription
#   access to "Nobody"/"Only people I invite" and Comments off unless they're actually wanted.
#
# ### Backup process
# `<backupDir>/ghost` gets a nightly snapshot at `backupTime` without stopping anything: a
# `mysqldump --single-transaction` of the DB to `ghost.sql`, plus an rsync of `content/` (images,
# media, files, themes, settings). Each run overwrites the last.
#
# **Trigger backup**
# sudo systemctl start backup-ghost
#
# #### Restore
# The backup share doesn't preserve ownership or modes, so content is copied with `-rlt` and the
# ownership reset afterwards, the same as homarr.
#
# 1. Stop Ghost, leaving the DB running
#    sudo systemctl stop podman-ghost
#
# 2. Load the dump into the DB, through the `ghost` user's podman
#    cd / && sudo -u ghost podman exec -i ghost-db sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" exec mysql -u"$MYSQL_USER" "$MYSQL_DATABASE"' < <backupDir>/ghost/ghost.sql
#
# 3. Restore the content and reset ownership to the app user (`user.uid`); Ghost's pre-start then
#    re-owns it to the subordinate id the container writes as, see "Deployment Details"
#    sudo rsync -rlt --delete <backupDir>/ghost/content/ /var/lib/ghost/content/
#    sudo chown -R ghost:ghost /var/lib/ghost/content
#
# 4. Start Ghost
#    sudo systemctl start podman-ghost
#
# ### Verify
#  curl -sI https://<subdomain>.<zone>                      # 200
#  curl -sI https://<subdomain>.<zone>/ghost/               # 301 -> <adminSubdomain>
#  curl -s https://<adminSubdomain>.<zone>/ghost/api/admin/site/
#  sudo nft list table inet ghost-egress                    # blocked dials fail at once
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.services.oci.ghost;
  images = pkgs.callPackage ./package.nix { };   # See "Images" under "Hardening"
  dbName = "${cfg.name}-db";
  podman = "${config.virtualisation.podman.package}/bin/podman";
  defaultUrl = sub: if !cfg.caddy || cfg.domains == [ ] || sub == null then null
    else "https://${sub}.${lib.head cfg.domains}";

  # Address pasta maps to the host's loopback, where Caddy listens. Podman's own pasta defaults
  # hold .1 (DNS forwarder) and .2 (host.containers.internal, the host's LAN address)
  hostLoopback = "169.254.1.3";

  # Ghost's own hostnames, pinned to `hostLoopback` so its requests to itself (e.g. a bookmark card
  # of one of its own posts) reach Caddy there instead of the LAN IP egress rejects
  selfHosts = lib.optionals cfg.caddy (map (u: lib.head (lib.splitString "/" (lib.removePrefix "https://" u)))
    (lib.filter (u: u != null && lib.hasPrefix "https://" u) [ cfg.url cfg.adminUrl ]));

  # Shared by both containers: no capabilities, read-only rootfs with a noexec /tmp for upload
  # staging and MySQL's temp tables, see service.nix's hardening fields
  hardening = f.contHardening { inherit cfg; } ++ [ "--pids-limit=512" ];
  volumeOpts = "rw,noexec,nosuid,nodev";

  # Host owner of the data dirs: where `user.uid`/`user.gid` inside the containers land under the
  # default rootless mapping, see "Deployment Details"
  hostUid = toString (f.rootlessHostId cfg.user cfg.user.uid);
  hostGid = toString (f.rootlessHostId cfg.user cfg.user.gid);

  # Root pre-start (`+`) re-owning a data dir's files still owned by `user.uid` on the host. Only
  # matching files change, so it's a no-op walk once migrated; -h/-P never follow a symlink the
  # container planted, and the container itself can't create `user.uid`-owned files
  reown = dir: "+${pkgs.coreutils}/bin/chown -R -h -P --from=${toString cfg.user.uid} ${hostUid}:${hostGid} ${dir}";
in
{
  # Rootless on pasta, so no podman network `subnet`/`ip`; images and tags come from package.nix
  options.services.oci.ghost = (removeAttrs (import ../../../types/service.nix {
    inherit lib; defaults = {
      name = "ghost"; caddy = true; subdomain = "blog";
      # Both images skip their root -> gosu drop when started with `--user`, so need no capability,
      # and only write to their data volumes plus the tmpfs scratch dirs added for them
      capDropAll = true; noNewPrivileges = true; readOnlyRootfs = true;
    };
  }) [ "tag" "subnet" "ip" ]) // {
    adminSubdomain = lib.mkOption {
      description = ''
        Subdomain the admin app (`/ghost`) is served at - Ghost's `admin__url`. Kept separate from
        `subdomain` so only the public site needs to be exposed publicly, see deployment note 1.
      '';
      type = types.str;
      default = "blog-admin";
    };

    url = lib.mkOption {
      description = ''
        Public URL of the site, which Ghost redirects every request to. Defaults to
        `https://<subdomain>.<primary domain>` when `caddy` is set.
      '';
      type = types.nullOr types.str;
      default = defaultUrl cfg.subdomain;
      defaultText = lib.literalExpression ''"https://''${subdomain}.''${lib.head domains}" when caddy, else null'';
      example = "https://blog.example.com";
    };

    adminUrl = lib.mkOption {
      description = ''
        URL of the admin app. Defaults to `https://<adminSubdomain>.<primary domain>` when `caddy`
        is set. `null` serves the admin from `url` instead.
      '';
      type = types.nullOr types.str;
      default = defaultUrl cfg.adminSubdomain;
      defaultText = lib.literalExpression ''"https://''${adminSubdomain}.''${lib.head domains}" when caddy, else null'';
      example = "https://blog-admin.example.com";
    };

    mail = {
      enable = lib.mkOption {
        description = ''
          Send mail over SMTP using the `ghost/mail/*` secrets, see deployment note 3. When
          `false`, staff new-device verification is turned off as well, since its login codes
          could never arrive - members and newsletters won't work until this is on.
        '';
        type = types.bool;
        default = true;
      };

      secure = lib.mkOption {
        description = "Use implicit TLS (port 465). Leave `false` for STARTTLS on 587";
        type = types.bool;
        default = false;
      };
    };

    backupDir = lib.mkOption {
      description = ''
        Parent directory to snapshot the DB and content into nightly, as `<backupDir>/<name>`,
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
        When the nightly `backupDir` snapshot runs, as a systemd `OnCalendar` expression. Nothing
        is stopped for the run.
      '';
      type = types.str;
      default = "23:45";
      example = "Sun 02:30";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      # Have services.native.alerts check Ghost for new upstream releases. MySQL publishes no
      # GitHub releases to compare against, and its pin follows upstream's compose anyway
      services.native.alerts.imageUpdates.images.${cfg.name} = {
        inherit (images.ghost) tag; repo = "TryGhost/Ghost"; image = images.ghost.name;
      };

      assertions = f.ociAsserts cfg ++ [
        (f.rootlessAssert "oci.ghost" cfg)
        { assertion = cfg.sopsFile != null;
          message = "services.oci.ghost requires 'sopsFile', normally forwarded from 'host.sopsFile'"; }
        { assertion = cfg.url != null;
          message = "services.oci.ghost requires 'url', defaulted from 'subdomain' and 'domains' when 'caddy' is set"; }
        { assertion = cfg.caddy -> cfg.subdomain != null;
          message = "services.oci.ghost: 'caddy' requires 'subdomain' to be set"; }
        { assertion = cfg.subdomain != cfg.adminSubdomain;
          message = "services.oci.ghost: 'subdomain' and 'adminSubdomain' must differ"; }
        { assertion = cfg.user.gid >= 1 && cfg.user.gid <= 65536;
          message = "services.oci.ghost: 'user.gid' must be in 1-65536 to map into its rootless subordinate ids"; }
        { assertion = config.networking.nftables.enable;
          message = "services.oci.ghost requires networking.nftables.enable - its egress containment is nftables-only"; }
      ];

      virtualization.podman.enable = true;
      users.users.${cfg.user.name} = f.createUser cfg.user // f.rootlessUser cfg.user;
      users.groups.${cfg.user.group} = f.createGroup cfg.user;

      # Create persistent directories for application
      # - Args: type, path, mode, user, group, expiration
      # - No group specified, i.e `-` defaults to root
      # - No age specified, i.e `-` defaults to infinite
      systemd.tmpfiles.rules = [
        "d /var/lib/${cfg.name}/content 0750 ${hostUid} ${hostGid} -"
        "d /var/lib/${cfg.name}/mysql 0750 ${hostUid} ${hostGid} -"
      ];

      # Decrypted at activation to sops-nix's default path (normally /run/secrets/rendered/<name>),
      # never touching the Nix store. Split per container so the DB never sees the SMTP creds.
      # Both are only read at container start, hence the restarts. Owned by the app user, whose
      # podman reads them as the rootless units' `User=`
      secret.templates = lib.mkIf (cfg.sopsFile != null) {
        "${dbName}" = {
          filemode = "0400";
          user = cfg.user.name;
          content = ''
            MYSQL_PASSWORD=${config.secret.ref."ghost/dbPassword"}
          '';
          secrets."ghost/dbPassword".sopsFile = cfg.sopsFile;
          restartUnits = [ "podman-${dbName}.service" ];
        };
        "${cfg.name}" = {
          filemode = "0400";
          user = cfg.user.name;
          content = ''
            database__connection__password=${config.secret.ref."ghost/dbPassword"}
          '' + lib.optionalString cfg.mail.enable ''
            mail__from=${config.secret.ref."ghost/mail/from"}
            mail__options__host=${config.secret.ref."ghost/mail/host"}
            mail__options__port=${config.secret.ref."ghost/mail/port"}
            mail__options__auth__user=${config.secret.ref."ghost/mail/user"}
            mail__options__auth__pass=${config.secret.ref."ghost/mail/pass"}
          '';
          secrets = lib.genAttrs ([ "ghost/dbPassword" ] ++ lib.optionals cfg.mail.enable
            (map (k: "ghost/mail/${k}") [ "from" "host" "port" "user" "pass" ]))
            (_: { sopsFile = cfg.sopsFile; });
          restartUnits = [ "podman-${cfg.name}.service" ];
        };
      };

      # MySQL, which owns the pair's network namespace, see "Deployment Details"
      # - MYSQL_RANDOM_ROOT_PASSWORD: nothing here needs root; the `ghost` user owns its database
      # - Tuned down from the ~450 MB a default 8.0 idles at: a blog's working set is tiny
      # - Ghost's port and its --add-host entries live here: a container joining another's network
      #   namespace can have neither
      virtualisation.oci-containers.containers."${dbName}" = {
        user = "${toString cfg.user.uid}:${toString cfg.user.gid}";
        inherit (images.mysql) image;
        imageFile = images.mysql.file;
        pull = "never";
        autoStart = true;
        podman.user = cfg.user.name;
        hostname = dbName;
        # Loopback-only when fronted by Caddy, otherwise published on the LAN
        ports = [ "${lib.optionalString cfg.caddy "127.0.0.1:"}${toString cfg.port}:2368" ];
        volumes = [ "/var/lib/${cfg.name}/mysql:/var/lib/mysql:${volumeOpts}" ];
        environment = {
          "MYSQL_RANDOM_ROOT_PASSWORD" = "yes";
          "MYSQL_DATABASE" = "ghost";
          "MYSQL_USER" = "ghost";
        };
        environmentFiles = lib.optionals (cfg.sopsFile != null) [ config.secret.templates.${dbName}.path ];
        cmd = [
          "--innodb-buffer-pool-size=128M"
          "--performance-schema=OFF"
          "--max-connections=30"
        ];
        # Socket and pid file live in /var/run/mysqld, the one rootfs path mysqld writes to
        # No `--userns`: the default rootless mapping, which Ghost shares, see "Deployment Details"
        extraOptions = [
          "--network=pasta${lib.optionalString (selfHosts != [ ]) ":--map-host-loopback,${hostLoopback}"}"
          "--memory=768m"
        ] ++ hardening
          ++ lib.optionals cfg.readOnlyRootfs [ "--tmpfs=/var/run/mysqld:${volumeOpts}" ]
          ++ map (h: "--add-host=${h}:${hostLoopback}") selfHosts;
      };

      # Generate the "podman-${cfg.name}" service unit for the container
      # Config via Ghost's nconf env overrides, `__` separating nested keys
      virtualisation.oci-containers.containers."${cfg.name}" = {
        user = "${toString cfg.user.uid}:${toString cfg.user.gid}";
        inherit (images.ghost) image;
        imageFile = images.ghost.file;
        pull = "never";
        autoStart = true;
        podman.user = cfg.user.name;
        hostname = cfg.name;
        volumes = [ "/var/lib/${cfg.name}/content:/var/lib/ghost/content:${volumeOpts}" ];
        environment = {
          "NODE_ENV" = "production";
          "url" = cfg.url;
          "database__client" = "mysql";
          "database__connection__host" = "127.0.0.1";       # the DB's own network namespace
          "database__connection__user" = "ghost";
          "database__connection__database" = "ghost";
          "logging__transports" = ''["stdout"]'';           # journal, not content/logs
          # Privacy, see "Hardening" above. nconf parses these to boolean `false`
          "explore__update_url" = "false";
          "explore__testimonials_url" = "false";
          "privacy__useGravatar" = "false";
          "privacy__useRpcPing" = "false";
        } // lib.optionalAttrs (cfg.adminUrl != null) {
          "admin__url" = cfg.adminUrl;
        } // (if cfg.mail.enable then {
          "mail__transport" = "SMTP";
          "mail__options__secure" = lib.boolToString cfg.mail.secure;
        } else {
          "security__staffDeviceVerification" = "false";    # its login codes could never arrive
        });
        environmentFiles = lib.optionals (cfg.sopsFile != null) [ config.secret.templates.${cfg.name}.path ];
        # Headroom for sharp resizing large image uploads
        extraOptions = [
          "--network=container:${dbName}"
          "--memory=1536m"
        ] ++ hardening;
      };

      # Ghost requires the DB: on a fresh data dir MySQL takes a while to initialise and Ghost
      # exits until it answers, which Restart=always rides out. The DB's pre-start clears a Ghost
      # container still holding its namespace, which `podman run --replace` can't, see
      # "Deployment Details"
      systemd.services."podman-${dbName}" = lib.recursiveUpdate
        (f.extendContService { name = cfg.name; rootless = true; }) {
          serviceConfig.ExecStartPre = lib.mkBefore [
            (reown "/var/lib/${cfg.name}/mysql")
            "${podman} rm -f --depend --ignore ${dbName}"
          ];
        };
      systemd.services."podman-${cfg.name}" = lib.recursiveUpdate
        (f.extendContService { name = cfg.name; deps = [ "db" ]; rootless = true; }) {
          serviceConfig.ExecStartPre = lib.mkBefore [ (reown "/var/lib/${cfg.name}/content") ];
        };

      networking.firewall.allowedTCPPorts = lib.optional (!cfg.caddy) cfg.port;

      # See "Hardening" above
      networking.nftables.tables."${cfg.name}-egress" = f.userEgress {
        uids = f.rootlessUids cfg.user;
        internet = true;
        allow = [
          # pasta's DNS forwarder -> the host's resolver
          "fib daddr type local meta l4proto { tcp, udp } th dport 53 accept"
        ] ++ lib.optionals (selfHosts != [ ]) [
          # Caddy, for Ghost's own URLs via `hostLoopback`
          "ip daddr 127.0.0.1 tcp dport 443 accept"
        ] ++ [
          # Nothing else on the host, including a public address `internet` would let through
          "fib daddr type local jump deny"
        ];
      };
    })

    # Nightly online snapshot: a consistent InnoDB dump plus the content dir, nothing stopped
    # - Runs as root for the backup share, exec'ing into the DB through the app user's podman;
    #   rsync -a keeps the app user's ownership
    # - The dump is written beside the last one and only replaces it once complete
    # - No wantedBy on the service itself so it never fires at boot
    (lib.mkIf (cfg.enable && cfg.backupDir != null) (let
      dataDir = "/var/lib/${cfg.name}";
      backupDir = "${cfg.backupDir}/${cfg.name}";
    in {
      assertions = [
        { assertion = !(lib.hasPrefix "${dataDir}/" "${backupDir}/");
          message = "services.oci.ghost.backupDir must be outside ${dataDir}"; }
      ];

      # Have services.native.alerts watch this backup
      services.native.alerts.enable = lib.mkDefault true;
      services.native.alerts.backup.services = [ cfg.name ];

      systemd.tmpfiles.rules = [
        "d ${backupDir} 0750 ${toString cfg.user.uid} ${toString cfg.user.gid} -"
      ];

      systemd.services."backup-${cfg.name}" = {
        description = "Backup Ghost database and content";
        path = [ pkgs.rsync pkgs.util-linux ];
        serviceConfig.Type = "oneshot";
        # --no-tablespaces: the non-root `ghost` user lacks the PROCESS privilege it would need
        # The tmpfiles rule alone isn't enough: it can run before a network backup share is
        # mounted, and unlike rsync the dump's redirect won't create a missing directory
        # --no-links: the bundled themes (casper, source) are symlinks into the image's install
        #   dir, dangling on the host and recreated by Ghost at startup; the CIFS share also
        #   can't store symlinks (EOPNOTSUPP -> rsync exit 23)
        script = ''
          set -euo pipefail
          mkdir -p ${backupDir}
          runuser -u ${cfg.user.name} -- env HOME=${dataDir} XDG_RUNTIME_DIR=/run/user/${toString cfg.user.uid} \
            ${podman} exec ${dbName} sh -c \
            'MYSQL_PWD="$MYSQL_PASSWORD" exec mysqldump -u"$MYSQL_USER" --single-transaction --no-tablespaces "$MYSQL_DATABASE"' \
            > ${backupDir}/ghost.sql.tmp
          mv ${backupDir}/ghost.sql.tmp ${backupDir}/ghost.sql
          rsync -a --no-links --delete --exclude=/logs/ ${dataDir}/content/ ${backupDir}/content/
        '';
      };

      systemd.timers."backup-${cfg.name}" = {
        description = "Backup Ghost nightly";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.backupTime;
          Persistent = true;
        };
      };
    }))

    # Contribute a proxy entry per name on each zone it's served on (see `whichDomains`) rather
    # than requiring it be listed separately in the machine's configuration.nix. Both go to the
    # same port - Ghost routes the admin app by Host itself
    (lib.mkIf (cfg.enable && cfg.caddy) {
      services.native.caddy.enable = lib.mkDefault true;
      services.native.caddy.domains = f.caddyProxies cfg ([ { inherit (cfg) subdomain port; } ]
        ++ lib.optional (cfg.adminUrl != null) { subdomain = cfg.adminSubdomain; inherit (cfg) port; });
      assertions = [ (f.caddyDomainsAssert "oci.${cfg.name}" cfg) ];
    })
  ];
}
