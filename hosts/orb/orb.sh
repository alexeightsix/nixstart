#!/bin/bash
# The Orb machines and their tabs in Rex. Rex's menu runs this (shared/dotfiles/rex/orbs.lua):
#
#   orb.sh open NAME      go to the machine's tab, making the machine if it's new
#   orb.sh destroy NAME   delete the machine and everything in it
#   orb.sh update NAME    apply the latest nixstart from GitHub
#   orb.sh list           the machines, one per line
#   orb.sh key            save a Tailscale key, so Orbs join and leave it by themselves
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

# The size of the pool every machine shares. OrbStack only resizes it when it restarts.
pool() {
  local now
  now=$(orb config show)
  if grep -qx "cpu: $cpu" <<<"$now" && grep -qx "memory_mib: $memory" <<<"$now"; then return; fi
  orb config set cpu "$cpu" >/dev/null 2>&1
  orb config set memory_mib "$memory" >/dev/null 2>&1
  if [[ -z $(orb list -q --running) ]]; then
    orb stop
    orb start
  else
    echo "The new pool size applies after: orb stop && orb start (it stops every Orb for a moment)"
  fi
}

create() {
  local rev built=$HOME/.local/state/orb-base
  pool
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
  # Identities a copy must not share.
  root "$1" bash -c 'systemctl stop tailscaled; rm -rf /var/lib/tailscale/* /home/server/.local/{state,share}/rex /etc/machine-id; systemd-machine-id-setup >/dev/null 2>&1'
  orb restart "$1" >/dev/null
}

# Puts the machine on Tailscale, unless it is there already. The key is an ephemeral one, so
# Tailscale forgets the machine when it is destroyed or stays off. Without a key, a link.
tskey=$HOME/.config/orb/tailscale-key
tailnet() {
  local up='until systemctl is-active -q tailscaled; do sleep 0.2; done
    [[ $(tailscale status --json | jq -r .BackendState) != Running ]] || exit 0
    tailscale up --hostname="$1"'
  if [[ -s $tskey ]]; then
    root "$1" bash -c "umask 077; cat >/run/ts-key; trap 'rm -f /run/ts-key' EXIT; $up --auth-key=file:/run/ts-key --timeout=20s" -- "$1" <"$tskey" && return
    echo "The Tailscale key didn't work. They last 90 days at most: orb.sh key saves a new one."
  fi
  status blocked "$1 needs its Tailscale link opened"
  notify "$1 needs its Tailscale link opened"
  echo "Open the link to put $1 on Tailscale, or press Ctrl+C to skip it."
  trap : INT
  root "$1" bash -c "$up" -- "$1" || true
  trap - INT
}

# Saves the key without showing it.
save_key() {
  local key
  /usr/bin/open "https://login.tailscale.com/admin/settings/keys"
  echo "In the page: Generate auth key, turn on Reusable and Ephemeral, then Generate key."
  while true; do
    read -rsp "Paste it here and press Enter (it stays hidden): " key
    echo
    key=$(grep -oE 'tskey-auth-[A-Za-z0-9-]+' <<<"$key" | head -1) && break
    echo "That isn't a Tailscale auth key: it starts with tskey-auth-. Try again."
  done
  mkdir -p "$(dirname "$tskey")"
  (umask 077; printf '%s' "$key" >"$tskey")
  echo "Saved. New Orbs join Tailscale by themselves."
}

# A copy of ~/Creds, the shared logins (packages/creds), each time the tab opens. A copy,
# not a mount: what an agent writes there must not reach the other machines.
logins() {
  [[ -d $HOME/Creds/home ]] || return 0
  tar -C "$HOME/Creds" --exclude '.syncthing.*' --exclude '*.sync-conflict-*' --no-xattrs -cf - env home |
    orb -m "$1" -w /home/server bash -c 'umask 077; mkdir -p Creds .ssh; tar -xf - -C Creds; cp -r Creds/home/. .; rm -r Creds/home; chmod 700 .ssh
      touch .ssh/authorized_keys; grep -qxFf .ssh/id_ed25519.pub .ssh/authorized_keys || cat .ssh/id_ed25519.pub >>.ssh/authorized_keys'
  local key value
  for key in user.name user.email; do
    value=$(git config --global "$key") && orb -m "$1" -w /home/server git config --global "$key" "$value"
  done
  return 0
}

# Runs in the machine's tab. dtach keeps the shell going when the tab closes.
enter() {
  local made
  if ! exists "$1"; then
    made=1
    # Keeps the reason on screen if it fails.
    trap 'status error "'"$1"' failed"; notify "'"$1"' failed"; echo "Making '"$1"' failed. Press Enter to close."; read -r' ERR
    status working "Making $1"
    locked create "$1"
    tailnet "$1"
    status "done" "$1 is ready"
    notify "$1 is ready"
    trap - ERR
  fi
  # Ephemeral machines are forgotten when they stay off, so they join again here.
  if [[ -s $tskey && -z ${made:-} ]]; then tailnet "$1"; fi
  logins "$1"
  exec orb -m "$1" -w /home/server dtach -A .orb-tab -r winch zsh -ic "$open; exec zsh"
}

session_id() { rex ls --json | jq -r --arg l "$session" 'first(.sessions[] | select(.label == $l) | .session_id) // empty'; }

# Each tab's pane is labelled with its machine, so a tab whose own name differs was renamed.
panes() { rex block ls -s "$1" --json | jq -r '.blocks[] | select(.window_id and (.label | startswith("orb-"))) | "\(.label) \(.block_id) \(.window_id)"'; }
window_of() { panes "$1" | awk -v m="$2" '$1 == m { print $3; exit }'; }

# tab NAME FOCUS: the machine's tab, opened if it has none. Prints "session window".
tab() {
  local id window
  id=$(session_id)
  if [[ -z $id ]]; then
    rex new "$session" --window "$1" --json -- "$self" enter "$1" >/dev/null
    id=$(session_id)
    rex block rename -s "$id" "$(rex block ls -s "$id" -q | head -1)" "$1" >/dev/null
  fi
  window=$(window_of "$id" "$1")
  if [[ -z $window ]]; then
    window=$(rex run -s "$id" --focus="$2" --label "$1" --json -- "$self" enter "$1" | jq -r .window_id)
    rex window rename -s "$id" "$window" "$1" >/dev/null
  fi
  echo "$id $window"
}

valid() { [[ $1 =~ ^orb-[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; }

# Renaming a tab renames its machine, and the other way round. $seen has the names as of
# the last look, by OrbStack's ID.
seen=$HOME/.local/state/orb-names
names() {
  local id machine block window label new old key
  id=$(session_id)
  if [[ -n $id ]]; then
    while read -r key old; do
      new=$(orb list -f json | jq -r --arg k "$key" '.[] | select(.id == $k) | .name')
      if [[ -n $new && $new != "$old" ]] && valid "$new"; then
        while read -r machine block window; do
          [[ $machine == "$old" ]] || continue
          rex block rename -s "$id" "$block" "$new" >/dev/null
          rex window rename -s "$id" "$window" "$new" >/dev/null
        done < <(panes "$id")
        root "$new" tailscale set --hostname="$new" </dev/null >/dev/null 2>&1 || true
      fi
    done < <(cat "$seen" 2>/dev/null)

    while read -r machine block window; do
      label=$(rex window ls -s "$id" --json | jq -r --arg w "$window" '.windows[] | select(.window_id == $w) | .label')
      [[ $label != "$machine" ]] && exists "$machine" || continue
      new=$(tr 'A-Z _' 'a-z--' <<<"$label")
      new=orb-${new#orb-}
      if valid "$new" && ! exists "$new" && orb rename "$machine" "$new" >/dev/null; then
        rex block rename -s "$id" "$block" "$new" >/dev/null
        root "$new" tailscale set --hostname="$new" </dev/null >/dev/null 2>&1 || true
      else
        new=$machine # not a name a machine can have, or taken
      fi
      rex window rename -s "$id" "$window" "$new" >/dev/null
    done < <(panes "$id")
  fi
  mkdir -p "$(dirname "$seen")"
  orb list -f json | jq -r '.[] | select(.name | startswith("orb-")) | "\(.id) \(.name)"' >"$seen"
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
    names
    for name in $(machines --running); do tab "$name" false >/dev/null; done
  fi
}

command=${1:-}
name=${2:-}
case $command in
list) machines; exit ;;
sync) locked tabs; exit ;;
key) save_key; exit ;;
open | enter | destroy | update) ;;
*) sed -n '2,10s/^# \{0,1\}//p' "$self"; exit 1 ;;
esac

[[ $name == orb-* ]] || name=orb-$name
valid "$name" || { echo "Use small letters, digits and dashes." >&2; exit 1; }
case $command in
open) locked tabs "$name" ;;
enter) enter "$name" ;;
update) update "$name" ;;
destroy)
  root "$name" timeout 5 tailscale logout >/dev/null 2>&1 || true
  orb delete --force "$name"
  ;;
esac
