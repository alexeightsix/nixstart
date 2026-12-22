# vm: NixOS Hyper-V guest on studio (the desktop), root@vm over Tailscale.
# Deployed from the laptop: nixos-rebuild switch --flake ~/nixstart#vm --target-host root@vm
# (its /etc/nixos is retired; edit here).
{ config, rev ? null, ... }:
{
  # The nixstart commit deployed, for `nixos-version --json` ("<rev>-dirty"
  # when deployed from uncommitted changes).
  system.configurationRevision = rev;
  imports = [ ./hardware-configuration.nix ./tools.nix ./zsh.nix ./brief.nix ./samba.nix ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  networking.hostName = "vm";
  networking.useDHCP = false;
  networking.interfaces.eth0.ipv4.addresses = [ { address = "192.168.100.10"; prefixLength = 24; } ];
  networking.defaultGateway = "192.168.100.1";
  networking.nameservers = [ "1.1.1.1" "9.9.9.9" ];
  networking.firewall.allowedTCPPorts = [ 22 ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  networking.firewall.allowedUDPPorts = [ config.services.tailscale.port ];
  users.users.vm = { isNormalUser = true; uid = 1000; extraGroups = [ "wheel" "docker" ]; };
  # The account was `studio` until December 2026, with the same uid. Its home
  # moves once, before the new account would get an empty one. Remove this once
  # the VM has been deployed.
  system.activationScripts.moveStudioHome.text = ''
    if [ -d /home/studio ] && [ ! -e /home/vm ]; then
      mv /home/studio /home/vm
    fi
  '';
  system.activationScripts.users.deps = [ "moveStudioHome" ];
  services.openssh = { enable = true; settings.PermitRootLogin = "no"; };
  services.tailscale.enable = true;
  virtualisation.docker.enable = true;
  # Agents and rustc share 12 GB at most, so a spike swaps instead of getting
  # something killed. Low swappiness: only when memory is really short.
  swapDevices = [ { device = "/var/lib/swapfile"; size = 8 * 1024; } ];
  boot.kernel.sysctl."vm.swappiness" = 10;
  security.sudo.wheelNeedsPassword = false;
  # Backups are pushed here, each host into hosts/<host> (the laptop:
  # packages/backup-dev, owned vm). Nothing on the VM pulls them.
  systemd.tmpfiles.rules = [ "d /mnt/backup/hosts 0755 vm users -" ];
  fileSystems."/mnt/backup" = {
    device = "/dev/disk/by-uuid/9e0a2469-3e12-4cda-871b-1bb91a782ead"; fsType = "btrfs";
    options = [ "nofail" "x-systemd.device-timeout=10s" ];
  };
  # The brief bot: a timer that runs /root/brief as root, with root's Claude login.
  services.brief = {
    enable = true;
    user = "root";
    group = "root";
    createUser = false;
    home = "/root";
    repoDir = "/root/brief";
    secretsDir = "/root/brief/secrets";
    signal.enable = true;
  };
  system.stateVersion = "26.11";
}
