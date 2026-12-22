#!/usr/bin/env bash
# Resume NixOS install: swap for memory, add Docker + passwordless sudo, install.
set -euo pipefail
mountpoint -q /mnt || mount -t ext4 /dev/sda2 /mnt
mountpoint -q /mnt/boot || mount -t vfat -o umask=077 /dev/sda1 /mnt/boot
if ! swapon --show | grep -q /mnt/swapfile; then
  [ -f /mnt/swapfile ] || { fallocate -l 8G /mnt/swapfile; chmod 600 /mnt/swapfile; mkswap /mnt/swapfile; }
  swapon /mnt/swapfile
fi
free -h
C=/mnt/etc/nixos/configuration.nix
grep -q 'docker.enable' $C || sed -i 's|  services.tailscale.enable = true;|  services.tailscale.enable = true;\n  virtualisation.docker.enable = true;\n  security.sudo.wheelNeedsPassword = false;|' $C
sed -i 's|extraGroups = \[ "wheel" \]|extraGroups = [ "wheel" "docker" ]|' $C
grep -n 'docker\|wheel\|tailscale\|backup\|openssh' $C
mkdir -p /mnt/tmp; export TMPDIR=/mnt/tmp
nixos-install --no-root-passwd --max-jobs 2
rm -rf /mnt/tmp; swapoff /mnt/swapfile; rm -f /mnt/swapfile
echo "INSTALL OK - ready to reboot"
