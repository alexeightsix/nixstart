# studio, the VM: NixOS Hyper-V guest on the desktop, root@studio over Tailscale.
# Deployed from the laptop: nixos-rebuild switch --flake ~/nixstart#studio --target-host root@studio
# (its /etc/nixos is retired; edit here).
{ config, rev ? null, ... }:
{
  # The nixstart commit deployed, for `nixos-version --json` ("<rev>-dirty"
  # when deployed from uncommitted changes).
  system.configurationRevision = rev;
  imports = [ ./hardware-configuration.nix ./extras.nix ./brief.nix ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  networking.hostName = "studio";
  networking.useDHCP = false;
  networking.interfaces.eth0.ipv4.addresses = [ { address = "192.168.100.10"; prefixLength = 24; } ];
  networking.defaultGateway = "192.168.100.1";
  networking.nameservers = [ "1.1.1.1" "9.9.9.9" ];
  networking.firewall.allowedTCPPorts = [ 22 ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  networking.firewall.allowedUDPPorts = [ config.services.tailscale.port ];
  users.users.studio = { isNormalUser = true; uid = 1000; extraGroups = [ "wheel" "docker" ]; };
  services.openssh = { enable = true; settings.PermitRootLogin = "no"; };
  services.tailscale.enable = true;
  virtualisation.docker.enable = true;
  security.sudo.wheelNeedsPassword = false;
  # Backups are pushed here, each host into hosts/<host> (the laptop:
  # packages/backup-dev, owned studio). Nothing on studio pulls them.
  systemd.tmpfiles.rules = [ "d /mnt/backup/hosts 0755 studio users -" ];
  fileSystems."/mnt/backup" = {
    device = "/dev/disk/by-uuid/9e0a2469-3e12-4cda-871b-1bb91a782ead"; fsType = "btrfs";
    options = [ "nofail" "x-systemd.device-timeout=10s" ];
  };
  # The Signal briefing bot. Its code is the working repo /root/brief, built by
  # the agents in herdr there; the vault comes from the laptop (vault-sync.nix).
  services.brief = {
    enable = true;
    signal.enable = true;
    repoDir = "/root/brief";
    secretsDir = "/root/brief/secrets";
    schedule = [ "*-*-* 08,12,16,20:00:00 America/Toronto" ];
  };
  system.stateVersion = "26.11";
}
