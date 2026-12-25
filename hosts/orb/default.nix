# orb: every Linux machine in OrbStack on the Mac. The server's tools and shell,
# without its disks, backups and brief bot. orb.sh makes them, orb-<name>, and that is
# also its name on Tailscale.
{
  lib,
  modulesPath,
  pkgs,
  ...
}:
{
  imports = [
    "${modulesPath}/virtualisation/lxc-container.nix"
    ./orbstack.nix
    ../server/tools.nix
    ../common/ssh.nix
    ../common/zsh.nix
    ../../system/services/openssh.nix # keys only
  ];

  nixpkgs.hostPlatform = "aarch64-linux";

  # OrbStack names each machine.
  networking.hostName = lib.mkForce "";

  # Reached over Tailscale only, with the shared key (orb.sh). Not Tailscale's own SSH,
  # which asks for the browser now and then.
  services.openssh.enable = lib.mkForce true; # orbstack.nix turns it off
  services.tailscale.enable = true;

  # OrbStack's DNS to start with, in a file Tailscale can change: machines by name.
  environment.etc."resolv.conf".enable = lib.mkForce false;
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  networking = {
    dhcpcd.enable = false;
    useDHCP = false;
    useHostResolvConf = false;
  };
  systemd.network = {
    enable = true;
    networks."50-eth0" = {
      matchConfig.Name = "eth0";
      networkConfig = {
        DHCP = "ipv4";
        IPv6AcceptRA = true;
      };
      linkConfig.RequiredForOnline = "routable";
    };
  };

  # Without a ~/.zshrc, zsh asks how to set itself up.
  # Claude skips its welcome, and uses the shared login (orb.sh).
  systemd.tmpfiles.rules = [
    "C /etc/resolv.conf 0644 root root - /opt/orbstack-guest/etc/resolv.conf"
    "f /home/server/.zshrc 0644 server users -"
    "f /home/server/.claude.json 0600 server users - {\"hasCompletedOnboarding\":true}"
  ];
  programs.git.config.credential."https://github.com".helper = "!gh auth git-credential";

  # OrbStack logs in as this user, with the Mac's user ID.
  users.defaultUserShell = pkgs.zsh;
  users.users.server = {
    uid = 501;
    isSystemUser = true; # a normal user's ID starts at 1000
    group = "users";
    createHome = true;
    home = "/home/server";
    homeMode = "700";
    useDefaultShell = true;
    extraGroups = [
      "wheel"
      "docker"
      "orbstack"
    ];
  };
  users.mutableUsers = false;
  security.sudo.wheelNeedsPassword = false;

  systemd.suppressedSystemUnits = [ "sys-kernel-debug.mount" ]; # not allowed in a container

  virtualisation.docker.enable = true;
  environment.systemPackages = [ pkgs.dtach ]; # orb.sh: a shell that outlives its tab

  nixstart.languageTools = false; # tools.nix has the few it needs

  time.timeZone = "America/Toronto";
  system.stateVersion = "25.11";
}
