# Flutter options
#
# ### Android SDK versions
# Flutter enables apps.dev.android and adds the SDK pieces its Android builds use. The SDK is a
# read-only store path, so Gradle fails on any version it doesn't find rather than downloading it.
# Each pin comes from a different place:
# - Platform: Flutter's `compileSdkVersion`/`targetSdkVersion`
# - NDK: Flutter's `ndkVersion`
#   (both in packages/flutter_tools/lib/src/android/gradle_utils.dart of pkgs.flutter)
# - Build tools and CMake: the defaults of the Android Gradle plugin (AGP) version Flutter's project
#   template uses, `templateAndroidGradlePluginVersion` in the same file (AGP 9.1: build tools
#   36.0.0, CMake 3.22.1)
#
# ### Updating after a Flutter bump
# 1. Find the new values in the pinned pkgs.flutter's source, from the repo root:
#      rev=$(jq -r .nodes.nixpkgs.locked.rev flake.lock)
#      src=$(nix build --no-link --print-out-paths "github:nixos/nixpkgs/$rev#flutter.unwrapped")
#      rg 'compileSdkVersionInt =|ndkVersion =|templateAndroidGradlePluginVersion =' \
#        $src/packages/flutter_tools/lib/src/android/gradle_utils.dart
#    and AGP's build tools/CMake defaults in its release notes
# 2. Check the versions exist in the pinned nixpkgs' androidenv repo.json (see apps.dev.android)
# 3. Update the lists below. A plugin pinning an older compileSdk (e.g. jni's 35) doesn't need that
#    platform: the project's android/build.gradle.kts can compile plugins against the app's
#    compileSdk with an `androidComponents.finalizeDsl` override
# 4. A Gradle error naming a missing SDK component means one of these is out of date
#
# ### Project flakes
# A project flake composing its own SDK accepts licenses the same way apps.dev.android does,
# instead of a writable SDK copy with hand-written license hashes:
#   config.android_sdk.accept_license = true;             # in its nixpkgs import
#   extraLicenses = lib.attrNames
#     (lib.importJSON "${pkgs.path}/pkgs/development/mobile/androidenv/repo.json").licenses;
#---------------------------------------------------------------------------------------------------
{ config, lib, pkgs, ... }: with lib.types;
let
  cfg = config.apps.dev.flutter;
in
{
  options = {
    apps.dev.flutter = {
      enable = lib.mkEnableOption "Configure flutter dev environment";
    };
  };

  config = lib.mkIf (cfg.enable) {

    # Flutter Environment variables
    environment.sessionVariables.FLUTTER_ROOT="${pkgs.flutter}";
    environment.sessionVariables.DART_ROOT="${pkgs.flutter}/bin/cache/dart-sdk";
    environment.sessionVariables.CHROME_EXECUTABLE ="${pkgs.chromium}/bin/chromium";

    # Android SDK pieces Flutter 3.47 builds against (see the header to update them)
    apps.dev.android = {
      enable = true;
      platformVersions = [ "36" ];
      buildToolsVersions = [ "36.0.0" ];
      ndk.enable = true;
      ndk.versions = [ "28.2.13676358" ];
      ndk.cmakeVersions = [ "3.22.1" ];
    };

    # Install flutter and dependencies
    environment.systemPackages = [
      pkgs.chromium             # Open source version of Chrome for Web dev
      pkgs.flutter              # Flutter support and its CLI
    ];
  };
}
