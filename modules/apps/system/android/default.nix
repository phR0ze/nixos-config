# Android options
#
# ### Purpose
# Run Android apps day to day in an emulated phone with the Play Store, launched from the XFCE
# System menu. Separate from development: apps.dev.android's `pixel` AVD (T3 Code's) is untouched.
#
# - Uses the host's one Android SDK from apps.dev.android, turning on its emulator and adding the
#   Play Store system image (~1.5 GB) through `emulator.extraSystemImageTypes`
# - The `avd.name` AVD is created on activation if it doesn't exist. The settings below (memory,
#   storage, host keyboard, host GPU, Play Store) are re-applied to its config.ini on every
#   activation, so changing an option doesn't need a new AVD
# - Settings take effect at the emulator's next start. Growing `dataSize` resizes the data
#   partition then; shrinking it needs a wipe: `emulator -avd <name> -wipe-data`
# - Changing `avd.device` or the platform version doesn't touch an existing AVD: delete it
#   (`avdmanager delete avd -n <name>`, which also deletes its apps and data) and activate again
#
# ### Limits
# Apps that require Google's Play Integrity check (banking, Google Wallet, some streaming apps and
# games) refuse to run in an emulator.
#
# ### Getting started
# - Start "Android" from the System menu, sign in to Google on first boot, install apps from the
#   Play Store
# - Sideload: `adb install app.apk` while it runs
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.system.android;
  android = config.apps.dev.android;

  imageType = "google_apis_playstore";
  image = "system-images;android-${android.emulator.platformVersion};${imageType};${android.emulator.abi}";

  # Managed keys of the AVD's config.ini
  settings = {
    "hw.ramSize" = toString cfg.ramSize;                # MB
    "disk.dataPartition.size" = cfg.dataSize;
    "hw.keyboard" = "yes";                              # Type with the host keyboard
    "hw.gpu.enabled" = "yes";
    "hw.gpu.mode" = "host";                             # Render on the host GPU
    "PlayStore.enabled" = "yes";
  };

  launcher = pkgs.writeShellScript "android" ''
    export ANDROID_HOME=${android.home} ANDROID_SDK_ROOT=${android.home}
    export ANDROID_USER_HOME="$HOME/.android"
    exec ${android.home}/emulator/emulator -avd ${cfg.avd.name} -no-boot-anim "$@"
  '';
in
{
  options = {
    apps.system.android = {
      enable = lib.mkEnableOption "an emulated Android phone with the Play Store for everyday apps";

      avd = {
        name = lib.mkOption {
          description = "Name of the AVD";
          type = strMatching "[A-Za-z0-9._-]+";
          default = "android";
        };

        device = lib.mkOption {
          description = "Hardware profile id for the AVD (`avdmanager list device`)";
          type = str;
          default = "pixel_7";
        };
      };

      ramSize = lib.mkOption {
        description = "Memory in MB";
        type = ints.positive;
        default = 4096;
      };

      dataSize = lib.mkOption {
        description = "Size of the data partition (apps and their data), e.g. `32G`";
        type = strMatching "[0-9]+[MG]";
        default = "32G";
      };
    };
  };

  config = lib.mkIf (cfg.enable) {
    assertions = [
      {
        assertion = cfg.avd.name != android.emulator.avd.name;
        message = "apps.system.android.avd.name must differ from apps.dev.android.emulator.avd.name";
      }
    ];

    apps.dev.android = {
      enable = true;
      emulator.enable = true;
      emulator.extraSystemImageTypes = [ imageType ];
    };

    # avdmanager only writes the AVD's config; the emulator creates its disks on first boot
    system.userActivationScripts.android-phone = ''
      avd="$HOME/.android/avd/${cfg.avd.name}"
      if [ ! -e "$avd.ini" ]; then
        # Activation runs with a minimal PATH, so point avdmanager at the JDK explicitly
        JAVA_HOME=${pkgs.jdk.home} ANDROID_HOME=${android.home} ANDROID_SDK_ROOT=${android.home} \
        ANDROID_USER_HOME="$HOME/.android" \
          ${android.home}/cmdline-tools/latest/bin/avdmanager -s create avd -n ${cfg.avd.name} \
            -d ${lib.escapeShellArg cfg.avd.device} -k ${lib.escapeShellArg image} <<< no \
          || echo "android: couldn't create the ${cfg.avd.name} AVD" >&2
      fi

      ini="$avd.avd/config.ini"
      if [ -f "$ini" ]; then
        ${lib.concatStrings (lib.mapAttrsToList (key: value: ''
          if ${pkgs.gnugrep}/bin/grep -q '^${key}=' "$ini"; then
            ${pkgs.gnused}/bin/sed -i 's|^${key}=.*|${key}=${value}|' "$ini"
          else
            echo '${key}=${value}' >> "$ini"
          fi
        '') settings)}
      fi
    '';

    environment.systemPackages = [
      (pkgs.makeDesktopItem {
        name = "android";
        desktopName = "Android";
        comment = "Run Android apps in an emulated phone";
        exec = "${launcher}";
        icon = "phone";
        categories = [ "System" ];
      })
    ];
  };
}
