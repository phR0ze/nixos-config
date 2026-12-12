# Android options
#
# ### Purpose
# Run Android apps day to day in an emulated tablet with the Play Store, launched from the XFCE
# System menu. Separate from development: apps.dev.android's `pixel` AVD (T3 Code's) is untouched.
#
# - Uses the host's one Android SDK from apps.dev.android, turning on its emulator and adding the
#   Play Store system image (~1.5 GB) through `emulator.extraSystemImageTypes`
# - The `avd.name` AVD is created on activation if it doesn't exist. The settings below (memory,
#   storage, host keyboard, host GPU, Play Store) are re-applied to its config.ini on every
#   activation, so changing an option doesn't need a new AVD
# - It never sleeps: the launcher keeps the screen on and the lock screen off once Android boots
#   (see `launcher`), since it's meant to be shut down when not in use
# - It always cold boots; shut it down with Android's Power off (hold the power button in the
#   emulator's toolbar), not by closing the window (see `launcher` for why)
# - Everything here is declarative; only what happens inside Android (Google sign-in, installed
#   apps, their data) lives in the AVD's disk images in ~/.android/avd and isn't reproduced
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
# - Sideload: `adb -s emulator-<port> install app.apk` while it runs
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
    "hw.audioInput" = "yes";                            # Virtual mic, fed by the host with `microphone`
    "hw.gpu.enabled" = "yes";
    "hw.gpu.mode" = "host";                             # Render on the host GPU
    "PlayStore.enabled" = "yes";
    "fastboot.forceColdBoot" = "yes";                   # No quick boot, see `launcher`
    "fastboot.forceFastBoot" = "no";
  };

  # Always a cold boot (~15 s), never quick boot: on NVIDIA the host-GPU renderer can crash in the
  # driver when the emulator closes, so its snapshot isn't saved. The next quick boot then restores
  # an older snapshot, which rolls the data disk back too and loses what was done since.
  # `-no-snapshot` neither loads nor saves one. Shut down with Android's Power off, which flushes
  # the disk and exits the emulator cleanly.
  #
  # Never sleep: it's shut down when not in use. Once booted, every launch:
  # - reports AC power (the emulator otherwise says it's on battery) and keeps the screen on
  #   while powered, with the longest screen timeout as well
  # - disables the lock screen (refused if a PIN or password is set)
  # - wakes the display
  # The fixed port gives a known adb serial even when another emulator (e.g. T3 Code's) runs; the
  # timeout ends the waiter if the emulator never starts.
  onBoot = lib.concatStringsSep "; " [
    "until [ \"$(getprop sys.boot_completed)\" = 1 ]; do sleep 1; done"
    "svc power stayon true"
    "settings put system screen_off_timeout 2147483647"
    "locksettings set-disabled true"
    "input keyevent KEYCODE_WAKEUP"
  ];
  launcher = pkgs.writeShellScript "android" ''
    export ANDROID_HOME=${android.home} ANDROID_SDK_ROOT=${android.home}
    export ANDROID_USER_HOME="$HOME/.android"
    adb="${android.home}/platform-tools/adb -s emulator-${toString cfg.port}"
    {
      ${pkgs.coreutils}/bin/timeout 300 $adb wait-for-device \
        && $adb emu power ac on \
        && $adb shell ${lib.escapeShellArg onBoot}
    } >/dev/null 2>&1 &
    exec ${android.home}/emulator/emulator -avd ${cfg.avd.name} -port ${toString cfg.port} -no-boot-anim \
      -no-snapshot ${lib.optionalString cfg.microphone "-allow-host-audio"} "$@"
  '';
in
{
  options = {
    apps.system.android = {
      enable = lib.mkEnableOption "an emulated Android tablet with the Play Store for everyday apps";

      avd = {
        name = lib.mkOption {
          description = "Name of the AVD";
          type = strMatching "[A-Za-z0-9._-]+";
          default = "android";
        };

        device = lib.mkOption {
          description = "Hardware profile id for the AVD (`avdmanager list device`), e.g. `pixel_7` for a phone";
          type = str;
          default = "pixel_tablet";                     # 2560x1600, landscape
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

      microphone = lib.mkOption {
        description = ''
          Pass the host's default audio input to Android (e.g. for voice typing); without it the
          emulator sends Android silence
        '';
        type = bool;
        default = true;
      };

      port = lib.mkOption {
        description = "Emulator console port (even, 5554-5682); adb sees the device as `emulator-<port>`";
        type = addCheck (ints.between 5554 5682) (p: lib.mod p 2 == 0);
        default = 5580;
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
    system.userActivationScripts.android-device = ''
      avd="$HOME/.android/avd/${cfg.avd.name}"
      if [ ! -e "$avd.ini" ]; then
        ${android.emulator.avdmanager} -s create avd -n ${cfg.avd.name} \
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
        comment = "Run Android apps in an emulated tablet";
        exec = "${launcher}";
        icon = "phone";
        categories = [ "System" ];
      })
    ];
  };
}
