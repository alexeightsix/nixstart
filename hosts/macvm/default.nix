# The laptop's desktop in a Parallels VM on the Mac mini: all of ./system and
# ./home, without the XPS's hardware (hosts/laptop/xps13.nix) and without what
# has no ARM Linux build.
{ lib, ... }:
let
  # No aarch64-linux build: installed as an empty package instead.
  noArm = [
    "claude-desktop"
    "discord"
    "hex-bin"
    "opencode-desktop"
    "slack"
    "via"
    "zoom-us"
  ];
in
{
  imports = [ ./hardware.nix ];

  # backup-dev too: it would mirror this VM's ~/dev over the laptop's backup.
  nixpkgs.overlays = lib.mkAfter [
    (_: prev: lib.genAttrs (noArm ++ [ "backup-dev" ]) (_: prev.emptyDirectory))
  ];

  # Parallels Tools: screen size, clipboard and shared folders.
  hardware.parallels.enable = true;

  # First login only, as on the laptop: run `passwd`.
  nixstart.system.user.initialPassword = "changeme";

  # The Mac has the radios, the battery and the mouse.
  hardware.bluetooth.enable = lib.mkForce false;
  systemd.services.wifi-radio-off.enable = false;
  services.ratbagd.enable = lib.mkForce false;
  services.pipewire.alsa.support32Bit = lib.mkForce false; # x86 only

  # The laptop's build limits are sized for its 8 cores and 32 GB.
  systemd.services.nix-daemon.serviceConfig = {
    AllowedCPUs = lib.mkForce "";
    MemoryHigh = lib.mkForce "infinity";
    MemoryMax = lib.mkForce "infinity";
  };

  home-manager.users.alex = {
    nixstart.home = {
      desktop = {
        weather.enable = true;
        hibernateAfter = null;
      };
      # Not "android": its SDK is x86 only.
      languages = [
        "go"
        "node"
        "python"
        "rust"
        "lua"
      ];
      databases = true;
      agents = true;
    };

    programs.hex.enable = lib.mkForce false;
    programs.rex-wine.enable = lib.mkForce false;

    # Never from here: both mirror this machine's folders over the laptop's
    # copies on the server.
    systemd.user.timers.backup-dev = lib.mkForce { };
    systemd.user.services.backup-dev = lib.mkForce { };
    systemd.user.timers.vault-sync = lib.mkForce { };
    systemd.user.services.vault-sync = lib.mkForce { };
    systemd.user.services.batsignal = lib.mkForce { };
  };
}
