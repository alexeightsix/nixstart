# The account, locale, SSH and Nix settings follow github.com/alexeightsix/nixstart.
{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  # Hyper-V generation 2 VM. Labels are set by install.sh.
  virtualisation.hypervGuest.enable = true;
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 3;
  boot.loader.efi.canTouchEfiVariables = true;
  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/BOOT";
    fsType = "vfat";
    options = [ "umask=0077" ];
  };
  zramSwap.enable = true;

  networking.hostName = "nix-vm";
  time.timeZone = "America/Toronto";
  i18n.defaultLocale = "en_CA.UTF-8";

  users.groups.alex.gid = 1000;
  users.users.alex = {
    isNormalUser = true;
    uid = 1000;
    group = "alex";
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keyFiles = [ ./authorized-key.pub ];
  };

  # The account has no password: SSH takes the key, and the VM's own console
  # (only reachable from this PC) logs in by itself.
  security.sudo.wheelNeedsPassword = false;
  services.getty.autologinUser = "alex";

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    # Collect garbage before the VM's disk fills up.
    min-free = 5 * 1024 * 1024 * 1024;
    max-free = 20 * 1024 * 1024 * 1024;
  };
  nix.gc = {
    automatic = true;
    options = "--delete-older-than 30d";
  };

  system.stateVersion = "26.11";
}
