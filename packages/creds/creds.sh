# creds: ~/Creds, one folder of logins that Syncthing keeps the same on the Mac,
# the laptop and the server, over Tailscale only. The Mac is the hub.
#
#   creds            set this machine up, or bring it up to date. Safe to run again
#   creds add FILE   share a login file from your home folder, such as ~/.codex/auth.json
#   creds status     what is shared, and with whom
#
# ~/Creds/home/PATH   is linked from ~/PATH on every machine
# ~/Creds/env         NAME=value lines, loaded by every shell (shared/zsh/env.zsh)

dir=$HOME/Creds
hub_id=${CREDS_HUB_ID-@hubId@}
hub_addr=${CREDS_HUB_ADDR-tcp://macmini:22000}
listen=${CREDS_LISTEN-tcp://0.0.0.0:22000}
if [[ $(uname) == Darwin ]]; then state="$HOME/Library/Application Support/Syncthing"; else state=$HOME/.local/state/syncthing; fi
state=${CREDS_STATE-$state}
umask 077

say() { echo "creds: $*"; }
die() { say "$*" >&2; exit 1; }

# Syncthing's local API. The key goes in through a file, not the command line.
api() {
  local method=$1 path=$2 body=${3-} args=()
  [[ -z $body ]] || args=(-H "Content-Type: application/json" --data-binary @-)
  printf '%s' "$body" | curl -fsS -m 20 -X "$method" -H @<(echo "X-API-Key: $key") "${args[@]}" "$url/rest/$path"
}

connect() {
  for _ in {1..20}; do
    if [[ -r $state/config.xml ]]; then
      key=$(sed -n 's:.*<apikey>\(.*\)</apikey>.*:\1:p' "$state/config.xml")
      url=http://$(sed -n '/<gui/,/<\/gui>/s:.*<address>\(.*\)</address>.*:\1:p' "$state/config.xml" | head -1)
      me=$(api GET system/status 2>/dev/null | jq -r .myID) && [[ -n $me ]] && return
    fi
    sleep 1
  done
  die "Syncthing isn't running here. Rebuild this machine from nixstart first."
}

# Tailscale only: no public discovery, relays or router ports.
configure() {
  api PATCH config/options "$(jq -n --arg l "$listen" '{listenAddresses: [$l], globalAnnounceEnabled: false,
    localAnnounceEnabled: false, relaysEnabled: false, natEnabled: false, urAccepted: -1, crashReportingEnabled: false}')"
  [[ -d $dir ]] || mkdir "$dir"
  chmod 700 "$dir"
  mkdir -p "$dir/home"
  if ! api GET config/folders | jq -e 'any(.id == "creds")' >/dev/null; then
    api POST config/folders "$(jq -n --arg p "$dir" --arg me "$me" '{id: "creds", label: "Creds", path: $p, type: "sendreceive",
      devices: [{deviceID: $me}], versioning: {type: "trashcan", params: {cleanoutDays: "30"}}}')"
  fi
}

# share ID NAME ADDRESS INTRODUCER: sync with that machine.
share() {
  api PUT "config/devices/$1" "$(jq -n --arg id "$1" --arg n "$2" --arg a "$3" --argjson i "$4" \
    '{deviceID: $id, name: $n, addresses: [$a], introducer: $i}')"
  api PATCH config/folders/creds "$(api GET config/folders/creds |
    jq --arg id "$1" '{devices: (.devices + [{deviceID: $id}] | unique_by(.deviceID))}')"
}

# Machines asking to join. Never without a yes: a name on the network proves nothing.
accept() {
  local id name addr answer
  while IFS=$'\t' read -r id name addr <&3; do
    echo
    say "\"$name\" at $addr wants your logins. Its ID starts with ${id%%-*}."
    read -r -p "Is this your laptop or server, and did you just run creds there? [y/N] " answer || answer=n
    if [[ $answer == [yY] ]]; then
      share "$id" "$name" dynamic false
      say "$name added"
    else
      api DELETE "cluster/pending/devices?device=$id"
    fi
  done 3< <(api GET cluster/pending/devices | jq -r 'to_entries[] | [.key, .value.name, .value.address] | @tsv')
}

has_env() { [[ -f $dir/env ]] && grep -q "^$1=." "$dir/env"; }

# Reads the value from stdin, so it is never on a command line.
put_env() {
  local value
  IFS= read -r value
  [[ -n $value ]] || return 1
  { grep -v "^$1=" "$dir/env" 2>/dev/null || true; printf '%s=%s\n' "$1" "$value"; } >"$dir/env.new"
  mv "$dir/env.new" "$dir/env"
}

# Moves ~/PATH into the folder; link_all puts a link in its place.
adopt() {
  [[ -e $dir/home/$1 || -L $HOME/$1 || ! -f $HOME/$1 ]] && return
  mkdir -p "$(dirname "$dir/home/$1")"
  cp -p "$HOME/$1" "$dir/home/$1"
  cmp -s "$HOME/$1" "$dir/home/$1" || die "copying ~/$1 failed"
  rm "$HOME/$1"
  say "sharing ~/$1"
}

# Logins the agents keep in files. The first machine that has one shares it.
agents() {
  local file
  for file in .codex/auth.json .local/share/opencode/auth.json .pi/agent/auth.json .grok/auth.json .gemini/oauth_creds.json; do
    adopt "$file"
  done
}

link_all() {
  local file path
  while IFS= read -r file; do
    path=${file#"$dir/home/"}
    [[ $(readlink "$HOME/$path") != "$file" ]] || continue
    mkdir -p "$(dirname "$HOME/$path")"
    # An agent that signed in again replaced the link with a newer login: share that.
    if [[ $path != .ssh/* && -f $HOME/$path && ! -L $HOME/$path && $HOME/$path -nt $file ]]; then
      cp -p "$HOME/$path" "$file.new" && mv "$file.new" "$file"
      say "sharing the newer ~/$path"
    fi
    if [[ -e $HOME/$path || -L $HOME/$path ]]; then
      mv "$HOME/$path" "$HOME/$path.before-creds"
      say "kept this machine's old ~/$path as $path.before-creds"
    fi
    ln -s "$file" "$HOME/$path"
    say "linked ~/$path"
  done < <(find "$dir/home" -type f ! -name '.syncthing.*' ! -name '*.sync-conflict-*')

  # The shared key opens every machine that has the folder.
  local pub=$dir/home/.ssh/id_ed25519.pub
  if [[ -f $pub ]] && ! grep -qxFf "$pub" "$HOME/.ssh/authorized_keys" 2>/dev/null; then
    cat "$pub" >>"$HOME/.ssh/authorized_keys"
  fi
}

fill() {
  if [[ ! -e $HOME/.ssh/id_ed25519 && ! -e $dir/home/.ssh/id_ed25519 ]]; then
    ssh-keygen -q -t ed25519 -N '' -C creds -f "$HOME/.ssh/id_ed25519"
  fi
  adopt .ssh/id_ed25519
  adopt .ssh/id_ed25519.pub
  if ! has_env GH_TOKEN && gh auth token >/dev/null 2>&1; then
    gh auth token | put_env GH_TOKEN && say "sharing the GitHub login"
  fi
  if ! has_env CLAUDE_CODE_OAUTH_TOKEN && [[ -t 0 ]] && command -v claude >/dev/null; then
    say "Claude: approve it in the browser. The token is saved without being shown."
    python3 @claudeToken@ | put_env CLAUDE_CODE_OAUTH_TOKEN && say "sharing the Claude login" ||
      say "no Claude token yet; run creds again to retry"
  fi
}

case ${1-} in
"")
  connect
  configure
  if [[ $me == "$hub_id" ]]; then
    fill
    accept
  else
    share "$hub_id" macmini "$hub_addr" true
    say "Now run creds on the Mac and say yes to this machine (ID ${me%%-*})."
    for ((i = 0; ; i++)); do
      [[ $(api GET "db/completion?folder=creds&device=$hub_id" | jq -r .remoteState) == valid && -f $dir/home/.ssh/id_ed25519 ]] &&
        [[ $(api GET "db/status?folder=creds" | jq '.needFiles + (if .state == "idle" then 0 else 1 end)') == 0 ]] && break
      ((i < ${CREDS_WAIT-900})) || die "not let in yet. Run creds again when the Mac is on."
      sleep 1
    done
  fi
  agents
  link_all
  say "done. Open a new terminal to use the logins."
  ;;
add)
  file=$(cd "$(dirname "${2:?which file?}")" && pwd)/$(basename "$2")
  [[ $file == "$HOME"/* && -f $file && ! -L $file ]] || die "that has to be a file in your home folder"
  mkdir -p "$dir/home"
  adopt "${file#"$HOME/"}"
  link_all
  say "run creds on the other machines to link it there"
  ;;
status)
  connect
  echo "Files:"; find "$dir/home" -type f | sed "s|$dir/home/|  ~/|"
  echo "Variables:"; [[ ! -f $dir/env ]] || sed -n 's/^\([A-Z_0-9]*\)=.*/  \1/p' "$dir/env"
  echo "Machines:"
  jq -rn --argjson c "$(api GET config/devices)" --argjson s "$(api GET system/connections)" --arg me "$me" \
    '$c[] | select(.deviceID != $me) | "  \(.name): \(if $s.connections[.deviceID].connected then "connected" else "offline" end)"'
  ;;
*) die "usage: creds [add FILE | status]" ;;
esac
