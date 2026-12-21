#!/usr/bin/env bash
# NixOS install for the Hyper-V VM. Fetched by: curl -so /tmp/i.sh 192.168.100.1:8000/i.sh && sudo bash /tmp/i.sh
set -euo pipefail
IF=$(ip -o link | awk -F': ' '$2!="lo"{print $2; exit}')
ip link set "$IF" up; ip addr add 192.168.100.10/24 dev "$IF" 2>/dev/null || true
ip route replace default via 192.168.100.1; echo "nameserver 1.1.1.1" > /etc/resolv.conf
ping -c1 -W3 1.1.1.1 >/dev/null || { echo "NO INTERNET (check NixNAT on the host)"; exit 1; }
DISK=$(lsblk -dnbo NAME,SIZE,TYPE | awk '$3=="disk" && $2==68719476736 {print "/dev/"$1}')
[ "$(echo $DISK | wc -w)" = 1 ] || { echo "CAN'T FIND 64G DISK"; lsblk; exit 1; }
BACKUP=$(lsblk -dnbo NAME,TYPE | awk -v d="${DISK#/dev/}" '$2=="disk" && $1!=d {print "/dev/"$1}')
[ "$(echo $BACKUP | wc -w)" = 1 ] || { echo "CAN'T FIND BACKUP DISK"; lsblk; exit 1; }
BPART=$(lsblk -lnpo NAME,FSTYPE "$BACKUP" | awk '$2 ~ /^(ext[234]|btrfs)$/ {print $1; exit}')
[ -n "$BPART" ] || { echo "NO EXT/BTRFS PARTITION ON $BACKUP"; lsblk -f; exit 1; }
BUUID=$(blkid -s UUID -o value "$BPART"); BTYPE=$(blkid -s TYPE -o value "$BPART")
if [ "$BTYPE" = btrfs ]; then BOPTS=ro; else BOPTS=ro,noload; fi
mkdir -p /tmp/b && mount -o "$BOPTS" "$BPART" /tmp/b
echo "Top level of backup drive:"; ls /tmp/b
[ "$BTYPE" = btrfs ] && { echo "btrfs subvolumes:"; btrfs subvolume list /tmp/b | head -20; }
FOUND=$(find /tmp/b -maxdepth 4 -type d -path '*home/alex/dev' 2>/dev/null | head -1)
[ -n "$FOUND" ] && echo "BACKUP DRIVE OK: $FOUND" || echo "WARNING: home/alex/dev not found on $BPART"
umount /tmp/b
echo "Installing to $DISK; backup $BPART ($BTYPE) untouched"
parted -s "$DISK" -- mklabel gpt mkpart ESP fat32 1MiB 513MiB set 1 esp on mkpart root ext4 513MiB 100%
udevadm settle
sleep 2; P1="${DISK}1"; P2="${DISK}2"; [ -b "$P1" ] && [ -b "$P2" ] || { echo "PARTITIONS NOT FOUND"; lsblk; exit 1; }
mkfs.fat -F32 -n BOOT "$P1"; mkfs.ext4 -F -L nixos "$P2"
mount -t ext4 "$P2" /mnt; mkdir -p /mnt/boot; mount -t vfat -o umask=077 "$P1" /mnt/boot
nixos-generate-config --root /mnt
cat > /mnt/etc/nixos/configuration.nix <<EOF
{ config, pkgs, ... }:
{
  imports = [ ./hardware-configuration.nix ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  virtualisation.hypervGuest.enable = true;
  networking.hostName = "nixos-vm";
  networking.useDHCP = false;
  networking.interfaces.$IF.ipv4.addresses = [ { address = "192.168.100.10"; prefixLength = 24; } ];
  networking.defaultGateway = "192.168.100.1";
  networking.nameservers = [ "1.1.1.1" "9.9.9.9" ];
  networking.firewall.allowedTCPPorts = [ 22 ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  networking.firewall.allowedUDPPorts = [ config.services.tailscale.port ];
  users.users.vm = { isNormalUser = true; extraGroups = [ "wheel" ]; };
  services.openssh = { enable = true; settings.PermitRootLogin = "no"; };
  services.tailscale.enable = true;
  environment.systemPackages = with pkgs; [ rsync vim htop ];
  fileSystems."/mnt/backup" = {
    device = "/dev/disk/by-uuid/$BUUID"; fsType = "$BTYPE";
    options = [ "nofail" "x-systemd.device-timeout=10s" ];
  };
  systemd.tmpfiles.rules = [ "d /mnt/backup/laptop 0750 vm users -" ];
  system.stateVersion = "26.11";
}
EOF
nixos-install --no-root-passwd
echo; echo "Set a password for user vm:"
nixos-enter --root /mnt -c 'passwd vm' </dev/tty
echo "ALL DONE - type: poweroff"
