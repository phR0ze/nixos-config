# Declares the caddy proxy options type for reusability
#
# Lets an app module declare its own Caddy reverse-proxy config (e.g. `services.native.vaultwarden.caddy`)
# instead of listing it separately under `services.native.caddy.domains.<zone>.proxies` in the machine's
# configuration.nix.
#---------------------------------------------------------------------------------------------------
{ lib, ... }: with lib.types;
{
  options = {
    subdomain = lib.mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Subdomain this proxy is reachable at on its zone's hostname-routed wildcard block:
        `<subdomain>.<zone>`. Leave `null` to skip hostname-based routing, in which case this entry
        does nothing.
      '';
    };

    host = lib.mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = ''
        Backend host this proxy forwards to. Defaults to `127.0.0.1` for a service running on the
        same host as Caddy; set to another host's LAN IP (or resolvable hostname) to front a service
        running elsewhere on the network.
      '';
    };

    port = lib.mkOption {
      type = types.port;
      description = "Backend port on `host` this proxy forwards to.";
    };

    noStore = lib.mkOption {
      type = types.bool;
      default = false;
      description = ''
        Send `Cache-Control: no-store` on every response so browsers never keep a copy. For backends
        that serve static assets with a fixed `Last-Modified` (e.g. 1980 from a reproducible image
        build) and no `ETag`, which browsers otherwise heuristically cache for years and which
        `no-cache` revalidation can't fix, since `If-Modified-Since` always answers 304.
      '';
    };

    forwardClientIp = lib.mkOption {
      type = types.bool;
      default = false;
      description = ''
        Send the backend an `X-Forwarded-For` holding only the client IP Caddy resolved through
        `trustedProxies`, instead of the chain with the last hop (e.g. Newt) appended. For backends
        that key on the last address, such as OneUp's `TRUST_PROXY` rate limits, which would
        otherwise see every Pangolin client as Newt.
      '';
    };

    tokenSecretRef = lib.mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "mcp-proxy/token";
      description = ''
        Key within Caddy's `sopsFile` holding a bare token every request must carry as
        `X-Auth-Token: <token>`; anything else gets 401 from Caddy itself. The header is stripped
        before the backend. For backends with no auth of their own, e.g. mcp-proxy fronted for a
        claude.ai custom connector's static request header.
      '';
    };

    tlsSkipVerify = lib.mkOption {
      type = types.bool;
      default = false;
      description = ''
        Speak HTTPS to the backend without verifying its certificate, for LAN appliances that only
        serve a self-signed one (e.g. Synology DSM on 5001). The hop stays encrypted but isn't
        authenticated, so only use it for backends on a trusted network.
      '';
    };
  };
}
