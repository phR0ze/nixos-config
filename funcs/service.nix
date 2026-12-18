# Service management functions
#---------------------------------------------------------------------------------------------------
{ lib, pkgs, ... }:
let
  # Host bridge interface name for a service's podman network e.g. `contBridge "homarr"` ->
  # "podman-homarr". Prefixed so every service bridge falls under the fleet's `iifname "podman*"`
  # rules (container DNS in modules/virtualization/podman.nix, and devices.network.harden's
  # geoblock/connlimit exemptions) the same as podman's own auto-named `podmanN` bridges. Cut to
  # the kernel's 15-character interface-name limit (IFNAMSIZ), so only the first 8 characters of
  # the service name survive e.g. "podman-stirling" — two services sharing those would collide.
  #-------------------------------------------------------------------------------------------------
  contBridge = name: builtins.substring 0 15 "podman-${name}";

  # Host-side veth interface name for a container e.g. `contVeth "homarr"` -> "veth-homarr", in
  # place of netavark's anonymous, creation-ordered `vethN`, so `ip link`/`resolvectl`/`bridge link`
  # show which container each one belongs to. Purely for readability - firewall rules match the
  # bridge (`contBridge`), which is the incoming interface for container traffic, never the veth.
  # Keyed by *container* name (not service) since every container needs its own veth; cut to the
  # same 15-character IFNAMSIZ limit, so only 10 characters of the name survive e.g.
  # "veth-stirling-p" - modules/virtualization/podman.nix asserts they stay unique.
  #-------------------------------------------------------------------------------------------------
  contVeth = container: builtins.substring 0 15 "veth-${container}";

  # First subordinate uid/gid of a `rootlessUser`: one 65536 block per uid above NixOS's automatic
  # ranges, which end below 1.91e9 (`allocSubUid` in nixpkgs' update-users-groups.pl). Only valid
  # for uids 2000-3999 (`rootlessAssert`), keeping the block below 2^31.
  subIdStart = uid: 2000000000 + (uid - 2000) * 65536;
in {
  # Exposed for modules that need the bridge name e.g. for nftables `iifname` rules
  inherit contBridge contVeth;

  # `virtualisation.oci-containers.containers.<container>.networks` entry attaching a container to
  # a service's podman network with a named host-side veth (see `contVeth`), e.g.
  # `networks = [ (f.contNetwork cfg.name "${cfg.name}-redis") ];`
  #-------------------------------------------------------------------------------------------------
  contNetwork = network: container: "${network}:host_interface_name=${contVeth container}";

  # Compute the Nth host address within a service's `/24` subnet e.g.
  # `hostInSubnet "10.89.107.0/24" 3` -> "10.89.107.3". Used for a multi-container service (like
  # Pangolin) where every container shares one `cfg.subnet` but needs its own fixed `cfg.ip`-style
  # address — see `cfg.ip`'s description in `modules/types/service.nix` for why it's fixed at all.
  #-------------------------------------------------------------------------------------------------
  hostInSubnet = subnet: host: "${lib.removeSuffix "0/24" subnet}${toString host}";

  # `services.native.caddy.domains` entries putting an app's proxies on the zones it's served on:
  # its primary (first) domain, or every one with `whichDomains = "all"`. `cfg` carries the
  # options from modules/types/caddy_domains.nix.
  #
  # Usage: `services.native.caddy.domains = f.caddyProxies cfg [ { inherit (cfg) subdomain port; } ];`
  #-------------------------------------------------------------------------------------------------
  caddyProxies = cfg: proxies: lib.genAttrs
    (if cfg.whichDomains == "all" then cfg.domains else lib.take 1 cfg.domains)
    (_: { inherit proxies; });

  # The assertion every Caddy-fronted app shares: with no domains its proxies would go nowhere
  # Usage: `assertions = [ (f.caddyDomainsAssert "native.jellyfin" cfg) ];`
  #-------------------------------------------------------------------------------------------------
  caddyDomainsAssert = svc: cfg: {
    assertion = cfg.domains != [ ];
    message = "services.${svc} with caddy requires 'domains', normally forwarded from 'host.network.domains'";
  };

  # `extraOptions` for the hardening fields modules/types/service.nix declares (`capDropAll`,
  # `noNewPrivileges`, `readOnlyRootfs`), so every module gets the same flags from one place.
  # A read-only rootfs also drops podman's default `--read-only-tmpfs` mounts: /run and /var/tmp
  # would be writable *and* executable, and /dev/shm stays read-only. The only scratch space is a
  # noexec/nosuid/nodev /tmp, so a dropped binary can't be run from anywhere writable. Data
  # volumes need their own `noexec,nosuid,nodev` mount options for the same guarantee.
  # - tmpSize: cap for /tmp e.g. "16m"; podman's default is half the host's RAM, though writes
  #   still count against the container's `--memory`
  #
  # Usage: `extraOptions = [ ... ] ++ f.contHardening { inherit cfg; };`
  #-------------------------------------------------------------------------------------------------
  contHardening = { cfg, tmpSize ? null }:
    lib.optionals cfg.capDropAll [ "--cap-drop=ALL" ]
    ++ lib.optionals cfg.noNewPrivileges [ "--security-opt=no-new-privileges" ]
    ++ lib.optionals cfg.readOnlyRootfs [
      "--read-only" "--read-only-tmpfs=false"
      "--tmpfs=/tmp:rw,noexec,nosuid,nodev${lib.optionalString (tmpSize != null) ",size=${tmpSize}"}"
    ];

  # `networking.nftables.tables.<name>` confining the outbound connections of the given users. It
  # matches by socket owner on the output hook, so it covers a native service running as its own
  # user, or rootless podman's pasta (whose container traffic leaves as host sockets of the user
  # and its subordinate ids), and still holds after an escape from either since the process keeps
  # those ids. Replies to inbound connections (e.g. Caddy's requests) always get through; new
  # connections must be in `allow` or, with `internet`, to a public address. Everything else is
  # rejected so dials fail at once instead of timing out. Unix sockets aren't covered.
  # - uids: uids or "start-end" ranges, e.g. `[ cfg.uid ]`; pin them (see `uidGuard`)
  # - allow: nft statements accepted first, e.g. `[ "ip daddr 127.0.0.53 udp dport 53 accept" ]`
  # - internet: also allow any address outside the private/LAN/loopback/link-local ranges
  #
  # Usage: `networking.nftables.tables."vaultwarden-egress" = f.userEgress { uids = [ 2006 ]; };`
  # Debug: `sudo nft list table inet <name>`
  #-------------------------------------------------------------------------------------------------
  userEgress = { uids, allow ? [ ], internet ? false }: let
    # Nothing private: LAN, the host itself, container networks, CGNAT, link-local, multicast
    public = [
      "ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3 } jump deny"
      "ip6 daddr { ::/127, ::ffff:0:0/96, fc00::/7, fe80::/10, ff00::/8 } jump deny"
      "accept"
    ];
  in {
    family = "inet";
    content = ''
      chain output {
        type filter hook output priority filter; policy accept;
        meta skuid { ${lib.concatMapStringsSep ", " toString uids} } jump egress
      }

      chain egress {
        ${lib.concatStringsSep "\n  " ([ "ct state established,related accept" ] ++ allow
          ++ (if internet then public else [ "jump deny" ]))}
      }

      chain deny {
        meta l4proto tcp reject with tcp reset
        reject with icmpx admin-prohibited
      }
    '';
  };

  # `ExecStartPre` entry refusing to start a unit whose user doesn't have its pinned uid. NixOS
  # never changes an existing user's uid (update-users-groups.pl keeps the old one with only a
  # warning), so pinning one for an already-deployed service would leave a uid-keyed `userEgress`
  # rule matching nothing. This fails closed instead: renumber with `usermod -u`/`groupmod -g`.
  #
  # Usage: `systemd.services.vaultwarden.serviceConfig.ExecStartPre = [ (f.uidGuard "vaultwarden" 2006) ];`
  #-------------------------------------------------------------------------------------------------
  uidGuard = user: uid: "+${pkgs.writeShellScript "uid-guard-${user}" ''
    actual=$(${pkgs.coreutils}/bin/id -u ${user})
    if [ "$actual" != ${toString uid} ]; then
      echo "${user} has uid $actual, not its pinned ${toString uid}; its egress rule wouldn't match." >&2
      echo "Renumber it: usermod -u ${toString uid} ${user} && groupmod -g ${toString uid} ${user}" >&2
      exit 1
    fi
  ''}";

  # Assertions every `services.oci.<name>` module shares, covering the fields declared by
  # modules/types/service.nix that have no safe default and so must be supplied by the host.
  #
  # A plain function of the service's own `cfg` — deliberately not a module taking `config`, the
  # way the old modules/types/service_base.nix was. That let it read `config.host.*` directly,
  # which is exactly the coupling the host-option forwarding in modules/default.nix exists to
  # avoid. Anything a service needs from the host arrives through its own options now, so the
  # checks here only ever look at `cfg`.
  #
  # There's no built-in uid default — a machine's configuration.nix is the single place
  # `services.oci.<name>.user.uid` gets set. The group id always mirrors the user id (see
  # modules/types/user.nix), so there's no separate gid to set.
  #
  # Usage: `assertions = f.ociAsserts cfg;` inside the module's own `enable`-gated config block.
  #-------------------------------------------------------------------------------------------------
  ociAsserts = cfg: let
    req = field: value: {
      assertion = value;
      message = "services.oci.${toString cfg.name} requires '${field}' to be set";
    };
  in [
    (req "name" (cfg.name != null && cfg.name != ""))
    (req "port" (cfg.port > 0))
  # A rootless service (OneUp) drops `subnet`/`ip` from its options: it has no podman network
  ] ++ lib.optionals (cfg ? subnet) [
    (req "subnet" (cfg.subnet != null && cfg.subnet != ""))
    (req "ip" (cfg.ip != null && cfg.ip != ""))
  ] ++ [
    (req "user.name" (cfg.user != null && cfg.user.name != null && cfg.user.name != ""))
    (req "user.group" (cfg.user != null && cfg.user.group != null && cfg.user.group != ""))
    (req "user.uid" (cfg.user != null && cfg.user.uid != null && cfg.user.uid > 0))
    (req "user.gid" (cfg.user != null && cfg.user.gid != null && cfg.user.gid > 0))
  ];

  # Create a user for a containerized application to use. This is useful for setting the permissions 
  # on the /var/lib/APP directory to something that can be read by the container user.
  # - user: user object of the form { name; group; uid; gid }
  #-------------------------------------------------------------------------------------------------
  createUser = user: {
    name = user.name;
    isNormalUser = true;
    uid = user.uid;
    group = user.group;

    # Assign the app user space to use, defaults to 0700 permission
    home = "/var/lib/${user.name}";
    createHome = true;
  };

  # Extra `users.users.<name>` attrs for an app user that runs its containers under its own
  # rootless podman (`podman.user`): lingering, for the /run/user/<uid> dir podman needs, and a
  # pinned subordinate uid/gid block (`subIdStart`) so `userEgress` can name it, see `rootlessUids`
  # Usage: `users.users.${cfg.user.name} = f.createUser cfg.user // f.rootlessUser cfg.user;`
  rootlessUser = user: let start = subIdStart user.uid; in {
    linger = true;
    autoSubUidGidRange = false;
    subUidRanges = [ { startUid = start; count = 65536; } ];
    subGidRanges = [ { startGid = start; count = 65536; } ];
  };

  # `userEgress` uids of a `rootlessUser`: the user itself, which owns rootless podman's pasta
  # sockets, plus its subordinate ids, which a container escape could also land as
  rootlessUids = user: let start = subIdStart user.uid; in
    [ user.uid "${toString start}-${toString (start + 65535)}" ];

  # Host id a container's uid/gid `id` (1-65536) lands on under a `rootlessUser`'s default rootless
  # mapping, i.e. without `--userns=keep-id`: container root is the user itself and ids 1-65536 are
  # its subordinate block. Owning a data dir by this lets the container write it without keep-id,
  # whose non-default mapping makes podman copy-chown every file of each new image before start
  # Usage: `f.rootlessHostId cfg.user cfg.user.uid`
  rootlessHostId = user: id: subIdStart user.uid + id - 1;

  # Assertion keeping a `rootlessUser`'s subordinate ids clear of the automatic ranges and < 2^31
  # Usage: `assertions = [ (f.rootlessAssert "oci.oneup" cfg) ];`
  rootlessAssert = name: cfg: {
    assertion = cfg.user.uid >= 2000 && cfg.user.uid < 4000;
    message = "services.${name}: 'user.uid' must be in 2000-3999, its subordinate ids are derived from it";
  };

  # Create a group for a containerized application to use. This is useful for setting the permissions 
  # on the /var/lib/APP directory to something that can be read by the container user.
  # - user: user object of the form { name; group; uid; gid }
  createGroup = user: {
    gid = user.gid;
  };

  # Create systemd service for podman network creation
  # - name: name of the network to create e.g. `homarr`
  # - subnet: fixed CIDR for this network e.g. `10.89.101.0/24` (gateway defaults to the .1 address)
  #
  # The bridge is named by `contBridge`. A network that already exists with any other bridge name
  # (e.g. one created before that prefix existed) is removed and recreated — `rm -f` also removes
  # its containers, which their own units' `Restart=always` brings straight back.
  #
  # Pinned rather than left to netavark's auto-IPAM. Podman/netavark have a long-standing bug
  # (containers/podman#27516, containers/netavark#302) where the hostport DNAT rule for a stopped
  # container is never removed — a new rule is just appended on every restart, and the stale one
  # (pointing at a dead container IP) wins because nftables evaluates in insertion order. Auto-IPAM
  # compounds this: if the network itself ever gets recreated (not just the container), it can land
  # on a *different* subnet than before, leaving the host bridge interface holding a stale address
  # for a subnet nothing routes to anymore. Pinning the subnet keeps the network's addressing stable
  # across recreation; pinning each container's own IP (see the `--ip=` extraOptions in each
  # services.oci.* module) makes the leftover stale rule harmless even when netavark fails to clean
  # it up, since it ends up identical to the live one instead of pointing at a dead address.
  #-------------------------------------------------------------------------------------------------
  createContNetwork = { name, subnet }: let
    bridge = contBridge name;
  in {
    path = [ pkgs.podman ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStop = [
        "${pkgs.podman}/bin/podman network rm -f ${name}"
      ];
    };
    script = ''
      if podman network exists ${name} \
          && [ "$(podman network inspect --format '{{.NetworkInterface}}' ${name})" != "${bridge}" ]; then
        podman network rm -f ${name}
      fi
      # A network left behind by a renamed or removed service (e.g. `newt` -> `newt-a`, whose old
      # unit never got to run its ExecStop across a reboot) still claims this subnet, and podman
      # refuses to create a second network on it. Remove it - without -f, so one still in use by
      # a container fails here, naming the conflict, instead of being torn out from under it.
      for other in $(podman network ls --format '{{.Name}}'); do
        [ "$other" = ${name} ] && continue
        if podman network inspect --format '{{range .Subnets}}{{.Subnet}} {{end}}' "$other" \
            | tr ' ' '\n' | grep -qxF ${subnet}; then
          echo "removing stale network $other, which holds ${subnet}"
          podman network rm "$other"
        fi
      done
      if ! podman network exists ${name}; then
        podman network create --interface-name ${bridge} --subnet ${subnet} ${name}
      fi
    '';
  };

  # Extend systemd service for podman app service. By using the same name as the originally generated 
  # systemd service by the `oci-container` directive we can simply include more configuration for 
  # that service such as the dependency on the podman network it is to use.
  # - name: name of the podman-SUFFIX to use
  # - deps: an optional argument that when given are additional dependency services
  # - rootless: the container runs under its own user's podman (`podman.user`) on pasta, so there's
  #   no `podman-network-<name>` to wait for and its user's /run/user dir must stay reachable
  #-------------------------------------------------------------------------------------------------
  extendContService = { name, deps ? null, rootless ? false }: {

    # Don't start this container unless the required services start
    requires = lib.optional (!rootless) "podman-network-${name}.service"
      ++ lib.optionals (deps != null) (map (x: "podman-${name}-${x}.service") deps);

    # Only start this container after these services
    after = lib.optional (!rootless) "podman-network-${name}.service"
      ++ lib.optionals (deps != null) (map (x: "podman-${name}-${x}.service") deps);

    serviceConfig = {
      Restart = lib.mkForce "always";
      WorkingDirectory = "/var/lib/${name}";

      # Defense-in-depth systemd sandboxing for the `podman run` wrapper process itself (on top of
      # whatever isolation the container already has). Every host-side volume mount across
      # `services/oci/*.nix` lives under `/var/lib/<name>` (already covered by `WorkingDirectory`
      # above) or is a read-only `/etc/localtime` bind — neither is affected by the restrictions
      # below, so this is safe to apply uniformly rather than per-service.
      # NOT NoNewPrivileges — rootful podman runs crun as root, then setresuid()s down to each
      # container's configured non-root user (newt/oneup both set `user = "<uid>:<gid>"`).
      # That drop needs crun to retain CAP_SETUID/CAP_SETGID through the transition, which
      # NoNewPrivileges on the wrapping systemd unit blocks — `crun: setresuid to \`2002\`:
      # Operation not permitted` on every container that runs as non-root until this was reverted.
      # NOT ProtectHostname — it blocks the sethostname syscall for the whole unit, including
      # `crun` setting the container's own hostname inside its own private UTS namespace (every
      # services.oci.* container sets `hostname = ...`). That's not a host-hostname change being
      # blocked, it's normal container setup: `crun: sethostname: Operation not permitted` on every
      # single container until this was reverted.
      ProtectClock = true;
      # NOT ProtectKernelTunables — podman's netavark backend writes per-interface sysctls
      # (net.ipv4.conf.<iface>.route_localnet, arp_notify, etc.) under /proc/sys every time it
      # creates a container's network namespace. Blocking that isn't hardening against a threat
      # the container poses to the host, it's blocking podman's own normal container-network
      # setup — every services.oci.* container failed to start with this enabled
      # NOT RestrictSUIDSGID — unconfirmed, but a real suspect: podman extracts image layers as
      # root and preserves each file's mode bits from the tar, including the setuid/setgid bit on
      # binaries some base images ship (e.g. Debian/Ubuntu-derived images' /usr/bin/sudo, /bin/su).
      # Blocking the chmod that sets those bits risks failing layer extraction the same way
      # ProtectKernelTunables/ProtectHostname just broke sysctls/sethostname above — pulled out
      # before hitting that as a third live outage rather than after.
      LockPersonality = true;
      RestrictRealtime = true;

    # Options that give the unit its own mount namespace. Not for rootless: the user's podman pause
    # process, which every later podman call for that user joins, is spawned in the first unit's
    # mount namespace but outlives it in user@<uid>.service, so that unit's sandbox becomes every
    # container's host view until the pause process dies. Rootless isolation comes from the
    # unprivileged user and its user namespace instead. Each of these broke rootless starts:
    # - PrivateTmp: the unit's private /tmp and /var/tmp are deleted when it stops, so every later
    #   `podman load` fails with `mkdir /var/tmp/container_images_*: no such file or directory`
    # - ProtectKernelLogs: overmounts /proc/kmsg, and the kernel refuses a fresh procfs in a user
    #   namespace while any of /proc is hidden (`crun: mount proc to proc: Operation not permitted`)
    # - ProtectHome: also hides /run/user, which holds the user's podman runtime state
    } // lib.optionalAttrs (!rootless) {
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectHome = true;
      PrivateTmp = true;
      # "full" (not "strict") — read-only /usr, /boot, /etc, but leaves /var and /run writable.
      # "strict" would also lock down /var, breaking podman's own state dir
      # (/var/lib/containers) and every service's /var/lib/<name> data dir.
      ProtectSystem = "full";
    };
  };
}
