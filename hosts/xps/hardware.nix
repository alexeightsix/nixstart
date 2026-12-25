# Dell XPS 13 9350 disk layout, verified against the running machine.
#
#   nvme0n1p1  vfat         BOOT   ->  /boot
#   nvme0n1p2  swap         swap
#   nvme0n1p3  crypto_LUKS         ->  cryptroot, btrfs, label "nixos"
#                                      @ @home @nix @log
#
# CPU, microcode, kvm and graphics come from xps13.nix.
{ lib, modulesPath, ... }:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
    ../common/btrfs.nix
  ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "thunderbolt"
    "usbhid"
    "sd_mod"
  ];

  # Opened in the initrd, before btrfs.nix's filesystems can be
  # mounted: they are all on this one volume.
  boot.initrd.luks.devices."cryptroot".device =
    "/dev/disk/by-uuid/4fbacd1a-fb76-4097-957b-01d71887991c";

  swapDevices = [ { device = "/dev/disk/by-label/swap"; } ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
