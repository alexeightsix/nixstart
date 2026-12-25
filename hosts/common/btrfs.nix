# The disk layout of every installed NixOS machine, as hosts/server/install.sh
# formats it: a boot partition and one btrfs volume with four subvolumes. By
# label, so it holds whichever drive the system is on. What differs (encryption,
# swap) is in each host's hardware.nix.
_:
let
  subvolume = name: {
    device = "/dev/disk/by-label/nixos";
    fsType = "btrfs";
    options = [
      "subvol=${name}"
      "compress=zstd"
      "noatime"
    ];
  };
in
{
  fileSystems = {
    "/" = subvolume "@";
    "/home" = subvolume "@home";
    "/nix" = subvolume "@nix";
    # journald wants /var/log present early.
    "/var/log" = subvolume "@log" // {
      neededForBoot = true;
    };
    "/boot" = {
      device = "/dev/disk/by-label/BOOT";
      fsType = "vfat";
    };
  };
}
