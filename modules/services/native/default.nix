# Options for services that are installed directly on either a physical machine or a virtual machine
# as opposed to a container of some kind.
#---------------------------------------------------------------------------------------------------
{ ... }:
{
  imports = [
    ./adguardhome
    ./alerts.nix
    ./caddy
    ./collabora
    ./crowdsec.nix
    ./firefight
    ./header-logger
    ./immich
    ./immich-public-proxy
    ./jellyfin.nix
    ./mcp-proxy
    ./keyd
    ./minecraft
    ./mullvad
    ./nextcloud
    ./nfs.nix
    ./nix-cache
    ./smartd.nix
    ./smb.nix
    ./sshd.nix
    ./systemd.nix
    ./vaultwarden.nix
  ];
}
