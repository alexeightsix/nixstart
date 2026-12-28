#!/usr/bin/env bash
# Run a command fully isolated (bubblewrap): no network (own net namespace, only lo), empty tmpfs over /home /run /var /tmp
# (so no shared project registry, no live Rex socket, no profile, no credentials can be seen), only the read-only Nix
# store and /etc, plus ONE writable directory: this candidate's folder. Every env var is cleared and set here.
#   tests/sandbox.sh [--host NAME] CMD...      (NAME: the sandbox's hostname, default sbx-host)
# Fails closed: if bwrap is missing or the probe inside sees a socket, /var/cache/shared or a network device, it stops.
set -u
HOSTN=sbx-host
[ "${1:-}" = --host ] && { HOSTN=$2; shift 2; }
C=$(cd "$(dirname "$0")/.." && pwd)
command -v bwrap >/dev/null || { echo "STOP: bwrap missing, isolation cannot be guaranteed" >&2; exit 97; }
case $C in / | /home | /home/* | /var | /var/* | /run | /run/* | /tmp | /nix/*)
  # the one writable bind must be a throwaway copy (e.g. under /tmp), never a home, a state dir or the store
  echo "STOP: refusing to bind $C writable; copy the candidate to a temp dir" >&2; exit 97 ;;
esac
W=$C/.sbx; rm -rf "$W"; mkdir -p "$W/home" "$W/tmp"; chmod 700 "$W" "$W/home" "$W/tmp"
args=(--ro-bind /nix /nix --ro-bind /etc /etc --ro-bind /bin /bin --ro-bind /usr /usr
  --tmpfs /run --ro-bind /run/current-system /run/current-system
  --tmpfs /home --tmpfs /var --tmpfs /tmp --bind "$C" "$C" --dev /dev --proc /proc
  --unshare-all --hostname "$HOSTN" --die-with-parent --new-session --clearenv
  --setenv PATH /run/current-system/sw/bin --setenv HOME "$W/home" --setenv TMPDIR "$W/tmp"
  --setenv LANG C.UTF-8 --setenv LC_ALL C.UTF-8 --setenv TERM xterm-256color
  --setenv XDG_CACHE_HOME "$W/home/.cache" --setenv XDG_CONFIG_HOME "$W/home/.config" --setenv XDG_STATE_HOME "$W/home/.state"
  --setenv XDG_DATA_HOME "$W/home/.data" --setenv XDG_RUNTIME_DIR "$W/run"
  --setenv AGENT_PICKER_PROJECTS "$W/none/list.json" --setenv AGENT_PICKER_CLAIMS "$W/none/claims"
  --setenv AGENT_PICKER_URL "$C/tests/fixtures/neon-studio.json" --setenv AGENT_PICKER_CACHE "$W/pcache"
  --setenv AGENT_PICKER_CLAUDE false --setenv AGENT_PICKER_NEON false --setenv AGENT_PICKER_CODEX false
  --chdir "$C")
probe='set -u
s=$(find / \( -path /proc -o -path /sys -o -path /nix \) -prune -o -type s -print 2>/dev/null | grep -v "^'"$C"'/" | head -3)
[ -z "$s" ] || { echo "STOP: socket visible in sandbox: $s" >&2; exit 97; }
[ ! -e /var/cache/shared ] || { echo "STOP: /var/cache/shared visible" >&2; exit 97; }
n=$(tail -n +3 /proc/net/dev | cut -d: -f1 | tr -d " " | grep -vx lo)
[ -z "$n" ] || { echo "STOP: network device visible: $n" >&2; exit 97; }
exec "$@"'
exec bwrap "${args[@]}" bash -c "$probe" sbx "$@"
