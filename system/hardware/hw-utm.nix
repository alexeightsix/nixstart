# UTM guest on the Mac mini: QEMU's aarch64 `virt` machine with virtio disk,
# network and GPU (virtio-gpu, "virtio-ramfb-gl" in UTM's display settings),
# and SPICE for clipboard sharing and resizing the desktop with the window.
#
#   vda1  vfat, label BOOT   ->  /boot
#   vda2  ext4, label nixos  ->  /
#
# Labels, as on the other machines; mac/README.md has the partitioning.
# No swap partition: zram instead, so the disk image only grows with data.
{ lib, modulesPath, ... }:
{
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "virtio_pci"
    "virtio_blk"
    "virtio_scsi"
    "usbhid"
    "usb_storage"
    "sr_mod"
  ];
  boot.initrd.kernelModules = [ "virtio_gpu" ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/BOOT";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  zramSwap.enable = true;

  # Clipboard between macOS and the guest, and the desktop follows the UTM
  # window size (spice-vdagent; UTM: Sharing > Clipboard Sharing on).
  services.spice-vdagentd.enable = true;
  services.qemuGuest.enable = true;

  # UTM's EFI variables live in its own store, which can't always be
  # written from the guest.
  boot.loader.efi.canTouchEfiVariables = lib.mkForce false;

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";
}
