# backup-dev: back up ~/dev from this laptop to the VM's backup drive.
#
# One way: laptop -> VM (root@vm). Nothing comes back here, and nothing
# already on the VM is ever changed or deleted. Each run is a new dated
# snapshot,
#   /mnt/backup/hosts/xps/dev/2026-12-21_101500/
# with `latest` pointing at the newest. Files that did not change since the
# last snapshot are hard links to it, so a snapshot costs only what changed.
# A run is written to .<stamp>.partial and renamed when complete, so every
# snapshot is a whole one; a failed run's partial folder (only ever that
# run's own) is removed. The folder holds this backup and nothing else.
# Excludes and owner (vm:users) are those of the VM's pull job
# (/etc/nixos/backup-pull.nix).
#
# Every run leaves its result where the control panel's Backup tab (and
# anything else) reads it, in $XDG_STATE_HOME/backup-dev:
#   status.json    the last run: state (running, ok, failed), times, counts
#   history.jsonl  one line per finished run, the newest last (200 kept)
#   last.log       rsync's output from the last run
# A second run while one is going exits at once.

host=${BACKUP_DEV_HOST:-root@vm}
src=${BACKUP_DEV_SRC:-$HOME/dev}
root=${BACKUP_DEV_ROOT:-/mnt/backup/hosts/xps/dev}
state=${XDG_STATE_HOME:-$HOME/.local/state}/backup-dev
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=10)

mkdir -p "$state"
exec 9> "$state/lock"
if ! flock -n 9; then
  echo "backup-dev: a backup is already running" >&2
  exit 0
fi

started=$(date +%s)
started_local=$(date '+%a %-d %b %H:%M')
stamp=$(date '+%Y-%m-%d_%H%M%S')
snapshot=$root/$stamp
partial=$root/.$stamp.partial
snap_done=

# status.json, written whole and renamed into place, so a reader never sees
# half of it. Arguments: state, message, then (when finished) exit code.
write_status() {
  local st=$1 msg=$2 code=${3:-null} finished=null finished_local='' duration=null
  if [ "$st" != running ]; then
    finished=$(date +%s)
    finished_local=$(date '+%a %-d %b %H:%M')
    duration=$((finished - started))
  fi
  jq -n \
    --arg state "$st" --arg message "$msg" \
    --arg source "$src" --arg destination "$host:$root" --arg snapshot "$snap_done" \
    --argjson started "$started" --arg started_local "$started_local" \
    --argjson finished "$finished" --arg finished_local "$finished_local" \
    --argjson duration "$duration" --argjson exit "$code" \
    --argjson files_total "${files_total:-null}" --argjson files_sent "${files_sent:-null}" \
    --argjson bytes_total "${bytes_total:-null}" --argjson bytes_sent "${bytes_sent:-null}" \
    '{state: $state, message: $message, source: $source, destination: $destination,
      snapshot: (if $snapshot == "" then null else $snapshot end),
      started: $started, started_local: $started_local,
      finished: $finished, finished_local: $finished_local, duration: $duration, exit: $exit,
      files_total: $files_total, files_sent: $files_sent,
      bytes_total: $bytes_total, bytes_sent: $bytes_sent}' > "$state/status.json.tmp"
  mv "$state/status.json.tmp" "$state/status.json"
  if [ "$st" != running ]; then
    jq -c . "$state/status.json" >> "$state/history.jsonl"
    tail -n 200 "$state/history.jsonl" > "$state/history.jsonl.tmp"
    mv "$state/history.jsonl.tmp" "$state/history.jsonl"
  fi
}

# One number from rsync's --stats, digits only ("1,234 bytes" -> 1234).
stat() {
  local n
  n=$(grep -m1 "^$1:" "$state/last.log" | sed 's/^[^:]*: *//; s/ .*//; s/,//g')
  case $n in '' | *[!0-9]*) echo null ;; *) echo "$n" ;; esac
}

finish() {
  write_status "$1" "$2" "${3:-null}"
  echo "backup-dev: $2" >&2
  [ "$1" = ok ]
}

write_status running "Backing up $src"
: > "$state/last.log"

if [ ! -d "$src" ]; then
  finish failed "$src does not exist" 1
  exit 1
fi

# On the VM, before copying: the backup drive is mounted (not the bare mount
# point, which would fill the VM's own disk); folders are made only when
# missing, owned by vm as the pull job's would be, and none is changed; the
# new snapshot's name is free. Prints the newest snapshot, for --link-dest.
prepare='
set -e
root=$1 stamp=$2
mountpoint -q /mnt/backup
for d in /mnt/backup/hosts/xps "$root"; do
  [ -d "$d" ] || install -d -o vm -g users -m 0755 "$d"
done
if [ -e "$root/$stamp" ] || [ -e "$root/.$stamp.partial" ]; then
  echo "$root/$stamp already exists" >&2
  exit 1
fi
if [ -L "$root/latest" ] && [ -d "$root/latest/" ]; then readlink "$root/latest"; fi
'
if ! latest=$(ssh "${ssh_opts[@]}" "$host" bash -c "$(printf '%q' "$prepare")" _ "$root" "$stamp" 2>> "$state/last.log"); then
  if ssh "${ssh_opts[@]}" "$host" true 2> /dev/null; then
    finish failed "The VM's backup drive (/mnt/backup) is not ready: $(tail -n 1 "$state/last.log")" 1
  else
    finish failed "The VM ($host) is not reachable" 1
  fi
  exit 1
fi

# -a keeps times and modes, -H hard links. --link-dest links unchanged files
# to the newest snapshot instead of copying them (the path is relative to
# the new folder). Excludes are the pull job's: build output and caches.
link=()
[ -n "$latest" ] && link=(--link-dest="../$latest")
rsync -aH --timeout=300 --stats --chown=vm:users "${link[@]}" \
  -e "ssh ${ssh_opts[*]}" \
  --exclude=node_modules/ --exclude=target/ --exclude=.direnv/ \
  --exclude=result --exclude='result-*' --exclude=.cache/ \
  "$src/" "$host:$partial/" >> "$state/last.log" 2>&1
code=$?

files_total=$(stat "Number of files")
files_sent=$(stat "Number of regular files transferred")
bytes_total=$(stat "Total file size")
bytes_sent=$(stat "Total transferred file size")

# Complete (24 is files that vanished mid-run, the rest copied): the partial
# folder becomes the snapshot and `latest` moves to it. Otherwise it goes.
if [ "$code" = 0 ] || [ "$code" = 24 ]; then
  if ssh "${ssh_opts[@]}" "$host" \
    "mv -T '$partial' '$snapshot' && ln -sfn '$stamp' '$root/.latest.new' && mv -T '$root/.latest.new' '$root/latest'" \
    >> "$state/last.log" 2>&1; then
    snap_done=$snapshot
  else
    code=1
  fi
fi
if [ -z "$snap_done" ]; then
  ssh "${ssh_opts[@]}" "$host" "rm -rf -- '$partial'" >> "$state/last.log" 2>&1
fi

case $code in
  0) finish ok "Backed up to $stamp" 0 ;;
  24) finish ok "Backed up to $stamp (some files changed while it ran)" 24 ;;
  *)
    finish failed "Backup failed (rsync exit $code): $(grep -iE 'error|denied|failed' "$state/last.log" | tail -n 1)" "$code"
    exit "$code"
    ;;
esac
