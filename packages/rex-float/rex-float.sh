# Runs a command in a floating pane, in front, and waits for it. For agents that need
# something from the user: a key, a password, a choice (shared/agents.md).
#
#   rex-float COMMAND...                      over the tab this runs in
#   rex-float -s SESSION -b PANE COMMAND...   over the tab of that pane
#
# Prints the pane's ID at once. The pane closes when the command ends, and the exit status
# is the command's, or 129 if someone closed the pane.
session='' pane=${REX_BLOCK-}
die() { echo "rex-float: $*" >&2; exit 2; }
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
  --arg run '"${@:2}"; echo $? >"$1/new"; mv "$1/new" "$1/status"; exit 0' --arg ended "$ended" '{
    session_id: $found.session_id, window_id: $found.block.window_id,
    bounds: [0.2, 0.25, 0.6, 0.45], focus: true,
    layout: { block: { flavor: "com.superlogical.terminal.shell", label: "rex-float", options: {
      shell: "none", cwd: $cwd, env: { PATH: $path }, exit: { on_completion: true, quick_exit_threshold_ms: 0 },
      command: ([$bash, "-c", $run, "rex-float", $ended] + $ARGS.positional) } } }
  }' --args -- "$@")
block=$(rex api call session.new_layer - <<<"$request" | jq -er '.block_ids[0]') || die "Rex opened no pane"
echo "$block"

rex wait "$block" -s "$(jq -r .session_id <<<"$found")" >/dev/null 2>&1 || true
[[ -s $ended/status ]] || exit 129
exit "$(<"$ended/status")"
