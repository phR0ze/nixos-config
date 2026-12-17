# Newt configuration
# - https://github.com/fosrl/newt
# - https://docs.pangolin.net/manage/sites/understanding-sites
#
# ### Description
# Newt is Pangolin's site connector: a user-space WireGuard client (netstack, no TUN device, no
# NET_ADMIN) that dials out to a Pangolin VPS and proxies traffic to the Resources defined for this
# site in the dashboard. VPS-side setup: tech-docs `networking/reverse_tunnel/pangolin/README.md`.
#
# ### Instances
# Each Pangolin server this host joins is a named entry in `instances` with its own container
# (`newt-<instance>`), podman network, egress rule and secret. Tag, user, hardening and log level are
# shared. Every instance in `args.enc.yaml` runs once the module is enabled; set `enable = false` on
# one to drop just that connection:
# ```nix
#   services.oci.newt = {
#     enable = true; user.uid = 2005; tag = "1.16.0";
#     instances.b.enable = false;   # optional
#   };
# ```
# ```yaml
# host:
#   services:
#     oci:
#       newt:
#         instances:
#           a: { id: ..., subnet: 10.89.120.0/24, ip: 10.89.120.2, pangolin: { domain: ..., ip: ... } }
# ```
# Keep instance names to 3 characters or fewer so `podman-newt-<instance>` fits the kernel's
# 15-character bridge name limit (an assertion catches collisions).
#
# ### Deployment Details
# - Outbound only (HTTPS/WebSocket to Pangolin, UDP to Gerbil): no published ports or firewall rules.
# - Runs non-root with `--cap-drop=ALL` and a read-only rootfs.
# - `pangolin.domain`/`id`/`ip` come from `host.services.oci.newt.instances.<instance>.*` in
#   `args.enc.yaml` (`pangolin.url` defaults to `https://pangolin.<domain>`); the secret is `newt/<instance>/clientSecret` in the host's secrets. Get them
#   from the dashboard: Network > Sites > + Add Site > Newt Site.
# - Status: `sudo systemctl status podman-newt-<instance>`
# - Health: Newt keeps HEALTH_FILE while its tunnel is up, shown in `sudo podman ps` STATUS. Report
#   only; Newt reconnects on its own.
# - The SSH daemon (DISABLE_SSH) is off. Client tunnels (DISABLE_CLIENTS) are on unless
#   `allowClients = false`, see "Private resources".
#
# ### Exposing services
# Newt only reaches Caddy (a native host service) through its network gateway, pinned as
# `host.containers.internal`. To expose a Caddy-fronted app, create an HTTP Resource with:
# - Target: `https`, `host.containers.internal`, port `443`.
# - TLS Server Name and Host header set to the resource's own public name. Names stay the same end
#   to end, so Caddy must serve that subdomain on the Pangolin server's zone (the app's
#   `whichDomains`, with the zone in `host.network.domains`). The TLS Server Name is required:
#   without it Pangolin's Traefik connects without SNI (fosrl/pangolin#207), and Caddy aborts any
#   handshake without a name it has a cert for (`tls: internal error`), `default_sni` or not.
# Blueprints (below) set all of this up.
# Each instance's container `ip` is added to Caddy's `trustedProxies` (modules/default.nix), so
# backends see real client IPs from `X-Forwarded-For`, and to its `restrictedSources` with the
# names of the instance's enabled port-443 `pangolin.resources`: Caddy aborts any other hostname
# from that IP, so a dashboard-made resource (or a client asking for another name) gets nothing.
#
# ### Private resources
# `allowClients` lets Pangolin clients (CLI/desktop) reach this site's private (ZTNA) resources,
# always relayed through Gerbil (udp/21820), never directly. Egress containment still applies: target
# `host.containers.internal:443`, not the host's LAN IP. `Host`-mode resources keep the client's
# SNI/Host, so Caddy routes them like a LAN client. In-tunnel DNS uses aardvark-dns on the gateway.
#
# ### Blueprints (declarative resources)
# An instance's `pangolin.resources` are rendered into a Pangolin blueprint that Newt sends to its
# server (`BLUEPRINT_FILE`). Pangolin then creates or updates each resource, keyed by its attr name
# (the resource's stable niceId), on this site. Newt resends on every fresh connect, and Pangolin
# logs each one as a new entry under Management > Blueprints, so a pre-start gate sets
# BLUEPRINT_FILE only on the first start after the blueprint's content changes (its hash is kept in
# `/var/lib/newt/newt-<instance>-blueprint.sha256`). So dashboard edits now last until the
# blueprint next changes. To resend unchanged, e.g. after creating a missing role:
# `sudo rm /var/lib/newt/newt-<instance>-blueprint.sha256; sudo systemctl restart podman-newt-<instance>`.
# Resources live in `args.enc.yaml` with the rest of that server's settings:
# ```yaml
#           b:
#             pangolin:
#               domain: <pangolin base domain>
#               ip: ...
#               defaultRoles: [ "Member" ]
#               resources:
#                 vault: { healthCheck: { path: /alive } } # public only, default roles
#                 vault-vpn: { public: false, private: true }
#                 adguard: { private: true, roles: [ "Admins" ] }  # public + private
#                 photos: { sso: false }                   # public, no Pangolin login
#                 ssh: { public: false, private: true, port: 22 }  # host sshd, not Caddy
#                 mcp: { allowAnthropic: true }            # SSO, except claude.ai connectors
# ```
# Every resource is named `<subdomain>.<pangolin.domain>` end to end - Caddy must serve that
# subdomain on `pangolin.domain` (asserted; see the app's `whichDomains` and `host.network.domains`).
# - Public (`public`, on by default): an HTTPS resource behind Platform SSO, proxied to Caddy on the
#   gateway (`https://host.containers.internal:443`) with the SNI and Host header set to that same
#   name. `sso = false` drops the SSO gate entirely, for apps that do their own access control
#   (immich-public-proxy, whose share links carry their own key and optional password).
# - Anthropic bypass (`allowAnthropic`): adds one `allow`/`cidr` rule per range in `anthropicCidrs`
#   (from `host.network.allow.anthropic`), Anthropic's outbound ranges for claude.ai connector and
#   MCP calls, which skip Pangolin's auth. The Pangolin VPS must list the same ranges in its own
#   `host.network.allow.anthropic` (`trust = "geoblock"`) to let them past its geo/datacenter block.
#   Everyone else matches no rule and still gets SSO, so it requires `sso = true`. The ranges are
#   shared by every Anthropic customer, so the app must still check its own credential (e.g. a
#   connector's static `Authorization` header). Resources without it send no `rules` key at all,
#   leaving their blueprint hash and any dashboard rules untouched. After the first apply, check
#   the resource's Rules tab shows rules enabled (the blueprint docs don't say a flag is needed).
# - Health check (`healthCheck`, on by default for public resources): Newt GETs
#   `healthCheck.path` (default `/`) on Caddy every 30s with the Host header set to the resource's
#   name, and reports it to Pangolin: healthy on any 2xx after redirects, unhealthy after 3 misses
#   in a row. Point the path at the app's own health endpoint where it has one (Vaultwarden
#   `/alive`, Nextcloud `/status.php`, Immich `/api/server/ping`, immich-public-proxy
#   `/share/healthcheck`, Jellyfin `/health`). `healthCheck.enable = false` leaves it `unknown`.
#   Blueprints can't set the probe's TLS server name (only the dashboard can), and Newt sends the
#   probe's hostname as SNI - `host.containers.internal` has no cert, so Caddy aborts the handshake
#   (`tls: internal error`). The probe targets the resource's own name instead, pinned to the
#   gateway with `--add-host`, so SNI selects the zone's wildcard cert. Pangolin pulls unhealthy
#   targets out of Traefik (503), so a broken probe takes the resource down, not just its badge.
# - Private (`private`): a Host-mode resource keyed `<key>` too, with `host.containers.internal`
#   (Newt's gateway) as its destination, tcp/`port` only (443, Caddy, by default), no UDP or ICMP,
#   aliased to that name. The client's SNI reaches Caddy unchanged.
# - Non-Caddy (`port` other than 443): a private-only resource to another host service on the
#   gateway, e.g. `port = 22` for sshd. No Caddy zone needed; the port joins the egress rule. The
#   service sees connections from the instance's container `ip`, and its host firewall rule must
#   accept them on the podman bridge (a plain allowedTCPPorts entry does).
# - Roles are `roles` or else `pangolin.defaultRoles`, matched by exact name within the site's
#   org (roles are per org). Create them in the dashboard first: a new public resource with an
#   unknown role fails the whole blueprint ("Role not found", ee-1.24.0), while existing public
#   and private resources silently create it as a new empty role, so a typo can go unnoticed.
#   `users` are usernames or emails, and an unknown one fails the whole blueprint.
# - Failures are only logged by Newt: `journalctl -u podman-newt-<instance> | rg -i blueprint`
#   ("Blueprint application failed: ..."). Success is logged at DEBUG only.
# - Removing a resource from `pangolin.resources` does **not** delete it from Pangolin (ee-1.24.0 never
#   deletes resources from a blueprint). Delete it in the dashboard, or set `enabled = false`.
# - Migrating a dashboard-made resource: its random niceId won't match the key, and its domain
#   clashes with the new one, so delete it in the dashboard right before deploying.
#
# ### Egress containment
# The Pangolin server chooses Newt's targets, so unrestricted it could reach any LAN host or use this
# homelab as a relay. Each instance's default-deny `newt-<instance>-egress` nftables table allows only:
# - gateway tcp/443 (Caddy) and udp/53 (aardvark-dns), plus the `port` of each non-Caddy private
#   resource (e.g. tcp/22)
# - `pangolin.ip` tcp/443 (API/websocket) and udp/51820,21820 (Gerbil WireGuard/relay)
# Everything else is rejected so blocked dials fail fast. Notes:
# - `pangolin.ip` is pinned rather than resolved, so DNS changes or server-pushed endpoints can't
#   widen it. Update it if the VPS IP changes.
# - The endpoint hostname is pinned to `pangolin.ip` via `--add-host`, so name and rule always agree.
#   Via DNS it either fails to resolve or hits AdGuard's `*.<domain>` wildcard and lands on local
#   Caddy (hosts/vm-homelab -> hosts/vm-vps1, 2026-10-06). TLS still validates against the name.
# - Hooks prerouting at mangle priority, before netavark's DNAT, so it judges the address Newt
#   actually dialed.
# - Debug: add `meta nftrace set 1` to the egress chain, then `sudo nft monitor trace`.
# --------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.services.oci.newt;
  image = "docker.io/fosrl/newt";
  caddy = config.services.native.caddy;

  # Only enabled instances get a container, network, secret and egress rule
  enabled = lib.filterAttrs (_: inst: inst.enable) cfg.instances;

  # Container, network, unit and secret-template name for an instance e.g. "newt-a"
  contName = name: "${cfg.name}-${name}";

  # Netavark gives a `--subnet` network the first host address as its gateway (see createContNetwork)
  gatewayOf = inst: f.hostInSubnet (toString inst.subnet) 1;

  # Bare hostname of `pangolin.url` (scheme, path and port stripped), pinned to `pangolin.ip`
  pangolinHostOf = inst: builtins.head (lib.splitString ":"
    (builtins.head (lib.splitString "/" (lib.last (lib.splitString "://" inst.pangolin.url)))));

  # Bridge names of the enabled instances that collide after f.contBridge's 15-character cut
  bridges = map (name: f.contBridge (contName name)) (lib.attrNames enabled);
  duplicateBridges = lib.unique (lib.filter (b: lib.count (x: x == b) bridges > 1) bridges);

  # Caddy zones a subdomain is served on
  caddyZonesOf = sub: map (zone: zone.name)
    (lib.filter (zone: lib.any (p: p.subdomain == sub) zone.proxies) (lib.attrValues caddy.domains));

  # One Pangolin resource, keyed by its blueprint niceId. See "Blueprints" above.
  resourceOpts = { name, ... }: {
    options = {
      name = lib.mkOption {
        description = "Display name in the Pangolin dashboard";
        type = types.str;
        default = name;
      };

      subdomain = lib.mkOption {
        description = ''
          The resource's name `<subdomain>.<pangolin.domain>`, used end to end: public `full-domain`,
          SNI and Host header to Caddy, and private alias (the only use for a non-Caddy `port`)
        '';
        type = types.str;
        default = name;
      };

      public = lib.mkOption {
        description = "Create the public HTTPS resource";
        type = types.bool;
        default = true;
      };

      private = lib.mkOption {
        description = "Create the private Host-mode resource, keyed `<key>` like the public one";
        type = types.bool;
        default = false;
      };

      port = lib.mkOption {
        description = ''
          Host TCP port the resource targets on Newt's gateway. 443 is Caddy; any other port is a
          non-Caddy host service (e.g. 22 for sshd), allowed only as a private resource, and added
          to the instance's egress rule.
        '';
        type = types.port;
        default = 443;
      };

      roles = lib.mkOption {
        description = "Roles granted access; null uses `pangolin.defaultRoles`";
        type = types.nullOr (types.listOf types.str);
        default = null;
      };

      users = lib.mkOption {
        description = "Users (username or email) granted access individually";
        type = types.listOf types.str;
        default = [ ];
      };

      sso = lib.mkOption {
        description = ''
          Put the public resource behind Platform SSO. `false` makes it reachable by anyone, so only
          for apps that do their own access control (e.g. immich-public-proxy's per-link keys).
        '';
        type = types.bool;
        default = true;
      };

      allowAnthropic = lib.mkOption {
        description = ''
          Let Anthropic's connector ranges (`anthropicCidrs`) past Pangolin's auth with `allow`
          rules, so a claude.ai custom connector can reach the public resource while everyone else
          still gets SSO. Requires `sso`; the app must check its own credential too (see
          "Blueprints").
        '';
        type = types.bool;
        default = false;
      };

      enabled = lib.mkOption {
        description = "Pangolin's own enable toggle - turns the resource off without deleting it";
        type = types.bool;
        default = true;
      };

      healthCheck = {
        enable = lib.mkOption {
          description = ''
            Have Newt probe the public resource's target and report healthy or unhealthy to
            Pangolin (see "Blueprints"). Off leaves its health `unknown`.
          '';
          type = types.bool;
          default = true;
        };

        path = lib.mkOption {
          description = "Path probed on Caddy; any 2xx after redirects is healthy";
          type = types.str;
          default = "/";
          example = "/alive";
        };
      };
    };
  };

  # One site connection to one Pangolin server
  instanceOpts = { name, config, ... }: {
    options = {
      enable = lib.mkOption {
        description = "Run Newt site connection '${name}'";
        type = types.bool;
        default = true;
      };

      id = lib.mkOption {
        description = ''
          Newt Site ID issued by Pangolin. From `host.services.oci.newt.instances.${name}.id`.
        '';
        type = types.str;
        default = "";
      };

      ip = lib.mkOption {
        description = "Fixed IP address (within `subnet`) for this instance's container";
        type = types.nullOr types.str;
        default = null;
      };

      subnet = lib.mkOption {
        description = "Fixed /24 CIDR (e.g. `10.89.120.0/24`) for this instance's isolated podman network";
        type = types.nullOr types.str;
        default = null;
      };

      # The one Pangolin server this site connects to
      pangolin = {
        ip = lib.mkOption {
          description = ''
            Pangolin server IPv4: the only external destination egress allows, and what
            `pangolin.url`'s hostname is pinned to in the container. The VPS public IP, or its LAN
            IP for a test server like hosts/vm-vps1. From
            `host.services.oci.newt.instances.${name}.pangolin.ip`.
          '';
          type = types.nullOr types.str;
          default = null;
          example = "203.1.138.10";
        };

        domain = lib.mkOption {
          description = ''
            Base domain of the Pangolin server: names this instance's `resources` and gives
            `pangolin.url` its default. From `host.services.oci.newt.instances.${name}.pangolin.domain`.
          '';
          type = types.str;
          default = "";
          example = "example.org";
        };

        url = lib.mkOption {
          description = ''
            Pangolin server base URL (the dashboard's "Endpoint"), passed as PANGOLIN_ENDPOINT.
            Defaults to `https://pangolin.<pangolin.domain>`, matching services.oci.pangolin's
            `dashboardDomain` default. Set it from
            `host.services.oci.newt.instances.${name}.pangolin.url` only for a dashboard elsewhere.
          '';
          type = types.str;
          # Empty without a domain, so the assertion below names what's missing
          default = lib.optionalString (config.pangolin.domain != "") "https://pangolin.${config.pangolin.domain}";
          defaultText = lib.literalExpression ''"https://pangolin.''${pangolin.domain}"'';
          example = "https://pangolin.example.com";
        };

        defaultRoles = lib.mkOption {
          description = "Roles granted access to each of `pangolin.resources` that doesn't set its own `roles`";
          type = types.listOf types.str;
          default = [ ];
        };

        resources = lib.mkOption {
          description = ''
            Pangolin resources this site serves, applied as a blueprint (see "Blueprints"). From
            `host.services.oci.newt.instances.${name}.pangolin.resources`.
          '';
          type = types.attrsOf (types.submodule resourceOpts);
          default = { };
        };
      };
    };
  };

  # Everything one enabled instance deploys
  mkInstance = name: inst: let
    cont = contName name;
    gateway = gatewayOf inst;
    secretKey = "newt/${name}/clientSecret";

    # See "Blueprints" above
    publicRes = lib.filterAttrs (_: res: res.public) inst.pangolin.resources;
    privateRes = lib.filterAttrs (_: res: res.private) inst.pangolin.resources;
    caddyRes = lib.filterAttrs (_: res: res.port == 443) inst.pangolin.resources;
    # Non-Caddy host ports the private resources reach, each opened in the egress rule
    extraPorts = lib.unique (lib.filter (p: p != 443) (lib.mapAttrsToList (_: res: res.port) privateRes));
    rolesOf = res: if res.roles == null then inst.pangolin.defaultRoles else res.roles;
    pangolinName = res: "${res.subdomain}.${inst.pangolin.domain}";
    # Probes Caddy the way the target reaches it, see "Blueprints" above. `method` is set because
    # Pangolin sends Newt no HTTP check without one.
    healthcheckOf = res: {
      hostname = pangolinName res;  # Pinned to the gateway below, see "Health check" above
      port = 443;
      scheme = "https";
      method = "GET";
      inherit (res.healthCheck) path;
      headers = [ { name = "Host"; value = pangolinName res; } ];
      "unhealthy-threshold" = 3;  # One slow reply doesn't flag it
    };
    blueprint = (pkgs.formats.yaml { }).generate "${cont}-blueprint.yaml" blueprintData;
    # Content identity, computed at eval time (no IFD) - see "Blueprints" above
    blueprintHash = builtins.hashString "sha256" (builtins.toJSON blueprintData);
    stamp = "/var/lib/${cfg.user.name}/${cont}-blueprint.sha256";
    blueprintEnv = "/var/lib/${cfg.user.name}/${cont}-blueprint.env";
    # Runs as root before `podman run` reads `blueprintEnv`. Pure bash, no PATH needed.
    blueprintGate = pkgs.writeShellScript "${cont}-blueprint-gate" ''
      set -eu
      if [ -f ${stamp} ] && [ "$(< ${stamp})" = "${blueprintHash}" ]; then
        echo "Blueprint unchanged since last sent, not resending"
        : > ${blueprintEnv}
      else
        echo "Blueprint changed, sending it on this connect"
        echo "BLUEPRINT_FILE=/etc/newt/blueprint.yaml" > ${blueprintEnv}
        echo "${blueprintHash}" > ${stamp}
      fi
    '';
    blueprintData = {
      # `site`/`sites` omitted: Pangolin assigns everything to the site applying the blueprint
      "public-resources" = lib.mapAttrs (_: res: {
        inherit (res) name enabled;
        mode = "http";
        "full-domain" = pangolinName res;
        # The same name to Caddy, which serves it on this zone (asserted below)
        "host-header" = pangolinName res;
        "tls-server-name" = pangolinName res;
        auth = { "sso-enabled" = res.sso; }
          // lib.optionalAttrs res.sso { "sso-roles" = rolesOf res; "sso-users" = res.users; };
        # Without `healthcheck` Pangolin turns the target's check off
        targets = [ ({ hostname = "host.containers.internal"; port = 443; method = "https"; }
          // lib.optionalAttrs res.healthCheck.enable { healthcheck = healthcheckOf res; }) ];
      } // lib.optionalAttrs res.allowAnthropic {
        # Omitted otherwise, so existing resources' blueprints and dashboard rules don't change
        rules = map (cidr: { action = "allow"; match = "cidr"; value = cidr; }) cfg.anthropicCidrs;
      }) publicRes;
      # Keyed the same as a public one: Pangolin keeps the two in separate tables
      "private-resources" = lib.mapAttrs (_: res: {
        inherit (res) name enabled users;
        mode = "host";
        # Same name the public targets use; Newt resolves it through its `--add-host` pin to the
        # gateway, the one address the egress rule allows. A hostname destination needs `alias`.
        destination = "host.containers.internal";
        alias = pangolinName res;
        "tcp-ports" = toString res.port;
        "udp-ports" = "";       # Empty is none, unset would be all
        "disable-icmp" = true;
        roles = rolesOf res;
      }) privateRes;
    };
  in {
    assertions = f.ociAsserts (cfg // { name = cont; inherit (inst) subnet ip; }) ++ [
      { assertion = inst.pangolin.url != "";
        message = "services.oci.newt.instances.${name} requires 'pangolin.domain' (or an explicit 'pangolin.url') set (host.services.oci.newt.instances.${name}.pangolin.*) — the dashboard URL defaults to https://pangolin.<domain>"; }
      { assertion = inst.id != "";
        message = "services.oci.newt.instances.${name} requires 'id' set (host.services.oci.newt.instances.${name}.id) — from the Pangolin Site's Newt credentials"; }
      { assertion = lib.hasSuffix ".0/24" (toString inst.subnet);
        message = "services.oci.newt.instances.${name} requires a /24 'subnet' ending in .0 — its egress rule derives the gateway from it"; }
      # Literal IPv4 only: nft would resolve a hostname once at load and silently pin it
      { assertion = inst.pangolin.ip != null
          && builtins.match "[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}" inst.pangolin.ip != null;
        message = "services.oci.newt.instances.${name} requires 'pangolin.ip' set to an IPv4 address (host.services.oci.newt.instances.${name}.pangolin.ip) — the Pangolin server, the only destination its egress rule allows"; }
    ] ++ lib.optionals (inst.pangolin.resources != { }) [
      { assertion = inst.pangolin.domain != "";
        message = "services.oci.newt.instances.${name} has 'pangolin.resources' but no 'pangolin.domain' (host.services.oci.newt.instances.${name}.pangolin.domain) — the Pangolin server's base domain they're named under"; }
    ] ++ lib.optionals (caddyRes != { }) [
      # Port-443 resources target this host's Caddy
      { assertion = caddy.enable;
        message = "services.oci.newt.instances.${name} has port-443 'pangolin.resources' but services.native.caddy isn't enabled — they target this host's Caddy"; }
    ] ++ lib.optionals (privateRes != { }) [
      { assertion = cfg.allowClients;
        message = "services.oci.newt.instances.${name} has private resources but 'allowClients' is off, so no client could reach them"; }
    ] ++ lib.concatLists (lib.mapAttrsToList (key: res: let id = "services.oci.newt.instances.${name}.pangolin.resources.${key}"; in [
      { assertion = builtins.match "[a-z0-9]([a-z0-9-]*[a-z0-9])?" key != null;
        message = "${id}: the key is the resource's Pangolin niceId, so only lowercase letters, digits and inner hyphens"; }
      { assertion = res.public || res.private;
        message = "${id} sets neither 'public' nor 'private', so it would create nothing"; }
      # Roles and users only grant access through SSO, or to the private resource
      { assertion = res.sso || res.private || (res.roles == null && res.users == [ ]);
        message = "${id} has 'sso = false', so its 'roles'/'users' would grant nothing - remove them"; }
      # The allow rules only mean something in front of an SSO gate
      { assertion = res.allowAnthropic -> (res.public && res.sso);
        message = "${id} sets 'allowAnthropic', which only bypasses SSO on a public resource - it needs 'public' and 'sso' left on"; }
      { assertion = res.allowAnthropic -> cfg.anthropicCidrs != [ ];
        message = "${id} sets 'allowAnthropic' but 'anthropicCidrs' is empty - set host.network.allow.anthropic.cidrs in this host's args"; }
      # Public resources are HTTPS to Caddy; raw TCP is private only
      { assertion = res.port == 443 || !res.public;
        message = "${id} targets port ${toString res.port}, which isn't Caddy, so it can only be private - set 'public = false'"; }
    ] ++ lib.optionals (res.port == 443 && caddy.enable && inst.pangolin.domain != "") [
      # The name is the same end to end, so Caddy needs that name and its certificate
      { assertion = lib.elem inst.pangolin.domain (caddyZonesOf res.subdomain);
        message = "${id}: Caddy doesn't serve '${res.subdomain}' on the instance's pangolin.domain — list that zone in host.network.domains and set the app's whichDomains = \"all\" (or name a subdomain Caddy serves there)"; }
    ]) inst.pangolin.resources);

    # Env file rendered at activation (/run/secrets/rendered/newt-<instance>), keeping the secret
    # out of the store and unit command line. Still visible to root via `podman inspect`.
    secret.templates."${cont}" = {
      filemode = "0400";
      content = ''
        PANGOLIN_ENDPOINT=${inst.pangolin.url}
        NEWT_ID=${inst.id}
        NEWT_SECRET=${config.secret.ref.${secretKey}}
        LOG_LEVEL=${cfg.logLevel}
      '';
      secrets.${secretKey}.sopsFile = cfg.sopsFile;
      # Env is read at start, so restart to pick up a rotated secret
      restartUnits = [ "podman-${cont}.service" ];
    };

    # Generate the "podman-newt-<instance>" service unit (cfg.port is unused, no ports published)
    virtualisation.oci-containers.containers."${cont}" = {
      image = "${image}:${cfg.tag}";
      autoStart = true;
      hostname = cont;
      user = "${toString cfg.user.uid}:${toString cfg.user.gid}";
      networks = [ (f.contNetwork cont cont) ];  # Isolated network, named veth
      environment = {
        # Must be on the writable /tmp tmpfs, and directly in /tmp: Newt never creates parent dirs
        CONFIG_FILE = "/tmp/newt-config.json";
        # Limit what the Pangolin server can open, see notes above
        DISABLE_CLIENTS = lib.boolToString (!cfg.allowClients);
        DISABLE_SSH = "true";
        # NO_CLOUD is deliberately unset: Pangolin EE then sends no exit nodes, even a self-hosted
        # Gerbil, so the tunnel never comes up (ee-1.21.1). Egress already blocks cloud failover.
        # Present only while the tunnel is up, read by the healthcheck below
        HEALTH_FILE = "/tmp/newt-healthy";
      } // lib.optionalAttrs cfg.allowClients {
        DNS = gateway;   # In-tunnel DNS via aardvark-dns - the only resolver egress allows
      };
      # BLUEPRINT_FILE comes from `blueprintEnv`, set only when the blueprint changed
      environmentFiles = [ config.secret.templates."${cont}".path ]
        ++ lib.optionals (inst.pangolin.resources != { }) [ blueprintEnv ];
      volumes = [
        "/etc/localtime:/etc/localtime:ro"
      ] ++ lib.optionals (inst.pangolin.resources != { }) [
        # A changed blueprint is a new store path, so the unit changes and Newt restarts to send it
        "${blueprint}:/etc/newt/blueprint.yaml:ro"
      ];
      extraOptions = [
        "--add-host=host.containers.internal:${gateway}"  # Caddy via the gateway
      ] ++ lib.mapAttrsToList (_: res: "--add-host=${pangolinName res}:${gateway}") # Health probes' SNI
        (lib.filterAttrs (_: res: res.healthCheck.enable) publicRes) ++ [
        "--add-host=${pangolinHostOf inst}:${toString inst.pangolin.ip}" # Endpoint pinned to the egress rule's IP
        "--ip=${inst.ip}"
        # Report-only tunnel health (default --health-on-failure=none)
        ''--health-cmd=["CMD","test","-f","/tmp/newt-healthy"]''
        "--health-interval=30s"
        "--health-start-period=60s"
      ] ++ f.contHardening { inherit cfg; };
    };

    # No firewall rule needed: outbound only, and podman.nix's `iifname "podman*"` rule already
    # allows aardvark-dns on the gateway

    # See "Egress containment" above
    networking.nftables.tables."${cont}-egress" = {
      family = "inet";
      content = ''
        chain prerouting {
          type filter hook prerouting priority mangle; policy accept;
          iifname "${f.contBridge cont}" jump egress
        }

        chain egress {
          meta nfproto != ipv4 drop
          ct state established,related accept

          # Caddy and aardvark-dns on the bridge gateway
          ip daddr ${gateway} tcp dport 443 accept
          ip daddr ${gateway} udp dport 53 accept
          ${lib.optionalString (extraPorts != [ ]) ''
          # Non-Caddy host services of private resources (e.g. sshd)
          ip daddr ${gateway} tcp dport { ${lib.concatMapStringsSep ", " toString extraPorts} } accept
          ''}

          # Pangolin: API/websocket and Gerbil's WireGuard/relay ports
          ip daddr ${toString inst.pangolin.ip} tcp dport 443 accept
          ip daddr ${toString inst.pangolin.ip} udp dport { 51820, 21820 } accept

          # Reject everything else so dials fail fast (e.g. Newt's unconditional startup update
          # check to api.fossorial.io would otherwise stall 10s)
          meta l4proto tcp reject with tcp reset
          reject with icmpx admin-prohibited
        }
      '';
    };

    # Create podman network and extend service to use it
    systemd.services."podman-network-${cont}" = f.createContNetwork { name = cont; subnet = inst.subnet; };
    # Instances share one user, so only /var/lib/<user> exists, not /var/lib/<container> (CHDIR)
    systemd.services."podman-${cont}" = lib.recursiveUpdate (f.extendContService { name = cont; }) {
      serviceConfig = {
        WorkingDirectory = "/var/lib/${cfg.user.name}";
      } // lib.optionalAttrs (inst.pangolin.resources != { }) {
        # Merged with oci-containers' own pre-start; see "Blueprints" above
        ExecStartPre = [ "${blueprintGate}" ];
      };
    };
  };

  # Every enabled instance's config, and the merge of one option path across all of them
  perInstance = lib.mapAttrsToList mkInstance enabled;
  collect = path: lib.mkMerge (map (lib.getAttrFromPath path) perInstance);

in
{
  # User-space and stateless, so fully hardened by default. `subnet`/`ip` are per instance, and
  # `caddy`/`subdomain`/`domains`/`whichDomains` don't apply to an outbound-only connector.
  options.services.oci.newt = (removeAttrs (import ../../types/service.nix {
    inherit lib;
    defaults = {
      name = "newt";
      capDropAll = true;
      noNewPrivileges = true;
      readOnlyRootfs = true;
    };
  }) [ "subnet" "ip" "caddy" "subdomain" "domains" "whichDomains" ]) // {
    instances = lib.mkOption {
      description = ''
        Pangolin site connections, one container each, keyed by a name of 3 characters or fewer.
        From `host.services.oci.newt.instances.<instance>.*`.
      '';
      type = types.attrsOf (types.submodule instanceOpts);
      default = { };
    };

    allowClients = lib.mkOption {
      description = ''
        Let Pangolin clients reach this site's private resources (clears DISABLE_CLIENTS).
        Set false for public resources only.
      '';
      type = types.bool;
      default = true;
    };

    anthropicCidrs = lib.mkOption {
      description = ''
        Anthropic's outbound ranges, allowed past Pangolin's auth on resources with
        `allowAnthropic` (see "Blueprints"). From `host.network.allow.anthropic.cidrs`.
      '';
      type = types.listOf types.str;
      default = [ ];
      example = [ "160.79.104.0/21" "153.61.208.0/20" ];
    };

    logLevel = lib.mkOption {
      type = types.enum [ "DEBUG" "INFO" "WARN" "ERROR" ];
      default = "INFO";
      description = "Newt log verbosity, shared by every instance.";
    };
  };

  # Merged per option path: a top-level `mkMerge` over `instances` would infinitely recurse
  config = lib.mkIf (cfg.enable && enabled != { }) {
    # Have services.native.alerts check this image for new upstream releases
    services.native.alerts.imageUpdates.images.${cfg.name} = { tag = cfg.tag; repo = "fosrl/newt"; inherit image; };

    assertions = [
      { assertion = cfg.sopsFile != null;
        message = "services.oci.newt requires 'sopsFile' — normally forwarded from 'host.sopsFile'"; }
      { assertion = config.networking.nftables.enable;
        message = "services.oci.newt requires networking.nftables.enable — its egress containment is nftables-only"; }
      { assertion = duplicateBridges == [ ];
        message = "services.oci.newt: instances share a bridge name after f.contBridge's 15-character truncation: ${lib.concatStringsSep ", " duplicateBridges} — shorten the instance names"; }
    ] ++ lib.concatMap (x: x.assertions) perInstance;

    virtualization.podman.enable = true;
    users.users.${cfg.user.name} = f.createUser cfg.user;
    users.groups.${cfg.user.group} = f.createGroup cfg.user;

    secret.templates = collect [ "secret" "templates" ];
    virtualisation.oci-containers.containers = collect [ "virtualisation" "oci-containers" "containers" ];
    networking.nftables.tables = collect [ "networking" "nftables" "tables" ];
    systemd.services = collect [ "systemd" "services" ];
  };
}
