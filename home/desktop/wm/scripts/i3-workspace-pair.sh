action=${1:-}
target=${2:-}

# Active screens, the primary first and the rest left to right. The
# pairing is positional rather than by connector name, so it follows the
# dock onto a monitor this machine has never seen.
mapfile -t screens < <(
  i3-msg -t get_outputs \
    | jq -r '[.[] | select(.active)] | sort_by([(.primary | not), .rect.x]) | .[].name'
)

# Where the keypress came from, so focus can be put back afterwards.
focused=$(i3-msg -t get_workspaces \
  | jq -r 'first(.[] | select(.focused) | .output) // empty')

# Screen 0 takes the bare number; every screen after it offsets by ten
# and carries the original after a colon. i3 needs the names to differ;
# the bar strips the "N:" prefix, so both screens still show the same
# number.
name_for() {
  if [ "$1" -eq 0 ]; then
    printf '%s' "$target"
  else
    printf '%d:%s' "$(( target + $1 * 10 ))" "$target"
  fi
}

position_of() {
  local i=0 name
  for name in "${screens[@]}"; do
    if [ "$name" = "$1" ]; then
      printf '%s' "$i"
      return 0
    fi
    i=$(( i + 1 ))
  done
  printf '0'
}

join_commands() {
  local joined="" part
  for part in "$@"; do
    if [ -z "$joined" ]; then joined="$part"; else joined="$joined; $part"; fi
  done
  printf '%s' "$joined"
}

case "$action" in
  switch)
    parts=()
    # The `workspace ... output` assignments only apply when a workspace
    # is created. One that already exists stays where it was made — after
    # the dock comes and goes, "1" can be left on the laptop panel, and
    # switching to it there is immediately undone by switching that same
    # panel to "11:1", so $mod+1 appears to do nothing. Moving each one
    # onto its screen on every switch puts a stranded workspace back.
    for (( i = 0; i < ${#screens[@]}; i++ )); do
      parts+=("workspace \"$(name_for "$i")\"")
      parts+=("move workspace to output \"${screens[$i]}\"")
    done
    # Switching walks the screens, so focus ends on the last one. Put it
    # back where it started — without this the keypress moves you to
    # another monitor, which is half of what made the old behaviour
    # annoying.
    if [ -n "$focused" ]; then
      parts+=("focus output \"$focused\"")
    fi
    i3-msg "$(join_commands "${parts[@]}")" > /dev/null
    ;;
  move)
    # The half of the pair belonging to the screen you are on, so a
    # window does not fly to the monitor from the laptop panel.
    i3-msg "move container to workspace \"$(name_for "$(position_of "$focused")")\"" > /dev/null
    ;;
  *)
    echo "usage: i3-workspace-pair switch|move <1-10>" >&2
    exit 2
    ;;
esac
