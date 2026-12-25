# The Samsung 850 EVO 250 GB: exFAT (GPT, one partition, label SAMSUNG), so
# it also works plugged straight into the Mac. Mounted at /mnt/samsung and
# shared read-write over Tailscale as smb://server/samsung, which the Mac
# mounts at login (hosts/studio/samsung.nix). Same Samba login as the backup
# share: `server`, set with `sudo smbpasswd -a server`.
{ ... }:
{
  # The server still starts without it. exFAT has no owners, so every file is
  # server's.
  fileSystems."/mnt/samsung" = {
    device = "/dev/disk/by-uuid/6FFE-DE22";
    fsType = "exfat";
    options = [
      "nofail"
      "x-systemd.device-timeout=10s"
      "uid=1000"
      "gid=100"
      "umask=022"
    ];
  };

  # systemd makes the bare mount point root's (0755), so when the drive is
  # missing, Samba (as server) can't write onto the system disk instead.

  # The global settings (Tailscale only, SMB3) are in backup.nix.
  services.samba.settings.samsung = {
    path = "/mnt/samsung";
    "read only" = "no";
    writable = "yes";
    browseable = "yes";
    "valid users" = "server";
    "force user" = "server";
    "force group" = "users";
    # exFAT has no extended attributes; the Mac keeps its metadata in ._ files.
    "ea support" = "no";
  };
}
