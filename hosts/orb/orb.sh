#!/bin/bash
# The Orb machines and their tabs in Rex. Rex's menu runs this (shared/dotfiles/rex/orbs.lua):
#
#   orb.sh open NAME      go to the machine's tab, making the machine if it's new
#   orb.sh destroy NAME   delete the machine and everything in it
#   orb.sh update NAME    apply the latest nixstart from GitHub
#   orb.sh list           the machines, one per line
#   orb.sh sync           give every running machine a tab (watch.lua runs it)
set -Eeuo pipefail
export PATH=/opt/homebrew/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin:/usr/bin:/bin
here=$(cd "$(dirname "$0")" && pwd)
self=$here/orb.sh
source "$here/config.sh"
base=nixos-base # built once; new machines are copies of it
session=Orbs

machines() { orb list -q "$@" | grep '^orb-' || true; }
exists() { orb info "$1" >/dev/null 2>&1; }
root() { local m=$1; shift; orb -m "$m" -u root -w / "$@"; }

# status STATE TEXT: the tab's spinner or mark in Rex. notify TEXT: a Mac notification.
status() { printf '\e]7501;state=%s:app=orb:msg=%s\e\\' "$1" "$(printf %s "$2" | base64)"; }
notify() { printf '\e]777;notify;Orb;%s\e\\' "$1"; }

update() {
  root "$1" env NIX_CONFIG="experimental-features = nix-command flakes" \
    nixos-rebuild switch --refresh --flake "${NIXSTART_FLAKE:-github:alexeightsix/nixstart}#orb"
}

create() {
  local rev built=$HOME/.local/state/orb-base
  if ! exists "$base"; then
    echo "First machine: building the base. This takes a few minutes, once."
    rm -f "$built"
    # Isolated: agents in it can't read the Mac's files or run commands on the Mac.
    orb create --isolated --user server nixos "$base"
  fi
  rev=$(git ls-remote https://github.com/alexeightsix/nixstart HEAD | cut -f1)
  if [[ $rev != "$(cat "$built" 2>/dev/null)" ]]; then
    orb start "$base" >/dev/null
    update "$base"
    mkdir -p "$(dirname "$built")"
    echo "$rev" >"$built"
  fi
  orb stop "$base" >/dev/null 2>&1 || true

  echo "Making $1..."
  orb clone "$base" "$1" >/dev/null
  orb config set "machine.$1.cpu" "$machine_cpu" >/dev/null
  orb config set "machine.$1.memory_mib" "$machine_memory" >/dev/null
  # Identities a copy must not share.
  root "$1" bash -c 'systemctl stop tailscaled; rm -rf /var/lib/tailscale/* /home/server/.local/{state,share}/rex /etc/machine-id; systemd-machine-id-setup >/dev/null 2>&1'
  orb restart "$1" >/dev/null
}

# With a Tailscale auth key in this file there is no link to approve.
tailnet() {
  local key=$HOME/.config/orb/tailscale-key up='until systemctl is-active -q tailscaled; do sleep 0.2; done; tailscale up --ssh --hostname="$1"'
  if [[ -s $key ]]; then
    root "$1" bash -c "umask 077; cat >/run/ts-key; $up --auth-key=file:/run/ts-key; rm -f /run/ts-key" -- "$1" <"$key" || true
  else
    status blocked "$1 needs its Tailscale link opened"
    notify "$1 needs its Tailscale link opened"
    echo "Open the link to put $1 on Tailscale, or press Ctrl+C to skip it."
    trap : INT
    root "$1" bash -c "$up" -- "$1" || true
    trap - INT
  fi
}

# A copy of ~/Creds, the shared logins (packages/creds), each time the tab opens. A copy,
# not a mount: what an agent writes there must not reach the other machines.
logins() {
  [[ -d $HOME/Creds/home ]] || return 0
  tar -C "$HOME/Creds" --exclude '.syncthing.*' --exclude '*.sync-conflict-*' --no-xattrs -cf - env home |
    orb -m "$1" -w /home/server bash -c 'umask 077; mkdir -p Creds .ssh; tar -xf - -C Creds; cp -r Creds/home/. .; rm -r Creds/home; chmod 700 .ssh'
}

# Runs in the machine's tab. dtach keeps the shell going when the tab closes.
enter() {
  if ! exists "$1"; then
    # Keeps the reason on screen if it fails.
    trap 'status error "'"$1"' failed"; notify "'"$1"' failed"; echo "Making '"$1"' failed. Press Enter to close."; read -r' ERR
    status working "Making $1"
    locked create "$1"
    tailnet "$1"
    status "done" "$1 is ready"
    notify "$1 is ready"
    trap - ERR
  fi
  logins "$1"
  exec orb -m "$1" -w /home/server dtach -A .orb-tab -r winch zsh -ic "$open; exec zsh"
}

session_id() { rex ls --json | jq -r --arg l "$session" 'first(.sessions[] | select(.label == $l) | .session_id) // empty'; }

# tab NAME FOCUS: the machine's tab, opened if it has none. Prints "session window".
tab() {
  local id window
  id=$(session_id)
  if [[ -z $id ]]; then
    rex new "$session" --window "$1" --json -- "$self" enter "$1" >/dev/null
    id=$(session_id)
  fi
  window=$(rex window ls -s "$id" --json | jq -r --arg l "$1" 'first(.windows[] | select(.label == $l) | .window_id) // empty')
  if [[ -z $window ]]; then
    window=$(rex run -s "$id" --focus="$2" --label "$1" --json -- "$self" enter "$1" | jq -r .window_id)
    # A tab without its name would be made again and again.
    rex window rename -s "$id" "$window" "$1" >/dev/null || { rex window close -s "$id" "$window"; return 1; }
  fi
  echo "$id $window"
}

# One of each function at a time, so a machine never gets two tabs.
locked() {
  local lock=${TMPDIR:-/tmp}/orb-$1.lock
  until /usr/bin/shlock -f "$lock" -p $$; do sleep 0.3; done
  "$@"
  rm -f "$lock"
}

# tabs NAME: that machine's tab, in front. Without a name, one for every running machine.
tabs() {
  local name
  if [[ -n ${1:-} ]]; then
    tab "$1" true
  elif [[ $(orb status 2>/dev/null) == Running ]]; then # asking for the list would start it
    for name in $(machines --running); do tab "$name" false >/dev/null; done
  fi
}

command=${1:-}
name=${2:-}
case $command in
list) machines; exit ;;
sync) locked tabs; exit ;;
open | enter | destroy | update) ;;
*) sed -n '2,9s/^# \{0,1\}//p' "$self"; exit 1 ;;
esac

[[ $name == orb-* ]] || name=orb-$name
[[ $name =~ ^orb-[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || { echo "Use small letters, digits and dashes." >&2; exit 1; }
case $command in
open) locked tabs "$name" ;;
enter) enter "$name" ;;
update) update "$name" ;;
destroy)
  root "$name" timeout 5 tailscale logout >/dev/null 2>&1 || true
  orb delete --force "$name"
  ;;
esac
