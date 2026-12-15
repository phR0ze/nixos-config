# Alerting - via ntfy topics about various host concerns
#
# ### Features
# - Configurable alerts for failed systemd units
# - Configurable alerts for CrowdSec activity
# - Configurable alerts for missing, failed or stale `backup-<name>` units
# - Configurable alerts for down/unhealthy podman containers
# - Configurable alerts for new upstream releases of pinned container images, or new builds of a
#   floating tag pinned by digest
# - Configurable alerts for a public IP that no longer matches `host.network.allow.admin`
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }:
let
  cfg = config.services.native.alerts;
  ntfyTopicFile = config.secret.files.${cfg.ntfyTopicSecretRef}.path;

  # Shell function both scripts push through. The topic is the only thing gating who can read the
  # notifications, so the URL is fed to curl as a config on stdin (`-K -`) rather than as an
  # argument - argv is world-readable via `ps`/`/proc/<pid>/cmdline` for as long as curl runs.
  # `printf` is a bash builtin so it never exposes the topic in argv either. ntfy's JSON response
  # echoes the topic back, so it's discarded rather than landing in the unit's journal.
  ntfyFunc = ''
    ntfy() {
      printf 'url = "https://ntfy.sh/%s"\n' "$(cat ${ntfyTopicFile})" \
        | ${pkgs.curl}/bin/curl -sf -o /dev/null -K - "$@"
    }
  '';

  # Shared by every problem-list check: diff the current problems (one per line) against the last
  # set successfully reported, and push only what changed - new problems, resolved ones, and any
  # still outstanding - so a partial recovery reads as one rather than as another failure.
  # Recoveries go out at the same high priority as failures so a priority-filtered subscription
  # never hides them. The state only advances once the push succeeds, so a failed send (e.g. DNS
  # not up yet at boot) is retried on the next run instead of being lost. Returns non-zero only
  # when a needed push failed.
  #   report <state file> <failure title> <recovery title> <current problems>
  reportFunc = ''
    report() {
      local state_file=$1 fail_title=$2 ok_title=$3 current=$4 prev new gone still title msg=""
      prev=$(cat "$state_file" 2>/dev/null || true)
      [ "$current" = "$prev" ] && return 0
      lines() { printf '%s\n' "$1" | sed '/^$/d' | sort -u; }
      new=$(comm -13 <(lines "$prev") <(lines "$current"))
      gone=$(comm -23 <(lines "$prev") <(lines "$current"))
      still=$(comm -12 <(lines "$prev") <(lines "$current"))
      # A lone set of new problems is self-explanatory under the failure title; the label is only
      # needed to tell it apart from the Resolved/Still failing sections.
      if [ -n "$new" ]; then
        if [ -z "$gone$still" ]; then msg+="$new"$'\n'; else msg+="New:"$'\n'"$new"$'\n'; fi
      fi
      [ -n "$gone" ] && msg+="Resolved:"$'\n'"$gone"$'\n'
      [ -n "$still" ] && msg+="Still failing:"$'\n'"$still"$'\n'
      [ -z "$current" ] && msg+="All healthy again"
      if [ -n "$new" ]; then title=$fail_title; else title=$ok_title; fi
      ntfy -H "Title: [ $HOST ] $title" -H "Priority: high" -d "$msg" || return 1
      printf '%s' "$current" > "$state_file"
    }
  '';

  podman = "${config.virtualisation.podman.package}/bin/podman";

  # Users running rootless oci-containers (`podman.user`). Each has its own container store, so
  # root's `podman ps` never lists their containers and they'd all read as missing
  rootlessUsers = lib.unique (lib.filter (u: u != "root") (lib.mapAttrsToList
    (_: c: if c.podman or null != null then c.podman.user else "root")
    config.virtualisation.oci-containers.containers));

  # Split each registered tag into the image-only prefix upstream release names don't carry (`v`,
  # or `ee-` for Pangolin's Enterprise images) and the version proper. A floating tag with no
  # version (`latest`, `lts`) can't be compared against a release, so it's dropped here. A
  # major.minor-only tag (traefik `v3.7`) is republished upstream on every patch, so it's compared
  # at major.minor only - only a new minor/major series is news.
  versionTag = tag: builtins.match "([^0-9]*)([0-9]+(\\.[0-9]+)*)" tag;
  versionedImages = lib.filterAttrs (_: img: img != null) (lib.mapAttrs (_: img:
    let m = versionTag img.tag; in
    if m == null then null else {
      inherit (img) tag repo image;
      prefix = lib.elemAt m 0;
      version = lib.elemAt m 1;
      minorOnly = builtins.length (lib.splitString "." (lib.elemAt m 1)) == 2;
    }) cfg.imageUpdates.images);

  # A floating tag pinned by `digest` has no release to compare, so it's checked for a new build
  # instead: the tag pointing at a different manifest than the pin
  digestImages = lib.filterAttrs (_: img: versionTag img.tag == null && img.digest != null)
    cfg.imageUpdates.images;
in
{
  options.services.native.alerts = {
    enable = lib.mkEnableOption "push notifications for failed units, plus whatever backups, containers and images services register";

    sopsFile = lib.mkOption {
      description = ''
        Path to the host's `secrets.enc.yaml`, decrypted at activation time by sops-nix to source
        the ntfy.sh topic that all the alerts share as their output path.
      '';
      type = lib.types.nullOr lib.types.path;
    };

    ntfyTopicSecretRef = lib.mkOption {
      description = ''
        Key path within `sopsFile` holding the ntfy.sh topic both the failed-unit alert and the
        daily digest push to.
      '';
      type = lib.types.str;
      default = "alerts/ntfyTopic";
    };

    pushScript = lib.mkOption {
      description = ''
        Script other modules push their own notifications through, taking curl arguments (e.g.
        `-H "Title: ..." -d "message"`). Keeps the topic out of argv like the built-in alerts. Must
        run as root to read the topic secret.
      '';
      type = lib.types.package;
      internal = true;
      readOnly = true;
      default = pkgs.writeShellScript "alerts-push" ''
        ${ntfyFunc}
        ntfy "$@"
      '';
    };

    failedUnits = {
      enable = lib.mkOption {
        description = "Push a notification when the set of failed systemd units changes";
        type = lib.types.bool;
        default = true;
      };

      interval = lib.mkOption {
        description = ''
          How often to poll for failed units, as a systemd time span (`OnUnitActiveSec`). Also the
          worst-case delay between a unit failing and the notification going out.
        '';
        type = lib.types.str;
        default = "5min";
        example = "1min";
      };
    };

    securityDigest = {
      enable = lib.mkOption {
        description = "Push a daily summary of sshd, firewall/geo-block and CrowdSec activity";
        type = lib.types.bool;
        default = false;
      };

      crowdsecContainers = lib.mkOption {
        description = ''
          Podman containers running their own CrowdSec engine (separate from the host's, with its
          own decisions), whose active decision count is reported alongside the host's. Each
          module running one adds its own entry, rather than this being listed per host.
        '';
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "crowdsec" ];
      };

      time = lib.mkOption {
        description = "When the digest is pushed, as a systemd `OnCalendar` expression";
        type = lib.types.str;
        default = "05:00";
        example = "Mon 08:00";
      };
    };

    backup = {
      services = lib.mkOption {
        description = ''
          Names of the services whose `backup-<name>.service` units are checked, pushing a
          notification when the set of unhealthy backups changes - a unit that's missing, whose
          last run failed, or that hasn't succeeded in the last 26h (a nightly schedule plus
          slack). Each service that supports backups adds its own name here when its `backupDir`
          is set, rather than this being listed per host. Empty (the default) disables the check.
        '';
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "jellyfin" "vaultwarden" ];
      };

      interval = lib.mkOption {
        description = ''
          How often to check the backups, as a systemd time span (`OnUnitActiveSec`). Also the
          worst-case delay between a backup failing and the notification going out.
        '';
        type = lib.types.str;
        default = "1h";
        example = "15min";
      };
    };

    containers = {
      units = lib.mkOption {
        description = ''
          Podman containers to watch, keyed by the systemd unit that owns them (without
          `.service`), pushing a notification when the set of down or unhealthy containers
          changes. A container stack started by a oneshot unit (e.g. podman-compose `up -d`) keeps
          that unit `active` even once a container crash-loops or exits, so the failed-unit check
          never sees it. Containers are only checked while their unit is `active`: a stopped,
          restarting or failed unit is either intentional or already reported by `failedUnits`.
          Separately, any unit systemd has auto-restarted since the last check is reported too,
          whatever its state - this is what catches a container crash-looping too slowly to hit
          the unit's start limit (and so never showing up as failed).
          Each module running containers adds its own entry, rather than this being listed per
          host. Empty disables the check.
        '';
        type = lib.types.attrsOf (lib.types.listOf lib.types.str);
        default = { };
        example = { pangolin-stack = [ "pangolin" "gerbil" "traefik" "crowdsec" ]; };
      };

      ociContainers = lib.mkOption {
        description = ''
          Watch every `virtualisation.oci-containers` container (each run by its own
          `<backend>-<name>` unit) without each module registering it in `units` itself.
        '';
        type = lib.types.bool;
        default = true;
      };

      interval = lib.mkOption {
        description = ''
          How often to check the containers, as a systemd time span (`OnUnitActiveSec`). Also the
          worst-case delay between a container going down and the notification going out.
        '';
        type = lib.types.str;
        default = "5min";
        example = "1min";
      };
    };

    imageUpdates = {
      images = lib.mkOption {
        description = ''
          Pinned container images to compare against their upstream project's latest GitHub
          release, pushing a notification when the set of outdated images changes. A release is
          only reported once `image` has its tag, so every reported version can be pulled. A notice only,
          never an update - bumping a pin stays a deliberate change after reading the release
          notes. Each module running pinned images adds its own entries, rather than this being
          listed per host. A tag's non-numeric prefix (`v`, `ee-`) is kept on the reported version
          and a major.minor tag (`v3.7`) is compared at major.minor only; a tag with no version in
          it (`latest`, `lts`) is skipped unless `digest` pins it, in which case a new build of the
          tag is reported instead. Empty disables the check.
        '';
        type = lib.types.attrsOf (lib.types.submodule {
          options = {
            tag = lib.mkOption {
              description = "The image tag currently pinned";
              type = lib.types.str;
              example = "v1.7.8";
            };
            repo = lib.mkOption {
              description = "GitHub `owner/repo` whose latest release is compared against `tag`";
              type = lib.types.str;
              example = "crowdsecurity/crowdsec";
            };
            image = lib.mkOption {
              description = ''
                Registry image reference, without a tag, that the pin is pulled from. A new release
                is only reported once its tag exists here - a GitHub release often lands hours or
                days before its image (Docker's official images are rebuilt separately), and
                bumping to a tag that can't be pulled takes the service down.
              '';
              type = lib.types.str;
              example = "docker.io/crowdsecurity/crowdsec";
            };
            digest = lib.mkOption {
              description = ''
                Manifest digest a floating `tag` (`latest`) is pinned at. The tag pointing at any
                other manifest is reported as a new build, since there's no version to compare.
                Ignored for a versioned tag.
              '';
              type = lib.types.nullOr (lib.types.strMatching "sha256:[0-9a-f]{64}");
              default = null;
            };
          };
        });
        default = { };
        example = { crowdsec = { tag = "v1.7.8"; repo = "crowdsecurity/crowdsec"; }; };
      };

      time = lib.mkOption {
        description = "When to check for new releases, as a systemd `OnCalendar` expression";
        type = lib.types.str;
        default = "09:00";
      };
    };

    publicIp = {
      enable = lib.mkOption {
        description = ''
          Push a notification when this host's public IPv4 address stops matching `expected`, e.g.
          a homelab whose ISP-assigned address a Pangolin VPS allowlists, so Newt isn't banned once
          it changes. Only for the host whose own address `expected` is: on the VPS the same
          `allow.admin` holds the homelab's address, not its own.
        '';
        type = lib.types.bool;
        default = false;
      };

      expected = lib.mkOption {
        description = ''
          The address this host should have. Forwarded from the first `host.network.allow.admin`
          CIDR by `modules/default.nix`, a `/32` suffix dropped.
        '';
        type = lib.types.nullOr lib.types.str;
        default = null;
      };

      url = lib.mkOption {
        description = "Service returning the caller's IPv4 address as plain text";
        type = lib.types.str;
        default = "https://ifconfig.me";
      };

      interval = lib.mkOption {
        description = ''
          How often to check, as a systemd time span (`OnUnitActiveSec`). Also the worst-case delay
          between the address changing and the notification going out.
        '';
        type = lib.types.str;
        default = "15min";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        { assertion = cfg.sopsFile != null;
          message = "services.native.alerts.enable requires services.native.alerts.sopsFile (host.secrets) to be set"; }
      ];

      secret.files.${cfg.ntfyTopicSecretRef}.sopsFile = cfg.sopsFile;
    }

    (lib.mkIf cfg.failedUnits.enable {
      systemd.services.check-failed-units = {
        description = "Push a notification when the set of failed systemd units changes";
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "alerts";
          ExecStart = toString (pkgs.writeShellScript "check-failed-units" ''
            set -uo pipefail
            ${ntfyFunc}
            ${reportFunc}
            HOST=${config.networking.hostName}
            # Unit names only - the free-form description is dropped. Podman's transient
            # health-check units (`<64-hex container id>-<hex>.service`/`.timer`) are skipped: one
            # failed probe marks them failed under an unreadable name, and check-containers already
            # reports an unhealthy container by name.
            # awk by store path: it isn't on a systemd unit's default PATH, and a missing awk
            # empties FAILED, silently reporting every failure as healthy
            FAILED=$(systemctl --failed --no-legend --plain | ${pkgs.gawk}/bin/awk '{print $1}' \
              | grep -vE '^[0-9a-f]{64}-[0-9a-f]+\.(service|timer)$' || true)
            report /var/lib/alerts/failed-units.state \
              "systemd unit failure" "systemd units recovered" "$FAILED"
          '');
        };
      };

      systemd.timers.check-failed-units = {
        description = "Check for failed systemd units every ${cfg.failedUnits.interval}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnUnitActiveSec = cfg.failedUnits.interval;
        };
      };
    })

    (lib.mkIf cfg.securityDigest.enable {
      systemd.services.security-digest = {
        description = "Push a daily summary of sshd, firewall/geo-block and CrowdSec activity";
        # The `cscli` wrapper only lands on environment.systemPackages, so config.system.path is
        # needed for the unit to find it - see crowdsec-firewall-bouncer-register in crowdsec.nix
        path = lib.optional config.services.native.crowdsec.enable config.system.path;
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "alerts";
          ExecStart = toString (pkgs.writeShellScript "security-digest" (''
            set -uo pipefail
            ${ntfyFunc}
            HOST=${config.networking.hostName}
            jq=${pkgs.jq}/bin/jq

            # Rejected SSH logins, one line per connection that never authenticated. Matching on
            # these rather than "Failed password" works with key-only auth (sshd.harden), and avoids
            # counting a legit client's agent trying a wrong key before the right one. openssh 9.8+
            # logs auth from sshd-session (10.x also sshd-auth) rather than sshd, and socket
            # activation renames the unit, so match the syslog identifiers instead of `-u sshd`.
            # Counts only - never the matched lines, which carry source IPs and usernames.
            SSH_REJECTS=$(journalctl -t sshd -t sshd-session -t sshd-auth --since "-1 day" -o cat \
              | grep -E 'Invalid user |Connection closed by authenticating user |Disconnecting authenticating user ' \
              || true)
            SSH_COUNT=$(printf '%s' "$SSH_REJECTS" | grep -c . || true)
            SSH_SOURCES=$(printf '%s' "$SSH_REJECTS" | grep -oE '[^ ]+ port [0-9]+' | cut -d' ' -f1 \
              | sort -u | grep -c . || true)
            MSG="SSH rejects: $SSH_COUNT ($SSH_SOURCES IPs)"
          ''
          # The kernel LOG lines CrowdSec's port-scan scenario reads, so a drop in bans can be
          # told apart from a drop in input. `_TRANSPORT=kernel` rather than `-k`, which only
          # covers the current boot.
          + lib.optionalString config.networking.firewall.logRefusedConnections ''
            REFUSED=$(journalctl _TRANSPORT=kernel --since "-1 day" -o cat \
              | grep '^refused connection: ' || true)
            REFUSED_COUNT=$(printf '%s' "$REFUSED" | grep -c . || true)
            REFUSED_SOURCES=$(printf '%s' "$REFUSED" | grep -oE 'SRC=[^ ]+' | sort -u | grep -c . || true)
            MSG+=$'\n'"Refused conns: $REFUSED_COUNT ($REFUSED_SOURCES IPs)"
          ''
          # Diffed against the value at the last sent digest - the title's 24h on the daily schedule,
          # less after a manual run. The counter resets on every ruleset reload, so a lower reading
          # (or no saved one) is reported as-is, since that reset.
          #   nft_counter <label> <counter name in the `geoblock` table>
          + lib.optionalString config.devices.network.harden.enable ''
            COUNTERS=()
            nft_counter() {
              local label=$1 name=$2 now prev out
              if now=$(${pkgs.nftables}/bin/nft -j list counter ip geoblock "$name" 2>/dev/null \
                  | $jq -er '.nftables[] | .counter? // empty | .packets'); then
                prev=$(cat "/var/lib/alerts/$name.last" 2>/dev/null || true)
                if [ -n "$prev" ] && [ "$now" -ge "$prev" ]; then
                  out="$((now - prev)) pkts"
                else
                  out="$now pkts (since reset)"
                fi
                COUNTERS+=("$name=$now")
              else
                out="n/a"
              fi
              MSG+=$'\n'"$label: $out"
            }
            nft_counter Geo-blocked geoblock-dropped
          ''
          + lib.optionalString config.devices.network.harden.blockDatacenters ''
            nft_counter "Datacenter-blocked" datacenter-dropped
          ''
          # Alerts raised in the last 24h, then one line per scenario (most frequent first, the
          # `crowdsecurity/` hub prefix dropped, with how many distinct IPs raised it), and the
          # decisions active now. AppSec CRS alerts are named after their anomaly scores
          # ("anomaly score out-of-band: sql_injection: 10, rce: 35, ..."), so every score
          # combination was its own line - 27 lines for ~10 scenarios (hosts/vps1, 2026-10-11) -
          # they're grouped as one `appsec-crs` line instead. Both lists are paged by default
          # (100 alerts / 50), so `--limit 0` is needed for a true count. Without
          # `-a` neither includes community (CAPI) or blocklist entries, only this engine's own
          # detections. Scenario names only - never the alerts' source addresses. `n/a` if cscli
          # fails rather than a misleading 0.
          #   crowdsec_summary <label> <cscli command...>
          + ''
            crowdsec_summary() {
              local label=$1 raw active alerts scenarios=""; shift
              if raw=$("$@" decisions list --limit 0 -o raw 2>/dev/null); then
                active=$(printf '%s\n' "$raw" | tail -n +2 | grep -c . || true)
              else
                active="n/a"
              fi
              if raw=$("$@" alerts list --since 24h --limit 0 -o json 2>/dev/null) \
                  && raw=$(printf '%s' "$raw" | $jq -er '. // [] | (length | tostring),
                    (map(.scenario |= (sub("^anomaly score out-of-band.*"; "appsec-crs") | sub("^crowdsecurity/"; "")))
                      | group_by(.scenario)
                      | map({s: .[0].scenario, n: length, ips: (map(.source.ip // .source.value) | unique | length)})
                      | sort_by(-.n)[] | "  \(.s): \(.n) (\(.ips) IPs)")'); then
                alerts=$(printf '%s\n' "$raw" | head -n 1)
                scenarios=$(printf '%s\n' "$raw" | tail -n +2)
              else
                alerts="n/a"
              fi
              MSG+=$'\n'"$label: $alerts alerts, $active bans active"
              if [ -n "$scenarios" ]; then MSG+=$'\n'"$scenarios"; fi
            }
          ''
          # Only report CrowdSec on hosts running it
          + lib.optionalString config.services.native.crowdsec.enable ''
            crowdsec_summary CrowdSec cscli
          ''
          # Each containerized engine is a separate LAPI with its own decisions, never visible to
          # the host's cscli
          + lib.concatMapStrings (c: ''
            crowdsec_summary ${lib.escapeShellArg "CrowdSec [${c}]"} ${podman} exec ${lib.escapeShellArg c} cscli
          '') cfg.securityDigest.crowdsecContainers
          + ''
            ntfy -H "Title: [ $HOST ] Daily security digest" -d "$MSG" || exit 1
          ''
          # Only advanced once the digest is sent, so a failed push doesn't drop a day's drops
          + lib.optionalString config.devices.network.harden.enable ''
            for c in "''${COUNTERS[@]}"; do printf '%s' "''${c#*=}" > "/var/lib/alerts/''${c%%=*}.last"; done
          ''));
        };
      };

      systemd.timers.security-digest = {
        description = "Push the daily security digest";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.securityDigest.time;
          Persistent = true;
        };
      };
    })

    (lib.mkIf (cfg.backup.services != [ ]) {
      systemd.services.check-backups = {
        description = "Push a notification when the set of unhealthy backups changes";
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "alerts";
          ExecStart = toString (pkgs.writeShellScript "check-backups" ''
            set -uo pipefail
            ${ntfyFunc}
            ${reportFunc}
            HOST=${config.networking.hostName}
            STATE_DIR=/var/lib/alerts
            MAX_AGE=$((26 * 3600))
            NOW=$(date +%s)

            # systemd forgets a unit's last run on reboot, so each backup's last successful finish
            # is persisted here instead. A service with no record yet is seeded with now, giving
            # it MAX_AGE to produce its first success rather than alerting straight after deploy.
            PROBLEMS=""
            for svc in ${lib.escapeShellArgs cfg.backup.services}; do
              unit="backup-$svc.service"
              last_file="$STATE_DIR/backup-$svc.last"
              [ -s "$last_file" ] || echo "$NOW" > "$last_file"

              if [ "$(systemctl show -P LoadState "$unit")" != "loaded" ]; then
                PROBLEMS+="$svc: backup unit not found"$'\n'
                continue
              fi

              # Result stays `success` for a unit that hasn't run this boot, so only an exit
              # timestamp means there's a real run to record
              result=$(systemctl show -P Result "$unit")
              exited=$(systemctl show --timestamp=unix -P ExecMainExitTimestamp "$unit")
              exited=''${exited#@}
              if [ "$result" != "success" ]; then
                PROBLEMS+="$svc: last backup run failed ($result)"$'\n'
              elif [ -n "$exited" ] && [ "$exited" -gt "$(cat "$last_file")" ]; then
                echo "$exited" > "$last_file"
              fi

              # No age in the message, otherwise it changes every check and re-notifies
              if [ $((NOW - $(cat "$last_file"))) -gt "$MAX_AGE" ]; then
                PROBLEMS+="$svc: no successful backup in over 26h"$'\n'
              fi
            done
            # Drop the trailing newline so it compares equal to the state, which $(cat) strips too
            PROBLEMS=$(printf '%s' "$PROBLEMS")
            report "$STATE_DIR/backups.state" "backup problem" "backups recovered" "$PROBLEMS"
          '');
        };
      };

      systemd.timers.check-backups = {
        description = "Check backup health every ${cfg.backup.interval}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5min";
          OnUnitActiveSec = cfg.backup.interval;
        };
      };
    })

    (lib.mkIf cfg.containers.ociContainers {
      services.native.alerts.containers.units = lib.mapAttrs'
        (name: _: lib.nameValuePair "${config.virtualisation.oci-containers.backend}-${name}" [ name ])
        config.virtualisation.oci-containers.containers;
    })

    (lib.mkIf (cfg.containers.units != { }) {
      systemd.services.check-containers = {
        description = "Push a notification when the set of down or unhealthy containers changes";
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "alerts";
          ExecStart = toString (pkgs.writeShellScript "check-containers" (''
            set -uo pipefail
            ${ntfyFunc}
            ${reportFunc}
            HOST=${config.networking.hostName}

            # One snapshot for every check. `.Status` is free-form ("Up 3 hours (unhealthy)"), so
            # only its health suffix is used - never the uptime, which changes every run and would
            # re-notify
            PS=$(${podman} ps -a --format '{{.Names}}|{{.State}}|{{.Status}}')
          '' + lib.concatMapStrings (u: let usr = config.users.users.${u}; in ''
            PS+=$'\n'$(${pkgs.util-linux}/bin/runuser -u ${lib.escapeShellArg u} -- \
              env HOME=${lib.escapeShellArg usr.home} XDG_RUNTIME_DIR=/run/user/${toString usr.uid} \
              ${podman} ps -a --format '{{.Names}}|{{.State}}|{{.Status}}')
          '') rootlessUsers + ''
            PROBLEMS=""
            # Restart counters are only advanced once the report is sent (below), so a restart
            # spotted during a failed push is reported again next run rather than being lost
            declare -A RESTARTS=()
          '' + lib.concatStrings (lib.mapAttrsToList (unit: names: ''
            # NRestarts only counts systemd's own automatic restarts (a container that exited
            # under Restart=), and resets on a manual start - so any increase since the last check
            # means it died on its own. Reported regardless of the unit's state, since a crash loop
            # spends most of its time `activating`/`auto-restart` rather than `active`.
            restarts=$(systemctl show -P NRestarts ${lib.escapeShellArg "${unit}.service"})
            last_file=${lib.escapeShellArg "/var/lib/alerts/restarts-${unit}"}
            last=$(cat "$last_file" 2>/dev/null || echo "$restarts")
            if [ "''${restarts:-0}" -gt "''${last:-0}" ]; then
              PROBLEMS+=${lib.escapeShellArg "${unit}: restarted by systemd after exiting"}$'\n'
            fi
            RESTARTS[$last_file]=''${restarts:-0}

            if [ "$(systemctl show -P ActiveState ${lib.escapeShellArg "${unit}.service"})" = "active" ]; then
              for c in ${lib.escapeShellArgs names}; do
                line=$(printf '%s\n' "$PS" | grep -m1 "^$c|" || true)
                state=$(printf '%s' "$line" | cut -d'|' -f2)
                if [ -z "$line" ]; then
                  PROBLEMS+="$c: missing"$'\n'
                elif [ "$state" != "running" ]; then
                  PROBLEMS+="$c: $state"$'\n'
                elif [[ "$line" == *"(unhealthy)"* ]]; then
                  PROBLEMS+="$c: unhealthy"$'\n'
                fi
              done
            fi
          '') cfg.containers.units) + ''
            # Drop the trailing newline so it compares equal to the state, which $(cat) strips too
            PROBLEMS=$(printf '%s' "$PROBLEMS")
            if report /var/lib/alerts/containers.state \
                "container down" "containers recovered" "$PROBLEMS"; then
              for f in "''${!RESTARTS[@]}"; do echo "''${RESTARTS[$f]}" > "$f"; done
            fi
          ''));
        };
      };

      systemd.timers.check-containers = {
        description = "Check container health every ${cfg.containers.interval}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5min";
          OnUnitActiveSec = cfg.containers.interval;
        };
      };
    })

    (lib.mkIf (versionedImages != { } || digestImages != { }) {
      systemd.services.check-image-updates = {
        description = "Push a notification when pinned container images fall behind upstream";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "alerts";
          ExecStart = toString (pkgs.writeShellScript "check-image-updates" (''
            set -uo pipefail
            ${ntfyFunc}
            HOST=${config.networking.hostName}
            STATE_FILE=/var/lib/alerts/image-updates.state
            PREV=$(cat "$STATE_FILE" 2>/dev/null || true)
            REPORT=""

            # Latest non-prerelease release tag, with any leading `v` dropped so `v1.7.8` and
            # `1.7.8` compare equal
            latest() {
              ${pkgs.curl}/bin/curl -sf --max-time 30 \
                "https://api.github.com/repos/$1/releases/latest" \
                | ${pkgs.jq}/bin/jq -er '.tag_name' | sed 's/^v//'
            }

            # Whether an image reference can actually be pulled - its manifest exists. Only the
            # manifest is fetched, never the image. References are fully qualified, so skopeo gets
            # an empty registries.conf: it rejects the v1-format /etc/containers/registries.conf
            # NixOS generates ("registries.conf must be in v2 format"), which podman still accepts
            pullable() {
              ${pkgs.skopeo}/bin/skopeo --registries-conf ${pkgs.writeText "registries.conf" ""} \
                inspect --raw --no-creds --retry-times 2 "docker://$1" >/dev/null 2>&1
            }

            # Digest of the manifest an image reference points at: the sha256 of its raw bytes,
            # the same digest the reference was pinned by. Piped straight into sha256sum, since
            # capturing it with $(...) would strip a trailing newline and change the hash
            digest() {
              local sum
              sum=$(${pkgs.skopeo}/bin/skopeo --registries-conf ${pkgs.writeText "registries.conf" ""} \
                inspect --raw --no-creds --retry-times 2 "docker://$1" | sha256sum) || return 1
              printf 'sha256:%s' "''${sum%% *}"
            }
          '' + lib.concatStrings (lib.mapAttrsToList (name: img: ''
            if new=$(digest ${lib.escapeShellArg "${img.image}:${img.tag}"}); then
              if [ "$new" != ${lib.escapeShellArg img.digest} ]; then
                REPORT+=${lib.escapeShellArg "${name}: ${img.tag} has a new build (${img.digest} -> "}"$new)"$'\n'
              fi
            else
              # Keep the last known result rather than flip-flopping the state on a failed fetch
              old=$(printf '%s\n' "$PREV" | grep -m1 ${lib.escapeShellArg "^${name}: "} || true)
              [ -n "$old" ] && REPORT+="$old"$'\n'
            fi
          '') digestImages) + lib.concatStrings (lib.mapAttrsToList (name: img: ''
            if new=$(latest ${lib.escapeShellArg img.repo}); then
              ${lib.optionalString img.minorOnly ''new=$(printf '%s' "$new" | cut -d. -f1-2)''}
              if [ "$new" = ${lib.escapeShellArg img.version} ]; then
                :
              elif pullable ${lib.escapeShellArg "${img.image}:${img.prefix}"}"$new"; then
                REPORT+=${lib.escapeShellArg "${name}: ${img.tag} -> ${img.prefix}"}"$new"$'\n'
              else
                # Released but not yet pullable (or the registry is unreachable) - keep the last
                # known result for this pin, so it's reported on a later run once the image is published
                old=$(printf '%s\n' "$PREV" | grep -m1 -F ${lib.escapeShellArg "${name}: ${img.tag} -> "} || true)
                [ -n "$old" ] && REPORT+="$old"$'\n'
              fi
            else
              # Keep the last known result rather than flip-flopping the state on a failed fetch
              old=$(printf '%s\n' "$PREV" | grep -m1 ${lib.escapeShellArg "^${name}: "} || true)
              [ -n "$old" ] && REPORT+="$old"$'\n'
            fi
          '') versionedImages) + ''
            # Drop the trailing newline so it compares equal to PREV, which $(cat) strips too
            REPORT=$(printf '%s' "$REPORT")

            # Report only newly changed results - a still-outdated pin doesn't re-notify daily,
            # and catching up on a pin is its own confirmation
            # The state only advances once the push succeeds, so a failed send is retried next run
            if [ "$REPORT" != "$PREV" ] && [ -n "$REPORT" ]; then
              ntfy -H "Title: [ $HOST ] new container image version(s)" -d "$REPORT" || exit 0
            fi
            printf '%s' "$REPORT" > "$STATE_FILE"
          ''));
        };
      };

      systemd.timers.check-image-updates = {
        description = "Check pinned container images for new upstream releases";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.imageUpdates.time;
          Persistent = true;
          RandomizedDelaySec = "15min";
        };
      };
    })

    # A failed lookup (network down, service unreachable) keeps the last state and retries on the
    # next run, so it never reads as a change or a recovery
    (lib.mkIf cfg.publicIp.enable (let
      expected = lib.removeSuffix "/32" cfg.publicIp.expected;
    in {
      assertions = [
        { assertion = cfg.publicIp.expected != null
            && builtins.match "[0-9]+(\\.[0-9]+){3}" expected != null;
          message = "services.native.alerts.publicIp requires 'expected' to be a single IPv4 address, normally the first host.network.allow.admin CIDR"; }
      ];

      systemd.services.check-public-ip = {
        description = "Push a notification when the public IP stops matching the allowlist";
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "alerts";
          ExecStart = toString (pkgs.writeShellScript "check-public-ip" ''
            set -uo pipefail
            ${ntfyFunc}
            ${reportFunc}
            HOST=${config.networking.hostName}
            if ! IP=$(${pkgs.curl}/bin/curl -4 -sf --max-time 30 ${lib.escapeShellArg cfg.publicIp.url}) \
                || ! [[ "$IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]]; then
              echo "Couldn't determine the public IP, keeping the last state" >&2
              exit 0
            fi
            PROBLEM=""
            if [ "$IP" != ${lib.escapeShellArg expected} ]; then
              PROBLEM="Public IP is $IP, not ${expected}"
            fi
            report /var/lib/alerts/public-ip.state \
              "public IP changed" "public IP matches the allowlist again" "$PROBLEM"
          '');
        };
      };

      systemd.timers.check-public-ip = {
        description = "Check the public IP every ${cfg.publicIp.interval}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5min";
          OnUnitActiveSec = cfg.publicIp.interval;
        };
      };
    }))
  ]);
}
