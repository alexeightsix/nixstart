#!/usr/bin/env bash
# Installs this config from the NixOS live ISO onto the VM's empty virtual disk.
# Refuses to run on real hardware or on a disk that already has anything on it.
set -euo pipefail
die() { echo "install: $*" >&2; exit 1; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
disk=/dev/sda

[ "$(id -u)" = 0 ] || die "run with sudo"
[ "$(cat /sys/class/dmi/id/sys_vendor) $(cat /sys/class/dmi/id/product_name)" = "Microsoft Corporation Virtual Machine" ] \
  || die "this isn't a Hyper-V VM, so nothing was changed"
[ -b "$disk" ] || die "$disk not found"
[ -z "$(wipefs --noheadings "$disk")" ] && [ "$(lsblk -no NAME "$disk" | wc -l)" = 1 ] \
  || die "$disk isn't empty, so nothing was changed"

parted -s "$disk" -- mklabel gpt mkpart BOOT fat32 1MiB 1GiB set 1 esp on mkpart nixos ext4 1GiB 100%
udevadm settle
mkfs.fat -F 32 -n BOOT "${disk}1"
mkfs.ext4 -q -L nixos "${disk}2"
udevadm settle
mount "${disk}2" /mnt
mkdir -p /mnt/boot /mnt/etc/nixos
mount -o umask=0077 "${disk}1" /mnt/boot

cp "$here"/{flake.nix,configuration.nix,authorized-key.pub} /mnt/etc/nixos/
export NIX_CONFIG="experimental-features = nix-command flakes"
nixos-install --flake "path:/mnt/etc/nixos#nix-vm" --no-root-password
echo "Done. Shut down, eject the ISO, then start the VM."
