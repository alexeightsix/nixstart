# The Parallels VM's disk, as hosts/server/install.sh formats it.
{ lib, modulesPath, ... }:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
    ../common/btrfs.nix
  ];

  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "sr_mod"
    "usbhid"
    "virtio_pci"
    "xhci_pci"
  ];

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";
}
