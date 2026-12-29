# Runs a command in a floating pane, in front, and waits for it. For agents that need
# something from the user: a key, a password, a choice (shared/agents.md).
#
#   rex-float COMMAND...                      over the tab this runs in
#   rex-float -s SESSION -b PANE COMMAND...   over the tab of that pane
#
# When a password was typed and the command still runs, it moves into a pane under the one
# it was over, and that one gets the focus back. The button under it does so at any time.
#
# Prints the pane's ID at once. The pane closes when the command ends, and the exit status
# is the command's, or 129 if someone closed the pane.
session='' pane=${REX_BLOCK-}
die() { echo "rex-float: $*" >&2; exit 2; }

# The strip with the button: its own small pane, which this script runs in. Ends with the command.
if [[ ${1-} == --button ]]; then
  ended=$2 session=$3 window=$4 over=$5
  until [[ -s $ended/block ]]; do [[ -d $ended ]] || exit 0; sleep 0.1; done
  block=$(<"$ended/block")
  # Mouse clicks on, cursor off.
  stty -echo -icanon
  printf '\e[?1000h\e[?1006h\e[?25l'
  draw() {
    local text="[ $1 ]" columns
    columns=$(stty size | cut -d' ' -f2)
    printf '\e[H\e[2J%*s\e[7m%s\e[0m' $(((columns - ${#text}) / 2 > 0 ? (columns - ${#text}) / 2 : 0)) '' "$text"
  }
  trap 'draw "$label"' WINCH
  move() {
    jq -n --arg s "$session" --arg b "$block" --arg o "$over" \
      '{session_id: $s, block_id: $b, anchor_block_id: $o, direction: "vertical", ratio: 0.6}' |
      rex api call session.move_block - >/dev/null 2>&1
  }
  # A password is asked for while its terminal shows no typing (but isn't a full-screen program).
  asks() {
    local mode
    mode=" $(stty -F "$(<"$ended/tty")" -a 2>/dev/null | tr '\n;' '  ') " || return 1
    [[ $mode == *" -echo "* && $mode == *" icanon "* ]]
  }
  asked='' quiet=0
  label="Move to a pane"
  draw "$label"
  while [[ -d $ended && ! -s $ended/status ]]; do
    input=''
    if ! IFS= read -rsn1 -t 0.5 input; then
      if asks; then
        asked=1 quiet=0
      elif [[ -n $asked ]] && ((++quiet >= 6)); then # not again within 3 seconds: it was right
        asked=''
        active=$(rex api call session.view "{\"session_id\":\"$session\"}" | jq -r .active_window_id) || active=''
        move || continue
        # Moving makes the pane's window the active one: go back to where the user was.
        if [[ -z $active || $active == "$window" ]]; then
          rex block focus "$over" -s "$session" >/dev/null 2>&1 || true
        else
          rex window focus "$active" -s "$session" >/dev/null 2>&1 || true
        fi
        exit 0
      fi
      continue
    fi
    if [[ $input == $'\e' ]]; then
      # A click is ESC [ < 0 ; column ; row M
      while IFS= read -rsn1 -t 0.1 more; do
        input+=$more
        [[ $more == [a-zA-Z~] ]] && break
      done
      [[ $input == $'\e[<0;'*M ]] || continue
    elif [[ -n $input && $input != ' ' ]]; then
      continue # Enter and space press the button too
    fi
    if move; then
      rex block focus "$block" -s "$session" >/dev/null 2>&1 || true
      exit 0
    fi
    label="Couldn't move it: is the pane under it closed?"
    draw "$label"
  done
  exit 0
fi

while getopts s:b: option; do
  case $option in
  s) session=$OPTARG ;;
  b) pane=$OPTARG ;;
  *) die "usage: rex-float [-s SESSION -b PANE] COMMAND..." ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -gt 0 ]] || die "usage: rex-float [-s SESSION -b PANE] COMMAND..."
command -v rex >/dev/null || die "there is no rex command here"
[[ -n $pane ]] || die "this isn't running in Rex: say where with -s SESSION -b PANE"

found=$(rex block inspect ${session:+-s "$session"} "$pane" --json) || die "no pane $pane"
ended=$(mktemp -d)
trap 'rm -rf "$ended"' EXIT

# The command as it is, without a shell in between, and with the PATH and folder of here.
# Rex keeps a pane whose command failed or ended at once, so this one doesn't look like that.
# shellcheck disable=SC2016
request=$(jq -n --argjson found "$found" --arg bash "$BASH" --arg path "$PATH" --arg cwd "$PWD" \
  --arg self "$(readlink -f "$0")" --arg run 'tty >"$1/tty"; "${@:2}"; echo $? >"$1/new"; mv "$1/new" "$1/status"; exit 0' --arg ended "$ended" '{
    session_id: $found.session_id, window_id: $found.block.window_id,
    bounds: [0.2, 0.25, 0.6, 0.45], focus: true,
    layout: { split: { direction: "vertical", ratio: 0.86,
      before: { block: { flavor: "com.superlogical.terminal.shell", label: "rex-float", options: {
        shell: "none", cwd: $cwd, env: { PATH: $path }, exit: { on_completion: true, quick_exit_threshold_ms: 0 },
        command: ([$bash, "-c", $run, "rex-float", $ended] + $ARGS.positional) } } },
      after: { block: { flavor: "com.superlogical.terminal.shell", label: "rex-float button", options: {
        shell: "none", cwd: $cwd, env: { PATH: $path }, exit: { on_completion: true, quick_exit_threshold_ms: 0 },
        command: [$bash, $self, "--button", $ended, $found.session_id, $found.block.window_id, $found.block.block_id] } } } } }
  }' --args -- "$@")
block=$(rex api call session.new_layer - <<<"$request" | jq -er '.block_ids[0]') || die "Rex opened no pane"
echo "$block" >"$ended/new-block"
mv "$ended/new-block" "$ended/block"
echo "$block"

rex wait "$block" -s "$(jq -r .session_id <<<"$found")" >/dev/null 2>&1 || true
[[ -s $ended/status ]] || exit 129
exit "$(<"$ended/status")"
