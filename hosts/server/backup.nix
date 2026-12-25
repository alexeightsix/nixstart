# The backup drive. Machines push to it, each into hosts/<host> (the laptop:
# packages/backup-dev). The server backs itself up to hosts/server, below.
{ lib, pkgs, ... }:
let
  # Daily: /home/server and /root mirrored into hosts/server/current (a btrfs
  # subvolume), then a read-only snapshot of it in hosts/server/snapshots/<time>.
  # The mirror deletes what was deleted here, so the snapshots are what undo a
  # deletion; the last 30 are kept. Excluded: caches and build output, and
  # ~/codex-desktop-sessions, which was copied from this same drive.
  backupServer = pkgs.writeShellApplication {
    name = "backup-server";
    runtimeInputs = with pkgs; [
      rsync
      btrfs-progs
      coreutils
      util-linux
    ];
    text = ''
      root=/mnt/backup/hosts/server
      # Never onto the bare mount point: that would fill the system disk.
      mountpoint -q /mnt/backup || { echo "backup-server: /mnt/backup is not mounted" >&2; exit 1; }
      install -d -o 1000 -g 100 -m 0755 "$root" "$root/snapshots"
      [ -d "$root/current" ] || btrfs subvolume create "$root/current"

      excludes=(
        --exclude=.cache/ --exclude=go/pkg/ --exclude=.npm/
        --exclude=node_modules/ --exclude=target/
      )
      rsync -aHAX --delete --delete-excluded --stats "''${excludes[@]}" \
        --exclude=/codex-desktop-sessions/ \
        /home/server/ "$root/current/home-server/"
      rsync -aHAX --delete --delete-excluded --stats "''${excludes[@]}" \
        /root/ "$root/current/root/"

      btrfs subvolume snapshot -r "$root/current" "$root/snapshots/$(date -u +%Y-%m-%dT%H%M%SZ)"

      # Keep the newest 30 (the names sort by time).
      mapfile -t old < <(find "$root/snapshots" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | head -n -30)
      for s in "''${old[@]}"; do
        btrfs subvolume delete "$root/snapshots/$s"
      done
    '';
  };
in
{
  systemd.services.backup-server = {
    description = "Back up /home/server and /root to the backup drive";
    unitConfig.ConditionPathIsMountPoint = "/mnt/backup";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe backupServer;
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };
  systemd.timers.backup-server = {
    description = "Back up the server daily";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "30min";
    };
  };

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
