#!/bin/sh
# Start the standing agents that widgets.json files declare.
#
#   scripts/agents-open.sh [DIR]                    # autostart roles under DIR (default: the repo, or .)
#   scripts/agents-open.sh --dry-run [DIR]          # print what would start; start nothing
#   scripts/agents-open.sh --quiet [DIR]            # no output unless something went wrong (for hooks)
#   scripts/agents-open.sh --status  [DIR]          # each role: running/max and its sessions
#   scripts/agents-open.sh --start ROLE [--n N] [--fresh] [DIR]
#   scripts/agents-open.sh --stop ROLE [--n N] [DIR]
#
# Each role instance runs in its own Rex tab, "agent: <name>", and keeps one
# session: reopening it resumes that session (claude --resume) in the folder
# it was made in. Never starts more than a role's max, and never a role whose
# session or pane is still running. State lives in .agents/ beside
# widgets.json (kept out of git). See widgets/orchestrator/README.md.
set -eu
. "$(dirname "$0")/lib.sh"

mode=autostart dry=0 quiet=0 role="" n="" fresh=0 dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --quiet) quiet=1 ;;
    --status) mode=status ;;
    --sessions) mode=sessions ;;
    --start) mode=start; shift; role=$1 ;;
    --stop) mode=stop; shift; role=$1 ;;
    --n) shift; n=$1 ;;
    --fresh) fresh=1 ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) dir=$1 ;;
  esac
  shift
done

command -v "$REX" >/dev/null 2>&1 || { echo "error: rex not found" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "error: jq not found" >&2; exit 1; }
[ -n "$dir" ] || dir=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
[ -d "$dir" ] || { echo "error: $dir isn't a directory" >&2; exit 1; }
dir=$(cd "$dir" && pwd -P)

session_args=""
[ -n "${REX_BLOCK:-}" ] && session_args="-s $REX_BLOCK"
export REX

run() {
  # shellcheck disable=SC2086
  "$REX" --timeout 60s do $session_args "$ROOT/scripts/agents-open.lua" root="$ROOT" "$@" 2>&1 | grep '^{"' | head -1
}

if [ "$mode" != autostart ]; then
  json="$dir/widgets.json"
  [ -f "$json" ] || { echo "error: $json doesn't exist" >&2; exit 1; }
  out=$(run json="$json" action="$mode" role="$role" ${n:+n="$n"} fresh="$fresh" dry_run="$dry") || true
  [ -n "$out" ] || { echo "error: couldn't reach the Rex server" >&2; exit 1; }
  printf '%s\n' "$out" | jq .
  printf '%s\n' "$out" | jq -e .ok >/dev/null
  exit
fi

# Inside an agent's own tab (its SessionStart hook, or the agent running
# this), autostart does nothing: agents don't spawn agents. Checked here, in
# the caller's environment, and passed on for the Lua side too.
if [ -n "${AGENTWIDGETS_AGENT:-}" ]; then
  [ $quiet -eq 1 ] || echo "skipped  autostart: inside agent $AGENTWIDGETS_AGENT"
  exit 0
fi
out=$(run dir="$dir" dry_run="$dry" inside_agent="${AGENTWIDGETS_AGENT:-}") || true
[ -n "$out" ] || { echo "error: couldn't plan the agents (is the Rex server running?)" >&2; exit 1; }
norm='def l: if type == "array" then . else [] end;'
if [ $dry -eq 1 ]; then
  printf '%s\n' "$out" | jq "$norm"' {opened: (.opened|l), running: (.running|l), problems: (.problems|l)}'
  exit 0
fi
printf '%s\n' "$out" | jq -r "$norm"' .problems|l|.[]' | while IFS= read -r p; do echo "agents   $p" >&2; done
[ $quiet -eq 1 ] && exit 0
printf '%s\n' "$out" | jq -r "$norm"' .running|l|.[] | "running  agent: \(.)"'
printf '%s\n' "$out" | jq -r "$norm"' .opened|l|.[] | "\(if .kind == "resume" then "resumed" else "started" end)  agent: \(.name) (\(.session_id // "no id")) in \(.cwd)\(if .note then " — " + .note else "" end)"'
