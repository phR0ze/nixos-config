# MacBook configuration
#
# ### Features
# - MacBook laptop deployment
# --------------------------------------------------------------------------------------------------
{ inputs, pkgs, lib, ... }:
let
  # dGPU power savings vs HDMI/USB-C video toggle - mutually exclusive modes, boot-only (not
  # hot-toggleable). See README.md "dGPU power saving vs HDMI/USB-C video" for full details.
  dgpuPowerSave = false;

  # TEMP: old shim kernel and nixos-hardware pin, to deploy T3 Code without compiling the new t2
  # kernel. `git revert` this commit to go back to the upstream kernel from 1b1c4fdb.
  t2Kernel = import ./linux-t2.nix {
    inherit pkgs;
    nixos-hardware = inputs.nixos-hardware;
  };
in
{
  imports = [
    ./hardware-configuration.nix

    # t2 modules from nixos hardware are pinned in the flake
    inputs.nixos-hardware.nixosModules.apple-t2
  ];

  config = {
    # T2 binary caches, queried alongside cache.nixos.org. Hits only when they built against the same
    # nixpkgs rev as this flake, otherwise the t2 kernel compiles locally.
    nix.settings = {
      substituters = [ "https://t2linux.cachix.org" "https://cache.soopy.moe" ];
      trusted-public-keys = [
        "t2linux.cachix.org-1:P733c5Gt1qTcxsm+Bae0renWnT8OLs0u9+yfaK2Bejw="
        "cache.soopy.moe-1:0RZVsQeR+GOh0VQI9rvnHz55nVXkFardDqfm4+afjPo="
      ];
    };

    host.boot.efi = true;
    host.desktop.xfce.develop = true;
    host.resolution = { x = 1920; y = 1200; } ;
    system.x11.xft.dpi = lib.mkForce 120;
    boot.kernelPackages = lib.mkForce (pkgs.linuxPackagesFor t2Kernel);

    # Fix default power governor to run at a lower frequency and boost as needed
    powerManagement.cpuFreqGovernor = "schedutil";

    # Blacklist open source broadcom drivers
    boot.blacklistedKernelModules = [ "b43" "bcma" ];

    # The T2 chip's internal iBridge controller exposes a USB CDC-NCM "Ethernet" gadget
    # (enp2s0f1u1) with carrier permanently on but no real link behind it. NetworkManager
    # endlessly retries DHCP on it, which keeps nm-applet's tray icon spinning even though
    # the real (WiFi) connection is fine. Leave it unmanaged so NM stops trying to activate it.
    networking.networkmanager.unmanaged = [ "interface-name:enp2s0f1u1" ];

    devices.gpu.intel.enable = true;
    devices.gpu.amd.enable = !dgpuPowerSave;

    # Forces the Intel iGPU primary - nixos-hardware writes the apple-gmux force_igd modprobe conf
    hardware.apple-t2.enableIGPU = dgpuPowerSave;
    boot.kernelParams = lib.mkIf dgpuPowerSave [ "i915.enable_guc=3" ];
    systemd.services.amdgpu-off = lib.mkIf dgpuPowerSave {
      description = "Power off the discrete AMD GPU via vga_switcheroo";
      after = [ "systemd-modules-load.service" ];
      before = [ "display-manager.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/sh -c 'for i in $(seq 1 30); do [ -e /sys/kernel/debug/vgaswitcheroo/switch ] && { echo OFF > /sys/kernel/debug/vgaswitcheroo/switch; exit 0; }; sleep 1; done; exit 1'";
      };
    };

    # Wi-Fi and Bluetooth firmware, extracted declaratively by nixos-hardware's brcm-firmware
    # derivation: a fixed-output build that pulls the macOS recovery image via macrecovery and
    # unpacks it in a Linux VM, so it needs KVM and a multi-GB download - the substituters below
    # may have it prebuilt. This replaces the old hand-rolled derivation that read
    # /lib/firmware/brcm off the live host, an absolute path outside the flake tree that forced
    # `--impure` on every macbook build.
    hardware.apple-t2.firmware.enable = true;
    hardware.apple-t2.firmware.version = "ventura";

    # Touch Bar - nixos-hardware dropped its own enableTinyDfr for the upstream nixpkgs module
    hardware.apple.touchBar.enable = true;

    # The T2's virtual USB bus makes udev classify the built-in trackpad as external, and libinput
    # never enables disable-while-typing on external touchpads - so palm brushes tap-click and steal
    # focus mid-typing. systemd's 70-touchpad.hwdb marks the 05ac:0280/0340 T2 trackpads internal
    # but not this model's 05ac:027c; add the same entry for it.
    services.udev.extraHwdb = ''
      touchpad:usb:v05acp027c:name:Apple Inc. Apple Internal Keyboard / Trackpad:*
       ID_INPUT_TOUCHPAD_INTEGRATION=internal
    '';

    # Additional app configuration
    virtualization.podman.enable = true;
    virtualization.qemu.host.enable = true;

    apps.media.obs.enable = true;
    apps.dev.t3code.enable = true;
    apps.dev.claude.oauthToken.enable = false;
    apps.dev.hermes.enable = true;
    apps.network.rustdesk.autostart = false;

    environment.systemPackages = [
      pkgs.pangolin-cli                           # Pangolin CLI and VPN client
    ];
  };
}
