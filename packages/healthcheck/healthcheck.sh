# healthcheck: is this machine fine, and can every machine reach every other one?
# Run it on any of them. It signs in to each machine that is on over SSH and tries
# all the others from there.
#
#   healthcheck          everything
#   healthcheck here     only this machine
self=${BASH_SOURCE[0]}
if [[ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]; then
  tailscale() { TAILSCALE_BE_CLI=1 /Applications/Tailscale.app/Contents/MacOS/Tailscale "$@"; }
fi
bad=0
ok() { printf '  \e[32mok\e[0m    %s\n' "$*"; }
fail() { printf '  \e[31mFAIL\e[0m  %s\n' "$*"; bad=1; }
off() { printf '  \e[90moff   %s\e[0m\n' "$*"; }
check() { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else fail "$1"; fi; }
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }
# On the server Rex and the Orbs belong to the user `server`, and healthcheck runs as root.
owner() {
  if [[ $(uname) == Linux && $(id -u) == 0 ]]; then
    limit 15 runuser -u server -- env HOME=/home/server XDG_RUNTIME_DIR="/run/user/$(id -u server)" "$@"
  else
    limit 15 "$@"
  fi
}
# What runs the Orbs. Asking OrbStack for its status doesn't start it.
backend() {
  if [[ $(uname) == Darwin ]]; then [[ $(limit 15 /opt/homebrew/bin/orb status) == Running ]]; else owner incus query /1.0; fi
}
sign_in() { limit 12 ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$1" true; }

# My machines on Tailscale: name and whether it's on.
machines() {
  tailscale status --json | jq -r '[.Self, .Peer[]?][] | [(.DNSName | split(".")[0]), (.Online | tostring)] | @tsv' |
    grep -E '^(xps|studio|server|orb-[a-z0-9-]+)\s' | sort
}

here() {
  if [[ $(tailscale status --json 2>/dev/null | jq -r .BackendState) == Running ]]; then ok Tailscale; else fail "Tailscale: not connected"; fi
  check "SSH key" test -s "$HOME/.ssh/id_ed25519"
  # The logins, tried for real.
  check GitHub limit 15 gh api user
  if [[ -s $HOME/Creds/env ]] && grep -q '^CLAUDE_CODE_OAUTH_TOKEN=.' "$HOME/Creds/env"; then ok "Claude login"; else fail "Claude login: run creds"; fi
  if [[ $(uname) == Linux ]]; then
    local failed
    failed=$(systemctl --failed --no-legend --plain | awk '{print $1}' | xargs)
    if [[ -z $failed ]]; then ok services; else fail "services: $failed"; fi
  fi
  # Every machine that runs Orbs, so not the Orbs themselves.
  if [[ -e $HOME/Library/LaunchAgents/org.nixos.orbs.plist || -e /etc/systemd/system/orbs.service ]]; then
    check "Rex server" owner rex --autostart=false server status
    if backend >/dev/null 2>&1; then ok "Orbs backend"; else fail "Orbs backend: OrbStack or Incus doesn't answer"; fi
    check "Orbs daemon" owner orbs ls
  fi
  local used
  used=$(df -P "$HOME" | awk 'NR == 2 { print $5 + 0 }')
  if ((used < 90)); then ok "disk ${used}% full"; else fail "disk ${used}% full"; fi
}

# reach NAME...: sign in to each from here.
reach() {
  local name
  for name; do
    (if sign_in "$name" >/dev/null 2>&1; then ok "-> $name"; else fail "-> $name"; exit 1; fi) &
  done
  for name; do wait -n || bad=1; done
}

case ${1-} in
here) here ;;
reach) reach "${@:2}" ;;
from) # on another machine: itself, then the rest
  here
  reach "${@:2}"
  ;;
"")
  me=$(tailscale status --json | jq -r '.Self.DNSName | split(".")[0]')
  on=()
  while IFS=$'\t' read -r name online; do
    if [[ $online == true || $name == "$me" ]]; then on+=("$name"); else sleeping+=("$name"); fi
  done < <(machines)

  others() { printf '%s\n' "${on[@]}" | grep -vx "$1" || true; }
  results=$(mktemp -d)
  trap 'rm -rf "$results"' EXIT
  for name in "${on[@]}"; do
    (
      mapfile -t rest < <(others "$name")
      if [[ $name == "$me" ]]; then
        "$self" from "${rest[@]}"
      else
        limit 100 ssh -o BatchMode=yes -o ConnectTimeout=5 "$name" "healthcheck from ${rest[*]}" ||
          { [[ $? == 1 ]] || fail "can't sign in from $me"; exit 1; }
      fi
    ) >"$results/$name" 2>/dev/null && touch "$results/$name.ok" &
  done
  wait
  for name in "${on[@]}"; do
    printf '\e[1m%s\e[0m\n' "$name"
    cat "$results/$name"
    [[ -e $results/$name.ok ]] || bad=1
  done
  [[ -z ${sleeping[*]-} ]] || { echo; for name in "${sleeping[@]}"; do off "$name"; done; }
  echo
  if ((bad)); then echo "Something needs fixing: see FAIL above."; else echo "All fine."; fi
  ;;
*) echo "usage: healthcheck [here]"; exit 2 ;;
esac
exit "$bad"
