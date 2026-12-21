# Workstation disk layout.
#
#   sdX1  vfat, label BOOT   ->  /boot
#   sdX2  swap, label swap
#   sdX3  btrfs, label nixos ->  @ @home @nix @log
#
# Unencrypted: this machine does not leave the desk, and the laptop is the one
# that carries LUKS. Pass --luks to scripts/install/install.sh to change that,
# and it will rewrite this file with the cryptroot device.
#
# By-label throughout, so the same file is correct whether the installer put
# this on the SATA SSD or the M.2 — the nodes renumber, the labels do not.
#
# CPU, microcode, kvm and graphics come from system/hardware/desktop.nix.
{ lib, modulesPath, ... }:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "ahci" # the two SATA SSDs
    "usbhid"
    "usb_storage" # so a live USB and the backup disk are reachable from the initrd
    "sd_mod"
  ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "btrfs";
    options = [
      "subvol=@"
      "compress=zstd"
      "noatime"
    ];
  };

  fileSystems."/nix" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "btrfs";
    options = [
      "subvol=@nix"
      "compress=zstd"
      "noatime"
    ];
  };

  fileSystems."/home" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "btrfs";
    options = [
      "subvol=@home"
      "compress=zstd"
      "noatime"
    ];
  };

  # neededForBoot: journald wants /var/log present early.
  fileSystems."/var/log" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "btrfs";
    neededForBoot = true;
    options = [
      "subvol=@log"
      "compress=zstd"
      "noatime"
    ];
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/BOOT";
    fsType = "vfat";
  };

  swapDevices = [ { device = "/dev/disk/by-label/swap"; } ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
