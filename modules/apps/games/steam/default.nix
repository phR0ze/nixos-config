# Steam options
#
# ### Details
# - options nixos/modules/programs/steam.nix
#
# ### Remote Play
# Streams games from a host with a GPU to a client on the LAN. The host runs and encodes the game;
# the client only decodes video and sends input, so it doesn't need a discrete GPU.
#   Host:   apps.games.steam.remotePlay.server.enable = true;
#   Client: apps.games.steam.remotePlay.client.enable = true;
# Both machines log into the same Steam account. The host must stay logged into a desktop session
# with Steam running. On the client, pick the game in the library and choose Stream.
#
# ### References
# - https://store.steampowered.com/remoteplay
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, f, ... }: with lib.types;
let
  cfg = config.apps.games.steam;
  package = config.programs.steam.package;
in
{
  options = {
    apps.games.steam = {
      enable = lib.mkEnableOption "Install steam";

      remotePlay = {
        server.enable = lib.mkEnableOption "Steam Remote Play host that streams games to clients";
        client.enable = lib.mkEnableOption "Steam Remote Play client that streams games from a host";
      };
    };
  };

  config = lib.mkIf (cfg.enable) (lib.mkMerge [
    {
      programs.steam.enable = true;

      # Set the correct category for steam
      system.xdg.menu.itemOverrides = [
        {
          categories = "Games";
          source = "${package}/share/applications/steam.desktop";
        }
      ];
    }

    # Opens UDP 27036 for discovery, TCP 27036 and UDP 27031-27035 for streaming
    (lib.mkIf cfg.remotePlay.server.enable {
      programs.steam.remotePlay.openFirewall = true;
    })

    # The host broadcasts on UDP 27036 to announce itself; the client must accept those broadcasts
    # to list the host. The stream itself is return traffic on a connection the client opened.
    (lib.mkIf cfg.remotePlay.client.enable {
      networking.firewall.allowedUDPPorts = [ 27036 ];
    })
  ]);
}
