# Android options
#
# ### Purpose
# The one Android SDK on a host: Flutter, T3 Code's Device panel and a shell all use the SDK built
# here through `ANDROID_HOME`. Other modules declare what they need from it rather than composing
# their own SDK:
# - `platformVersions`, `buildToolsVersions`, `ndk.versions` and `ndk.cmakeVersions` are lists
#   that merge, so each module adds what it needs (apps.dev.flutter adds its versions, see there)
# - `emulator.enable` (apps.dev.t3code's `devices.android`) adds the emulator, a system image and
#   the `emulator.avd` virtual device
# - `emulator.extraSystemImageTypes` adds images for other AVDs (apps.system.android adds the
#   Play Store image for its everyday phone)
# - `home` is the SDK path for modules setting `ANDROID_HOME` on services that don't get the
#   session's variables; such services also need `ANDROID_USER_HOME` (~/.android, see below)
#
# The SDK is a read-only store path, so Gradle can't download a missing platform, NDK or build tools
# version: add it here instead. Available versions are the pinned nixpkgs'
# pkgs/development/mobile/androidenv/repo.json (`.packages["build-tools"]`, `.packages.ndk`, ...).
#
# ### Licenses
# Accepted once, centrally: `android_sdk.accept_license` in modules/nixpkgs.nix lets nixpkgs build
# the SDK, and the SDK is built with every license the pinned androidenv lists, written to its
# read-only `licenses/`. That satisfies `flutter doctor`, sdkmanager and Gradle, so projects need no
# writable SDK copy or hand-written license hashes. If `flutter doctor` reports unaccepted licenses
# again, Google added one that nixpkgs' repo.json doesn't list yet; a nixpkgs update picks it up.
# Project flakes with their own SDK pass the same list (see apps.dev.flutter).
#
# adb and fastboot come from the SDK's platform-tools, which take priority over android-tools'
# copies; android-tools stays for the image and flashing tools the SDK lacks.
#
# ### Emulator
# - A system image is built for every `platformVersions` entry (~1 GB each), so keep the list short
# - The AVD is created in ~/.android/avd on activation if it doesn't exist; `ANDROID_USER_HOME`
#   keeps avdmanager, the emulator and T3 Code on that one location. Changing the AVD options
#   doesn't touch an existing one: delete it (`avdmanager delete avd -n <name>`) and the next
#   activation recreates it. It records its system image relative to ANDROID_HOME, so SDK updates
#   don't break it
# - The admin joins `kvm`, log in again after the first deploy
#
# ### Getting started
# - run: sdkmanager --list
# ### References
# - [Android API levels](https://apilevels.com/)
# - [Android env - NixOS Manual](https://nixos.org/manual/nixpkgs/unstable/#android)
# - [Android app deloyments](https://sandervanderburg.blogspot.com/2014/02/reproducing-android-app-deployments-or.html)
# - [Build and emulate Android apps](http://sandervanderburg.blogspot.com/2012/11/building-android-applications-with-nix.html)
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.dev.android;
  emu = cfg.emulator;
  abi = if pkgs.stdenv.hostPlatform.isAarch64 then "arm64-v8a" else "x86_64";

  androidSdk = (pkgs.androidenv.composeAndroidPackages {
    # These default to latest or false so we're good unless it doesn't work
    # pkgs/development/mobile/androidenv/compose-android-packages.nix
    inherit (cfg) platformVersions buildToolsVersions;
    includeNDK = cfg.ndk.enable;
    ndkVersions = cfg.ndk.versions;
    includeCmake = cfg.ndk.enable;                      # Native builds alongside the NDK
    cmakeVersions = cfg.ndk.cmakeVersions;
    includeEmulator = emu.enable;
    includeSystemImages = emu.enable;
    systemImageTypes = lib.unique ([ emu.systemImageType ] ++ emu.extraSystemImageTypes);
    abiVersions = [ abi ];                              # The host's, for a hardware-accelerated emulator
    useGoogleAPIs = false;
    useGoogleTVAddOns = false;
    includeSources = false;
    includeExtras = [
      "extras;google;gcm"
    ];

    # See the header's Licenses section
    extraLicenses = androidLicenses;
  }).androidsdk.overrideAttrs (old: {
    # androidenv installs cmdline-tools under their version (e.g. `cmdline-tools/23.0`), but tools
    # such as T3 Code's device hub expect the standard `cmdline-tools/latest` layout
    postInstall = (old.postInstall or "") + ''
      cmdlineTools="$out/libexec/android-sdk/cmdline-tools"
      if [ ! -e "$cmdlineTools/latest" ]; then
        ln -s "$(ls "$cmdlineTools" | head -n1)" "$cmdlineTools/latest"
      fi
    '';
  });

  # Every license the pinned androidenv knows, so new ones (e.g. the XR image licenses) are covered
  androidLicenses = lib.attrNames
    (lib.importJSON "${pkgs.path}/pkgs/development/mobile/androidenv/repo.json").licenses;

  # avdmanager for activation scripts, which run with a minimal PATH: its launcher script needs
  # awk, sed, find, which and coreutils besides the JDK
  avdmanager = pkgs.writeShellScript "avdmanager" ''
    export PATH=${lib.makeBinPath (with pkgs; [ coreutils gawk gnused findutils which ])}:$PATH
    export JAVA_HOME=${pkgs.jdk.home} ANDROID_HOME=${cfg.home} ANDROID_SDK_ROOT=${cfg.home}
    export ANDROID_USER_HOME="$HOME/.android"
    exec ${androidSdk}/bin/avdmanager "$@"
  '';
in
{
  options = {
    apps.dev.android = {
      enable = lib.mkEnableOption "Install and configure android tooling";

      platformVersions = lib.mkOption {
        description = "SDK platform API levels; definitions from several modules are merged";
        type = listOf str;
        default = [ "36" ];
      };

      buildToolsVersions = lib.mkOption {
        description = "Build tools versions, `latest` or exact ones; definitions are merged";
        type = listOf str;
        default = [ "latest" ];
      };

      ndk = {
        enable = lib.mkEnableOption "the NDK and CMake for native code";

        versions = lib.mkOption {
          description = "NDK versions, `latest` or exact ones (Gradle wants the exact version a project names)";
          type = listOf str;
          default = [ "latest" ];
        };

        cmakeVersions = lib.mkOption {
          description = "CMake versions installed with the NDK, `latest` or exact ones; definitions are merged";
          type = listOf str;
          default = [ "latest" ];
        };
      };

      emulator = {
        enable = lib.mkEnableOption "the emulator, a system image and an AVD";

        platformVersion = lib.mkOption {
          description = "API level of the AVD's system image, one of `platformVersions`";
          type = str;
          default = lib.last cfg.platformVersions;
          defaultText = lib.literalExpression "lib.last config.apps.dev.android.platformVersions";
        };

        systemImageType = lib.mkOption {
          description = "System image type, e.g. `google_apis`, `google_apis_playstore`";
          type = str;
          default = "google_apis";
        };

        extraSystemImageTypes = lib.mkOption {
          description = "More system image types to build for other AVDs; definitions are merged";
          type = listOf str;
          default = [ ];
        };

        avdmanager = lib.mkOption {
          description = "avdmanager wrapped to run from activation scripts (sets PATH and the SDK)";
          type = path;
          readOnly = true;
          default = avdmanager;
          defaultText = lib.literalExpression "<avdmanager wrapper>";
        };

        abi = lib.mkOption {
          description = "ABI of the system images, the host's for hardware acceleration";
          type = str;
          readOnly = true;
          default = abi;
        };

        avd = {
          name = lib.mkOption {
            description = "Name of the AVD created on activation; null creates none";
            type = nullOr (strMatching "[A-Za-z0-9._-]+");
            default = "pixel";
          };

          device = lib.mkOption {
            description = "Hardware profile id for the AVD (`avdmanager list device`)";
            type = str;
            default = "pixel_7";
          };
        };
      };

      home = lib.mkOption {
        description = "Path of the composed SDK, what `ANDROID_HOME` is set to";
        type = str;
        readOnly = true;
        default = "${androidSdk}/libexec/android-sdk";
        defaultText = lib.literalExpression "\"\${androidSdk}/libexec/android-sdk\"";
      };
    };
  };

  config = lib.mkIf (cfg.enable) (lib.mkMerge [
    {
      assertions = [
        {
          assertion = !emu.enable || lib.elem emu.platformVersion cfg.platformVersions;
          message = "apps.dev.android.emulator.platformVersion must be one of apps.dev.android.platformVersions";
        }
      ];

      # Set Android Environment variables
      # - ANDROID_USER_HOME pins the AVD/config dir: without it avdmanager and Gradle (debug
      #   keystore) pick $XDG_CONFIG_HOME/.android while adb and the emulator use ~/.android
      environment.sessionVariables.ANDROID_HOME = cfg.home;
      environment.sessionVariables.ANDROID_USER_HOME = "$HOME/.android";

      # Install custom Android SDK
      # Note: programs.adb was removed in NixOS; systemd 258 handles uaccess rules automatically.
      environment.systemPackages = [
        pkgs.jdk                # Android dependency
        pkgs.android-tools      # Image and flashing tools (simg2img, lpmake, mkbootimg, avbtool, ...)
        (lib.hiPrio androidSdk) # Custom Android SDK; its adb/fastboot win over android-tools'
      ];
    }

    (lib.mkIf emu.enable {
      # The emulator needs /dev/kvm
      system.users.admin.extraGroups = [ "kvm" ];

      # avdmanager only writes the AVD's config; the emulator creates its disks on first boot
      system.userActivationScripts.android-avd = lib.mkIf (emu.avd.name != null) (
        let image = "system-images;android-${emu.platformVersion};${emu.systemImageType};${abi}";
        in ''
          if [ ! -e "$HOME/.android/avd/${emu.avd.name}.ini" ]; then
            ${avdmanager} -s create avd -n ${emu.avd.name} -d ${lib.escapeShellArg emu.avd.device} \
                -k ${lib.escapeShellArg image} <<< no \
              || echo "android: couldn't create the ${emu.avd.name} AVD" >&2
          fi
        '');
    })
  ]);
}
