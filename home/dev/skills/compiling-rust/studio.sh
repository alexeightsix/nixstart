#!/usr/bin/env bash
# Run one command on studio (root@studio, the VM), on a fresh copy of a checkout, then
# clean up, whatever happens.
#
#   studio.sh [-r <repo>] [--keep] [--] <command…>
#   studio.sh --sweep
#
# - The copy is the repo's working tree as it stands (tracked files plus new
#   ones git does not ignore; no .git), in /root/work/<id> on studio. Use
#   flake refs as "path:$PWD#…" there: the copy is not a git checkout.
# - The command runs from that folder in its own systemd scope, with flakes
#   on, so every process it starts (servers, GUIs under xvfb-run, builds)
#   belongs to the run.
# - On exit, on failure and on Ctrl-C alike, the scope is stopped (killing
#   anything still running) and the folder deleted, with any result links in
#   it. Each run also sweeps what an earlier run left when it was killed
#   outright: work folders older than a day and their scopes. When studio's
#   disk is over 80% full, the Nix store is garbage-collected.
# - --keep leaves the folder (not the processes) for a follow-up run to read;
#   name it with STUDIO_RUN_ID=<id> to reuse it, and the next run without --keep
#   removes it.
# - --sweep only does the sweep, plus every work folder and scope there is,
#   and garbage-collects studio's store: the end-of-task cleanup.
set -euo pipefail

host=${NIXSTART_STUDIO:-root@studio}
repo=${HOME}/nixstart
keep=
sweep_all=

while [ $# -gt 0 ]; do
  case $1 in
    -r) repo=$2; shift 2 ;;
    --keep) keep=1; shift ;;
    --sweep) sweep_all=1; shift ;;
    --) shift; break ;;
    *) break ;;
  esac
done

ssh_vm() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" "$@"; }

# Stale runs (older than a day, or all with --sweep), and the disk check.
sweep() {
  local age=$1
  ssh_vm bash -s -- "$age" <<'EOF'
age=$1
mkdir -p /root/work
for d in /root/work/*/; do
  [ -d "$d" ] || continue
  id=$(basename "$d")
  if [ "$age" = all ] || [ -n "$(find "$d" -maxdepth 0 -mmin +1440)" ]; then
    systemctl stop "agent-$id.scope" 2>/dev/null || true
    rm -rf -- "$d"
    echo "studio: removed stale run $id" >&2
  fi
done
if [ "$age" = all ]; then
  for s in $(systemctl list-units --plain --no-legend 'agent-*.scope' | awk '{print $1}'); do
    systemctl stop "$s" || true
    echo "studio: stopped $s" >&2
  done
fi
use=$(df --output=pcent / | tail -1 | tr -dc 0-9)
if [ "$age" = all ]; then
  # The end of a task: every build it made goes, Rust's above all.
  echo "studio: collecting garbage" >&2
  nix-collect-garbage 2>&1 | tail -n 1 >&2
elif [ "$use" -gt 80 ]; then
  echo "studio: disk ${use}% full, collecting garbage" >&2
  nix-collect-garbage > /dev/null
fi
EOF
}

if [ -n "$sweep_all" ]; then
  sweep all
  exit 0
fi

[ $# -gt 0 ] || { echo "usage: studio.sh [-r repo] [--keep] [--] <command…> | studio.sh --sweep" >&2; exit 2; }

repo=$(git -C "$repo" rev-parse --show-toplevel)
id=${STUDIO_RUN_ID:-$(date +%Y%m%d-%H%M%S)-$$}
case $id in *[!A-Za-z0-9._-]*) echo "studio: bad STUDIO_RUN_ID" >&2; exit 2 ;; esac
dir=/root/work/$id

cleanup() {
  local rc=$?
  trap - EXIT INT TERM HUP
  ssh_vm "systemctl stop agent-$id.scope 2>/dev/null; true" || true
  if [ -z "$keep" ]; then
    ssh_vm "rm -rf -- '$dir'" || echo "studio: could not remove $dir; run studio.sh --sweep" >&2
  else
    echo "studio: kept $dir (STUDIO_RUN_ID=$id); studio.sh --sweep removes it" >&2
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

sweep 1day

# The working tree, without .git: tracked and new files, skipping deleted ones.
ssh_vm "mkdir -p '$dir'"
git -C "$repo" ls-files -z --cached --others --exclude-standard --deduplicate |
  (cd "$repo" && tar --null -T - --ignore-failed-read -cf - 2>/dev/null) |
  ssh_vm "tar -xf - -C '$dir'"

echo "studio: $id in $dir" >&2
# The command, quoted as given, in its own scope with flakes on.
cmd=$(printf '%q ' "$@")
ssh_vm "cd '$dir' && systemd-run --scope --quiet --collect --unit='agent-$id' \
  env NIX_CONFIG='experimental-features = nix-command flakes' bash -lc $(printf '%q' "$cmd")"
