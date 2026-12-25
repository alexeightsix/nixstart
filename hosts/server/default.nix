# server: the always-on machine without a screen, root@server over Tailscale.
# SSH, Docker, Rex, the laptop's zsh, agents' Rust builds, backups and the brief bot.
#
# README.md has the install and how to apply changes.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./hardware.nix
    ./tools.nix
    ./backup.nix
    ./brief.nix
    (import ../common/creds.nix "server")
    ../common/ssh.nix
    ../common/zsh.nix
    ../../system/boot/loader.nix
    ../../system/services/openssh.nix # keys only, closed to the home network
  ];

  # Always on.
  systemd.targets = lib.genAttrs [ "sleep" "suspend" "hibernate" "hybrid-sleep" ] (_: {
    enable = false;
  });

  # The network cable, by DHCP. Nothing is open to the home network: everything,
  # SSH included, comes in over Tailscale. root@server is Tailscale's own SSH.
  services.tailscale.enable = true;
  networking.firewall = {
    trustedInterfaces = [ "tailscale0" ];
    allowedUDPPorts = [ config.services.tailscale.port ];
  };

  users.defaultUserShell = pkgs.zsh;
  users.users.server = {
    isNormalUser = true;
    uid = 1000;
    extraGroups = [
      "wheel"
      "docker"
    ];
    # For the first login, at the machine itself; then run `passwd`.
    initialPassword = "changeme";
  };
  security.sudo.wheelNeedsPassword = false;

  nixstart.languageTools = false; # tools.nix has the few it needs

  # Agents' builds can spike, so memory swaps instead of something being killed.
  # Low swappiness: only when memory is really short.
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 4 * 1024;
    }
  ];
  boot.kernel.sysctl."vm.swappiness" = 10;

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
