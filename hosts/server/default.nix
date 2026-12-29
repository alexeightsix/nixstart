# server: the always-on machine without a screen, root@server over Tailscale.
# SSH, Docker, Orbs, Rex, the laptop's zsh, agents' Rust builds, backups and the brief bot.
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
    ./usage-tools.nix # agentsview and claude-monitor: not in tools.nix, which the orbs share
    ./openlit.nix # what the agents in the orbs use
    ./backup.nix
    ./samsung.nix
    ./brief.nix
    ./orb.nix
    ./orbs-socat.nix # the orbs daemon: web links find socat in the system closure, until the orbs input has it
    ./agents.nix
    ./ram-rgb.nix # the RAM lighting follows the dark in Montreal
    ./server-metrics.nix # node_exporter on a local socket, for the Mac's menu bar
    (import ../common/creds.nix "server")
    ../common/ssh.nix
    ../common/zsh.nix
    (import ../common/caches.nix "/home/server/.cache/orbs")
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

  virtualisation.docker.enable = true;

  # A browser for agents on the server (screenshots, headless runs). Not in tools.nix: the orbs share it.
  environment.systemPackages = [ pkgs.google-chrome ];

  # No screen manager, so the console logs straight in as server: the way in
  # at the machine itself, or when the network is down. Nothing else waits on
  # a login: Rex and the other user services start at boot (linger,
  # tools.nix), and nothing on the disk is encrypted, so after a power cut it
  # comes back with no one there. The BIOS has to power it on again by itself
  # (MSI: Settings > Advanced > Power Management > Restore after AC Power Loss
  # = Power On).
  services.getty.autologinUser = "server";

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
