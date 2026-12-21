# As installed on the nixos-vm VM on December 21, 2026 (written by scripts/1-install-base.sh,
# then edited by 2-install-resume.sh). The backup drive UUID is the btrfs "Backup" partition. The original also imported ./backup-pull.nix (removed December 21, 2026).
{ config, pkgs, ... }:
{
  imports = [ ./hardware-configuration.nix ./extras.nix ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  virtualisation.hypervGuest.enable = true;
  networking.hostName = "vm";
  networking.useDHCP = false;
  networking.interfaces.eth0.ipv4.addresses = [ { address = "192.168.100.10"; prefixLength = 24; } ];
  networking.defaultGateway = "192.168.100.1";
  networking.nameservers = [ "1.1.1.1" "9.9.9.9" ];
  networking.firewall.allowedTCPPorts = [ 22 ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  networking.firewall.allowedUDPPorts = [ config.services.tailscale.port ];
  users.users.vm = { isNormalUser = true; extraGroups = [ "wheel" "docker" ]; };
  services.openssh = { enable = true; settings.PermitRootLogin = "no"; };
  services.tailscale.enable = true;
  virtualisation.docker.enable = true;
  security.sudo.wheelNeedsPassword = false;
  environment.systemPackages = with pkgs; [ rsync vim htop ];
  fileSystems."/mnt/backup" = {
    device = "/dev/disk/by-uuid/9e0a2469-3e12-4cda-871b-1bb91a782ead"; fsType = "btrfs";
    options = [ "nofail" "x-systemd.device-timeout=10s" ];
  };
  system.stateVersion = "26.11";
}
