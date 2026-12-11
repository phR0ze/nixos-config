# Flatpak management
#
# Manages flatpak remotes and package installation via a systemd oneshot service.
#
{ config, lib, pkgs, ... }:
let
  xfce = config.system.desktop.xfce;
  cfg = config.apps.system.flatpak;
in
{
  options = {
    apps.system.flatpak = {
      enable = lib.mkEnableOption "Flatpak management";

      remotes = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Name of the flatpak remote.";
            };
            location = lib.mkOption {
              type = lib.types.str;
              description = "URL of the flatpak remote.";
            };
          };
        });
        default = [
          { name = "flathub"; location = "https://dl.flathub.org/repo/flathub.flatpakrepo"; }
        ];
        description = "List of flatpak remotes to add.";
      };

      packages = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            appId = lib.mkOption {
              type = lib.types.str;
              description = "Flatpak application ID.";
            };
            origin = lib.mkOption {
              type = lib.types.str;
              default = "flathub";
              description = "Flatpak remote origin to install from.";
            };
            env = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = {};
              description = "Environment variable overrides for the Flatpak app.";
            };
            filesystems = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
              example = [ "~/Projects/roblox" ];
              description = "Extra filesystem paths to grant the Flatpak app, in `flatpak override --filesystem` syntax.";
            };
          };
        });
        default = [];
        description = "List of flatpak packages to install.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      services.flatpak.enable = true;

      systemd.services.flatpak-managed-install = {
        description = "Managed Flatpak remotes and packages";
        wantedBy = [ "multi-user.target" ];

        # Boot never waits on networking, so rather than waiting for network-online.target this
        # runs in the background and retries until the network is up. Unchanged config skips on
        # the stamp file below without touching the network.
        unitConfig.StartLimitIntervalSec = 0;
        serviceConfig = {
          Type = "exec";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = "30s";
        };
        script =
          let
            flatpak = "${pkgs.flatpak}/bin/flatpak";
            desiredState = builtins.toJSON { inherit (cfg) remotes packages; };
            stateHash = builtins.hashString "sha256" desiredState;
            stampFile = "/var/lib/flatpak-managed/.state-hash";
            remoteCommands = map (r:
              "${flatpak} remote-add --system --if-not-exists ${lib.escapeShellArg r.name} ${lib.escapeShellArg r.location}"
            ) cfg.remotes;
            installCommands = map (p:
              "${flatpak} install --system --noninteractive --or-update ${lib.escapeShellArg p.origin} ${lib.escapeShellArg p.appId}"
            ) cfg.packages;
            overrideCommands = lib.concatMap (p:
              lib.mapAttrsToList (k: v:
                "${flatpak} override --system --env=${lib.escapeShellArg "${k}=${v}"} ${lib.escapeShellArg p.appId}"
              ) p.env
              ++ map (fs:
                "${flatpak} override --system --filesystem=${lib.escapeShellArg fs} ${lib.escapeShellArg p.appId}"
              ) p.filesystems
            ) cfg.packages;
          in
          ''
            if [ -f ${stampFile} ] && [ "$(cat ${stampFile})" = "${stateHash}" ]; then
              echo "Flatpak config unchanged, skipping."
              exit 0
            fi

            ${lib.concatStringsSep "\n" (remoteCommands ++ installCommands ++ overrideCommands)}

            mkdir -p "$(dirname ${stampFile})"
            echo "${stateHash}" > ${stampFile}
          '';
      };
    })

    # XDG supporting configuration
    (lib.mkIf xfce.enable {
      xdg.portal.enable = true;
      xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    })
  ];
}
