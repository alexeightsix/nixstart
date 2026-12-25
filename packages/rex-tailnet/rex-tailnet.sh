# Finds your other machines through Tailscale and saves each one that runs Rex as a host.
# Rex stays connected to its saved hosts and reconnects to them when it starts.
#
# USERS has the account per machine, as "xps=alex server=server"; others use your own name.
# Orbs are left out: they get tabs from the machine that runs them. A host that you remove in
# Rex stays removed; to have it found again, delete its line from the file $seen.
rex=${REX:-rex}
tailscale=${TAILSCALE:-tailscale}
seen=${XDG_STATE_HOME:-$HOME/.local/state}/rex-tailnet/seen
mkdir -p "$(dirname "$seen")"
touch "$seen"

status=$("$tailscale" status --json 2>/dev/null) || exit 0
[[ $(jq -r .BackendState <<<"$status") == Running ]] || exit 0
saved=$("$rex" --autostart=false hosts --json 2>/dev/null) || exit 0

jq -r '.Self.UserID as $me | .Peer // {} | .[]
  | select(.Online and .UserID == $me and (.OS == "linux" or .OS == "macOS"))
  | .DNSName | split(".")[0] | select(startswith("orb-") | not)' <<<"$status" |
  while read -r name; do
    grep -qxF -- "$name" "$seen" && continue
    user=$(id -un)
    for pair in ${USERS:-}; do
      [[ ${pair%%=*} != "$name" ]] || user=${pair#*=}
    done
    endpoint=ssh://$user@$name
    if ! jq -e --arg e "$endpoint" --arg n "$name" \
      'any(.hosts[].host; .label == $n or any(.endpoints[]; . == $e))' <<<"$saved" >/dev/null; then
      # Tailscale already proves which machine it is, so a new host key is fine.
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
        "$user@$name" 'command -v rex' >/dev/null 2>&1 || continue
      "$rex" --autostart=false hosts add "$name" "$endpoint" || continue
    fi
    echo "$name" >>"$seen"
  done
