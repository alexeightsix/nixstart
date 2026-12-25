# backup-dev: back up ~/dev from this machine to the server, with rsync.
#
# One way: this machine -> the server (root@server), into
#   /mnt/backup/hosts/<this machine's hostname>/dev/
# New files are added and changed ones overwritten; nothing on the server is
# ever deleted (no --delete: a file removed here stays there), and nothing
# comes back. The folder holds this backup and nothing else. Build output and
# caches are left out; files are owned by its user (1000:100) there.
#
# The record is rsync's own log, $XDG_STATE_HOME/backup-dev/rsync.log: its
# --stats for each run, between two lines of this script's,
#   2026/12/21 10:00:00 [4242] backup-dev: started @1797872400
#   …rsync's lines…
#   2026/12/21 10:00:09 [4242] backup-dev: finished @1797872409 exit 0
# and a "backup-dev: error:" line when it fails before rsync runs. The
# control panel's Backup tab reads it. A second run while one is going exits
# at once.

host=${BACKUP_DEV_HOST:-root@server}
src=${BACKUP_DEV_SRC:-$HOME/dev}
root=${BACKUP_DEV_ROOT:-/mnt/backup/hosts/$HOSTNAME/dev}
state=${XDG_STATE_HOME:-$HOME/.local/state}/backup-dev
log=$state/rsync.log
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=10)

mkdir -p "$state"
exec 9> "$state/lock"
if ! flock -n 9; then
  echo "backup-dev: a backup is already running" >&2
  exit 0
fi

# A line in rsync's own format, so the log reads as one.
note() {
  echo "$(date '+%Y/%m/%d %H:%M:%S') [$$] backup-dev: $*" >> "$log"
}

# The last 5000 lines are plenty (a run is about 20).
if [ -f "$log" ] && [ "$(wc -l < "$log")" -gt 6000 ]; then
  tail -n 5000 "$log" > "$log.tmp" && mv "$log.tmp" "$log"
fi

note "started @$(date +%s) $src -> $host:$root"

fail() {
  note "error: $1"
  note "finished @$(date +%s) exit $2"
  echo "backup-dev: $1" >&2
  exit "$2"
}

[ -d "$src" ] || fail "$src does not exist" 1

# On the server, before copying: the backup drive is mounted (not the bare mount
# point, which would fill the server's own disk), and the folders exist; they
# are made only when missing, owned by the server's user (1000) as the pull job's would be.
prepare='
set -e
root=$1
mountpoint -q /mnt/backup
for d in "${root%/*}" "$root"; do
  [ -d "$d" ] || install -d -o 1000 -g 100 -m 0755 "$d"
done
'
if ! out=$(ssh "${ssh_opts[@]}" "$host" bash -c "$(printf '%q' "$prepare")" _ "$root" 2>&1); then
  if ssh "${ssh_opts[@]}" "$host" true 2> /dev/null; then
    fail "the server's backup drive (/mnt/backup) is not ready${out:+: $out}" 1
  else
    fail "the server ($host) is not reachable" 1
  fi
fi

# -a keeps times and modes, -H hard links; --partial resumes a big file a
# dropped connection cut off. No --delete. Excludes are the pull job's:
# build output and caches. The log gets the stats and errors, not a line per
# file (--log-file-format=''); what rsync prints to stderr (ssh's errors) is
# added after, in the log's format.
err=$(rsync -aH --partial --timeout=300 --stats --chown=1000:100 \
  --log-file="$log" --log-file-format='' \
  -e "ssh ${ssh_opts[*]}" \
  --exclude=node_modules/ --exclude=target/ --exclude=.direnv/ \
  --exclude=result --exclude='result-*' --exclude=.cache/ \
  "$src/" "$host:$root/" 2>&1 > /dev/null)
code=$?
while IFS= read -r line; do
  [ -n "$line" ] && note "rsync: $line"
done <<< "$err"

# 24: files vanished while it ran (an editor's swap file, a build); the rest
# is backed up.
note "finished @$(date +%s) exit $code"
case $code in
  0 | 24) echo "backup-dev: backed up" >&2 ;;
  *)
    echo "backup-dev: rsync failed (exit $code); see $log" >&2
    exit "$code"
    ;;
esac
