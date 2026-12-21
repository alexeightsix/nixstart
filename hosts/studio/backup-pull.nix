# Hourly pull backup: the VM rsyncs ~/dev from each host below into
# /mnt/backup/hosts/<host>/dev/. Hosts that are offline are skipped (not an error).
{ pkgs, lib, ... }:
let
  # name = Tailscale/MagicDNS host name, user = login on that host.
  hosts = [
    { name = "xps"; user = "alex"; }
  ];
  specs = lib.concatMapStringsSep " " (h: "${h.name}:${h.user}") hosts;
  sshOpts = "-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new";
  script = pkgs.writeShellScript "backup-pull" ''
    set -u
    export PATH=${lib.makeBinPath [ pkgs.rsync pkgs.openssh pkgs.coreutils pkgs.util-linux ]}
    mountpoint -q /mnt/backup || { echo "backup drive not mounted, skipping"; exit 0; }
    rc=0
    for spec in ${specs}; do
      host=''${spec%%:*}; user=''${spec#*:}
      if ! ssh ${sshOpts} "$user@$host" true 2>/dev/null; then
        echo "$host: offline or unreachable, skipping"; continue
      fi
      dest=/mnt/backup/hosts/$host/dev/
      mkdir -p "$dest"
      echo "$host: syncing ~/dev -> $dest"
      rsync -aH --partial --timeout=300 --stats -e "ssh ${sshOpts}" \
        --exclude=node_modules/ --exclude=target/ --exclude=.direnv/ \
        --exclude=result --exclude='result-*' --exclude=.cache/ \
        "$user@$host:dev/" "$dest"
      r=$?
      if [ $r -ne 0 ] && [ $r -ne 24 ]; then echo "$host: rsync failed ($r)"; rc=1; fi
    done
    exit $rc
  '';
in {
  systemd.tmpfiles.rules = [ "d /mnt/backup/hosts 0755 studio users -" ];
  systemd.services.backup-pull = {
    description = "Pull ~/dev from tailnet hosts to the backup drive";
    after = [ "network-online.target" "tailscaled.service" ];
    wants = [ "network-online.target" ];
    serviceConfig = { Type = "oneshot"; User = "studio"; ExecStart = script; };
  };
  systemd.timers.backup-pull = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "hourly"; Persistent = true; RandomizedDelaySec = "5m"; };
  };
}
