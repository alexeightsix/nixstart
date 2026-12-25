#!/bin/sh
# Open the Rex widgets that widgets.json files declare, beside your pane.
#
#   scripts/widgets-open.sh [DIR]              # every widgets.json under DIR (default: the repo, or .)
#   scripts/widgets-open.sh --file PROJECT.md  # one planner pane for a bare plan file
#   scripts/widgets-open.sh --dry-run [DIR]    # print the plan as JSON; open nothing
#   scripts/widgets-open.sh --quiet [DIR]      # no output unless something went wrong (for hooks)
#   scripts/widgets-open.sh --session S [DIR]  # plan and open in session S
#   scripts/widgets-open.sh --which PROJECT.md # print the ID of the planner showing it (exit 1: none)
#
# Skips .git, node_modules and similar folders, and widgets already open in
# the session (a planner showing the same file, or another widget with the
# same flavor and label). The session is --session, else $REX_BLOCK's, else
# $REX_SESSION, else the session labelled after the repo (created if
# missing; never an unrelated session). Panes open beside
# $REX_BLOCK without taking focus: the first to the right (35%), the rest
# stacked below it. An entry's own "split" and "ratio" win. Without
# REX_BLOCK they open beside the session's focused block. Exits 1 if a pane
# failed to open.
#
# Layout entries ({"session", "children"}) open in their own session instead:
# the one with that label, created if missing. Panes are found there by
# label, and only missing ones are created, anchored on the labels they name,
# so opening twice creates nothing. A new session's default shell is replaced
# by the first child.
#
# A bare PROJECT.md with no widgets.json is not opened automatically; use
# --file for it. widgets.json is documented in widgets/planner/README.md.
set -eu
. "$(dirname "$0")/lib.sh"

dry=0 quiet=0 file="" dir="" session="" which=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --quiet) quiet=1 ;;
    --which) [ $# -ge 2 ] || { echo "error: --which needs a path" >&2; exit 2; }; shift; file=$1; which=1 ;;
    --file) [ $# -ge 2 ] || { echo "error: --file needs a path" >&2; exit 2; }; shift; file=$1 ;;
    --session) [ $# -ge 2 ] || { echo "error: --session needs a session" >&2; exit 2; }; shift; session=$1 ;;
    -h|--help) sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) dir=$1 ;;
  esac
  shift
done

command -v "$REX" >/dev/null 2>&1 || { echo "error: rex not found" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "error: jq not found" >&2; exit 1; }

abspath() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }

if [ -n "$file" ]; then
  [ -f "$file" ] || { echo "error: $file doesn't exist" >&2; exit 1; }
  file=$(abspath "$file")
else
  if [ -z "$dir" ]; then
    dir=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
  fi
  [ -d "$dir" ] || { echo "error: $dir isn't a directory" >&2; exit 1; }
  dir=$(cd "$dir" && pwd -P)
fi

# One session for both steps. Planning (which sees what is already open) and
# opening must look at the same session, or a second run opens everything
# again: `rex do` without -s runs in a new session of its own, and
# `rex block new` without -s picks another one or refuses when there are
# several. So: --session, else $REX_BLOCK's session, else $REX_SESSION, else
# the session labelled after the repo (its folder name), created if missing.
# Never "the first session listed": that is whatever the user opened first
# (another project, a PM session), and panes would land there.
if [ -z "$session" ]; then
  if [ -n "${REX_BLOCK:-}" ]; then
    session=$REX_BLOCK
  elif [ -n "${REX_SESSION:-}" ]; then
    session=$REX_SESSION
  else
    if [ -n "$file" ]; then base=$(dirname "$file"); else base=$dir; fi
    base=$(git -C "$base" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$base")
    name=$(basename "$base")
    # The name goes to `rex new NAME`, which has no `--` before its label: a
    # repo folder named like "--env=..." would be read as a flag and could
    # run code from the repo. Only plain names: a letter or digit first, then
    # letters, digits, ".", "_" or "-", at most 64; otherwise "widgets".
    printf '%s' "$name" | grep -Eqx '[A-Za-z0-9][A-Za-z0-9._-]{0,63}' || name=widgets
    session=$("$REX" ls --json 2>/dev/null | jq -r --arg n "$name" \
      '[.sessions[] | select(.label == $n)][0].session_id // empty' 2>/dev/null) || session=""
    if [ -z "$session" ]; then
      session=$("$REX" new "$name" --json 2>/dev/null | jq -r '.session_id // empty' 2>/dev/null) || session=""
    fi
  fi
fi
[ -n "$session" ] || { echo "error: no Rex session to open widgets in (is the Rex server running?)" >&2; exit 1; }

plan=$("$REX" --timeout 8s do -s "$session" "$ROOT/scripts/widgets-plan.lua" root="$ROOT" dir="$dir" file="$file" rex="$(command -v "$REX")" 2>&1 \
  | grep '^{"' | head -1) || true
if [ -z "$plan" ]; then
  echo "error: couldn't plan the widgets (is the Rex server running?)" >&2
  exit 1
fi
# Lua encodes an empty list as {}; treat it as [].
norm='def l: if type == "array" then . else [] end;'

if [ $which -eq 1 ]; then
  id=$(printf '%s\n' "$plan" | jq -r "$norm"' .skipped|l|.[0].block_id // empty')
  [ -n "$id" ] || exit 1
  printf '%s\n' "$id"
  exit 0
fi

if [ $dry -eq 1 ]; then
  printf '%s\n' "$plan" | jq "$norm"' {open: (.open|l), skipped: (.skipped|l), layouts: [(.layouts|l)[] | .create |= l | .existing |= l], problems: (.problems|l), plan_files: (.plan_files|l)}'
  # Standing agents (widgets.json "agents"): their plan goes to stderr, so stdout stays one JSON object.
  [ -n "$file" ] || "$ROOT/scripts/agents-open.sh" --dry-run "$dir" >&2 || true
  exit 0
fi

printf '%s\n' "$plan" | jq -r "$norm"' .problems|l|.[]' | while IFS= read -r p; do echo "skipped  $p" >&2; done
if [ $quiet -eq 0 ]; then
  printf '%s\n' "$plan" | jq -r "$norm"' .skipped|l|.[] | "open     \(.path // .label // .flavor) (already in \(.block_id // "this session"))"'
fi

anchor=${REX_BLOCK:-}
n=0 failed=0
# A here-document, not a pipe, so the loop runs in this shell and $failed survives it.
while IFS= read -r w; do
  [ -n "$w" ] || continue
  flavor=$(printf '%s' "$w" | jq -r .flavor)
  options=$(printf '%s' "$w" | jq -c '.options // {}')
  label=$(printf '%s' "$w" | jq -r '.label // empty')
  if [ $n -eq 0 ]; then dsplit=right dratio=35; else dsplit=below dratio=50; fi
  split=$(printf '%s' "$w" | jq -r --arg d "$dsplit" '.split // $d')
  ratio=$(printf '%s' "$w" | jq -r --arg d "$dratio" '.ratio // $d')
  set -- block new -s "$session" "$flavor" "$options" --focus=false
  [ -n "$label" ] && set -- "$@" --label "$label"
  if [ -n "$anchor" ]; then
    set -- "$@" -b "$anchor" --split "$split" --ratio "$ratio"
  fi
  if [ -z "$anchor" ] && [ "$("$REX" window ls -s "$session" --json 2>/dev/null | jq '.windows | length' 2>/dev/null)" = 0 ]; then
    # Nothing to split: open the first widget as the session's first tab.
    set -- do -s "$session" "$ROOT/scripts/widgets-new-window.lua" flavor="$flavor" options="$options" label="$label"
  fi
  # Rex's own exit status decides: through a pipe, grep's status would turn
  # an error message into a "block ID". `rex do` prints the ID, then null.
  if out=$("$REX" "$@" 2>&1); then
    id=$(printf '%s\n' "$out" | grep -v '^null$' | tail -1)
    anchor=$id
    n=$((n + 1))
    [ $quiet -eq 1 ] || echo "opened   $(printf '%s' "$w" | jq -r '.path // .label // .flavor') in $id"
  else
    echo "failed   $flavor: $out" >&2
    failed=1
  fi
done <<EOF
$(printf '%s\n' "$plan" | jq -c "$norm"' .open|l|.[]')
EOF

# Layouts: one session each, panes found by label.
TAB=$(printf '\t')
while IFS= read -r layout; do
  [ -n "$layout" ] || continue
  lname=$(printf '%s' "$layout" | jq -r .session)
  lsid=$(printf '%s' "$layout" | jq -r '.session_id // empty')
  fresh="" default_shell=""
  # label<TAB>block_id lines: the panes that exist, then the ones we create.
  labels=$(printf '%s' "$layout" | jq -r "$norm"' .existing|l|.[] | "\(.label)\t\(.block_id)"')
  if [ $quiet -eq 0 ]; then
    printf '%s' "$layout" | jq -r "$norm"' .existing|l|.[] | "\(.label) (already in \(.block_id))"' | sed "s|^|open     $lname/|"
  fi
  [ -n "$(printf '%s' "$layout" | jq -r "$norm"' .create|l|.[0] // empty')" ] || continue
  if [ -z "$lsid" ]; then
    if ! lsid=$("$REX" new "$lname" --json 2>&1 | jq -r '.session_id // empty' 2>/dev/null) || [ -z "$lsid" ]; then
      echo "failed   session $lname: couldn't create it" >&2
      failed=1
      continue
    fi
    fresh=1
    # `rex new` makes one shell pane; the first child takes its place.
    default_shell=$("$REX" block ls -s "$lsid" --json 2>/dev/null | jq -r '.blocks[0].block_id // empty')
    [ $quiet -eq 1 ] || echo "created  session $lname"
  fi
  lookup() { printf '%s\n' "$labels" | awk -F "$TAB" -v l="$1" '$1 == l { print $2; exit }'; }
  while IFS= read -r step; do
    [ -n "$step" ] || continue
    flavor=$(printf '%s' "$step" | jq -r .flavor)
    label=$(printf '%s' "$step" | jq -r .label)
    options=$(printf '%s' "$step" | jq -c '.options // {}')
    split=$(printf '%s' "$step" | jq -r '.split // "right"')
    ratio=$(printf '%s' "$step" | jq -r '.ratio // 50')
    anchor_id=$(printf '%s' "$step" | jq -r '.anchor_id // empty')
    anchor_label=$(printf '%s' "$step" | jq -r '.anchor // empty')
    [ -n "$anchor_label" ] && [ -z "$anchor_id" ] && anchor_id=$(lookup "$anchor_label")
    if [ "$(printf '%s' "$step" | jq -r '.first // false')" = true ]; then
      if [ -n "$default_shell" ]; then
        set -- block new -s "$lsid" "$flavor" "$options" --focus=false --label "$label" -b "$default_shell" --split right --ratio 50
      else
        set -- do -s "$lsid" "$ROOT/scripts/widgets-new-window.lua" flavor="$flavor" options="$options" label="$label"
      fi
    elif [ -n "$anchor_id" ]; then
      set -- block new -s "$lsid" "$flavor" "$options" --focus=false --label "$label" -b "$anchor_id" --split "$split" --ratio "$ratio"
    else
      echo "skipped  $lname/$label: its anchor $anchor_label wasn't created" >&2
      continue
    fi
    if out=$("$REX" "$@" 2>&1); then
      id=$(printf '%s\n' "$out" | grep -v '^null$' | tail -1)
      labels=$(printf '%s\n%s\t%s' "$labels" "$label" "$id")
      [ $quiet -eq 1 ] || echo "opened   $lname/$label in $id"
      if [ -n "$default_shell" ]; then
        "$REX" block close -s "$lsid" "$default_shell" >/dev/null 2>&1 || true
        default_shell=""
      fi
    else
      echo "failed   $lname/$label ($flavor): $out" >&2
      failed=1
    fi
  done <<STEPS
$(printf '%s' "$layout" | jq -c "$norm"' .create|l|.[]')
STEPS
done <<EOF
$(printf '%s\n' "$plan" | jq -c "$norm"' .layouts|l|.[]')
EOF

# Then the standing agents widgets.json declares (scripts/agents-open.sh):
# only roles with autostart, never past their max, and only once a person has
# approved their prompts in the Project orchestrator pane.
if [ -z "$file" ]; then
  if [ $quiet -eq 1 ]; then "$ROOT/scripts/agents-open.sh" --quiet "$dir" || true
  else "$ROOT/scripts/agents-open.sh" "$dir" || true; fi
fi
exit $failed
