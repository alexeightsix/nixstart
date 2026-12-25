# The backup drive. Machines push to it, each into hosts/<host> (the laptop:
# packages/backup-dev); nothing on the server pulls.
_: {
  # The server still starts without it.
  fileSystems."/mnt/backup" = {
    device = "/dev/disk/by-uuid/9e0a2469-3e12-4cda-871b-1bb91a782ead";
    fsType = "btrfs";
    options = [
      "nofail"
      "x-systemd.device-timeout=10s"
    ];
  };
  systemd.tmpfiles.rules = [ "d /mnt/backup/hosts 0755 server users -" ];

  # Read-only share of it, over Tailscale only: smb://server/backup, as `server`.
  # Its password is set once, on the server: sudo smbpasswd -a server
  services.samba = {
    enable = true;
    openFirewall = false;
    nmbd.enable = false;
    settings = {
      global = {
        "server min protocol" = "SMB3";
        "hosts allow" = "100.64.0.0/10 127.0.0.1";
        "hosts deny" = "0.0.0.0/0";
        "map to guest" = "never";
        "load printers" = "no";
        "disable spoolss" = "yes";
      };
      backup = {
        path = "/mnt/backup";
        "read only" = "yes";
        writable = "no";
        browseable = "yes";
        "valid users" = "server";
      };
    };
  };
}
