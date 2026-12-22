#!/usr/bin/env bash
# From the installer ISO: add console autologin + dev packages to the installed system, reinstall.
set -euo pipefail
IF=$(ip -o link | awk -F': ' '$2!="lo"{print $2; exit}')
ip addr add 192.168.100.10/24 dev "$IF" 2>/dev/null || true
ip route replace default via 192.168.100.1; printf "nameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 9.9.9.9\noptions timeout:2 attempts:5 rotate\n" > /etc/resolv.conf
mountpoint -q /mnt || mount -t ext4 /dev/sda2 /mnt
mountpoint -q /mnt/boot || mount -t vfat -o umask=077 /dev/sda1 /mnt/boot
[ -f /mnt/etc/nixos/configuration.nix ] || { echo "INSTALLED SYSTEM NOT FOUND ON sda2"; exit 1; }
if ! swapon --show | grep -q /mnt/swapfile; then
  [ -f /mnt/swapfile ] || { fallocate -l 8G /mnt/swapfile; chmod 600 /mnt/swapfile; mkswap /mnt/swapfile; }
  swapon /mnt/swapfile
fi
cat > /mnt/etc/nixos/extras.nix <<'EOF'
{ pkgs, lib, ... }:
let
  # Agent CLIs; any name missing from this nixpkgs is skipped instead of breaking the build.
  agentNames = [ "claude-code" "codex" "gemini-cli" "github-copilot-cli" "opencode" ];
  agents = builtins.filter (p: p != null) (map (n: pkgs.${n} or null) agentNames);
in {
  nixpkgs.config.allowUnfree = true;
  # Local Hyper-V console logs in as vm automatically (no password on this account).
  services.getty.autologinUser = "vm";
  virtualisation.docker.enable = true;
  security.sudo.wheelNeedsPassword = false;
  users.users.vm.extraGroups = [ "docker" ];
  users.users.vm.shell = pkgs.zsh;
  programs.zsh.enable = true;
  programs.zsh.interactiveShellInit = ''
    eval "$(${pkgs.zoxide}/bin/zoxide init zsh)"
    eval "$(${pkgs.atuin}/bin/atuin init zsh)"
  '';
  programs.neovim = { enable = true; defaultEditor = true; viAlias = true; vimAlias = true; };
  environment.systemPackages = with pkgs; [ git curl wget htop tmux rsync atuin zoxide ripgrep fd jq ] ++ agents;
}
EOF
C=/mnt/etc/nixos/configuration.nix
grep -q './extras.nix' $C || sed -i 's|./hardware-configuration.nix|./hardware-configuration.nix ./extras.nix|' $C
grep -n 'imports\|tailscale.enable\|openssh\|backup' $C
mkdir -p /mnt/tmp; export TMPDIR=/mnt/tmp
OK=0; for i in 1 2 3; do if nixos-install --no-root-passwd --max-jobs 2 --option connect-timeout 10 --option download-attempts 10; then OK=1; break; fi; echo "RETRY $i"; sleep 5; done
[ $OK = 1 ] || { echo "INSTALL FAILED AFTER 3 TRIES"; exit 1; }
rm -rf /mnt/tmp; swapoff /mnt/swapfile; rm -f /mnt/swapfile
echo "EXTRAS INSTALL OK - poweroff next"
