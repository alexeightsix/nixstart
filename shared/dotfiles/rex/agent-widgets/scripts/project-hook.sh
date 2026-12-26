#!/bin/sh
# Agent hook for plan files declared in widgets.json.
#
#   project-hook.sh session-start --agent claude|codex|gemini   < hook JSON
#   project-hook.sh read          --agent claude|codex|gemini   < hook JSON (PostToolUse)
#
# session-start (SessionStart; source startup, resume or clear):
#   1. Finds every widgets.json in the session's repo (outside a repo, only
#      the cwd's own widgets.json) and the
#      planner files they declare (see widgets/planner/README.md).
#   2. Appends a "started" or "resumed" entry to .project-log.jsonl beside
#      each plan, and keeps that log out of git via .git/info/exclude.
#   3. Inside Rex, opens the declared widgets that aren't open yet
#      (scripts/widgets-open.sh --quiet).
#   4. Prints instructions for the agent: read the plans first, keep them
#      updated. Hooks add what they print to the session's context.
# read (PostToolUse on Read): when the file read is a plan with a log beside
#   it, appends a "read" entry, once per session start.
#
# The hook input is the JSON every agent sends its hooks: session_id, cwd,
# transcript_path, source, and for Claude Code session_title (the -n name).
# Prints nothing and exits 0 when there are no plans or tools are missing, so
# it never gets in the way of a session.
. "$(dirname "$0")/lib.sh"

mode=${1:-}
shift 2>/dev/null || true
agent=claude
while [ $# -gt 0 ]; do
  case "$1" in
    --agent) shift; agent=${1:-claude} ;;
  esac
  shift 2>/dev/null || true
done
command -v jq >/dev/null 2>&1 || exit 0

PLANNER=com.agentwidgets.planner.planner
LOG_NAME=.project-log.jsonl

input=$(cat 2>/dev/null || true)
[ -n "$input" ] || input='{}'
field() { printf '%s' "$input" | jq -r "$1 // empty" 2>/dev/null; }

session_id=$(field .session_id)
cwd=$(field .cwd)
[ -n "$cwd" ] || cwd=$(pwd)
transcript=$(field .transcript_path)
[ -n "$session_id" ] || exit 0

# Quote a string for a POSIX shell: 'it'\''s'.
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# find's arguments to skip the folders in scripts/lib/skip-dirs (the same
# list the opener uses): \( -name A -o -name B ... \) -prune -o
skip_args() {
  first=1
  printf '%s\n' '('
  grep -v '^#' "$(dirname "$0")/lib/skip-dirs" | grep . | while IFS= read -r d; do
    [ $first -eq 1 ] || printf '%s\n' -o
    first=0
    printf '%s\n%s\n' -name "$d"
  done
  printf '%s\n' ')' -prune -o
}

# The planner files a widgets.json declares, by the same rules the opener
# applies (scripts/lib/widgets_json.lua resolve), so the brief never names a
# plan that won't open: version 1 or none; a widgets list; a widget entry, or
# a layout entry (children and no flavor, a plain session name, children
# with unique labels, the first valid one winning); a planner with a
# non-empty file, a known split and object options. What depends on the
# server (offered flavors, open panes) can't be checked here.
PLAN_FILTER='
  def split_ok: .split == null or ([.split] | inside(["right", "left", "above", "below"]));
  def opts_ok: .options == null or (.options | type) == "object";
  def file_ok: (.file | type) == "string" and .file != "";
  def pane_ok: (.flavor | type) == "string" and .flavor != "" and split_ok and opts_ok
    and (.flavor != $p or file_ok);
  if type == "object" and (.version == null or .version == 1) and (.widgets | type) == "array" then
    .widgets[] | select(type == "object")
    | if has("children") then
        select((has("flavor") | not) and (.children | type) == "array" and (.children | length) > 0
          and (.session == null or ((.session | type) == "string"
            and (.session | test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")))))
        | reduce (.children[] | select(type == "object" and (.label | type) == "string" and .label != ""
                                     and (has("children") | not) and pane_ok)) as $c
            ({seen: {}, out: []}; if .seen[$c.label] then . else .seen[$c.label] = true | .out += [$c] end)
        | .out[]
      else select(pane_ok) end
    | select(.flavor == $p) | .file
  else empty end'

# Plan files declared by widgets.json under ROOT, one absolute path per line:
# planner entries and planner children of layout entries. A file that
# resolves outside ROOT (../, an absolute path, a symlink out) is ignored, so
# an untrusted repo can't make this hook write .project-log.jsonl or
# .git/info/exclude next to any other file. An optional second argument
# limits the search depth (find -maxdepth).
find_plans() {
  proot=$(cd "$1" && pwd -P) || return 0
  # shellcheck disable=SC2046 # one find argument per line, none with spaces
  set -f
  IFS='
'
  find "$1" ${2:+-maxdepth "$2"} $(skip_args) -type f -name widgets.json -print 2>/dev/null |
    awk -F/ '{ print NF "\t" $0 }' | sort -n -k1,1 -k2 | cut -f2- |
  while IFS= read -r wj; do
    d=$(dirname "$wj")
    jq -r --arg p "$PLANNER" "$PLAN_FILTER" "$wj" 2>/dev/null |
    while IFS= read -r f; do
      case "$f" in /*) p=$f ;; *) p="$d/$f" ;; esac
      [ -f "$p" ] || continue
      real="$(cd "$(dirname "$p")" && pwd -P)/$(basename "$p")"
      # Through a symlinked file too: where it really points must be inside.
      target=$(realpath -- "$p" 2>/dev/null || printf '%s' "$real")
      case "$real" in "$proot"/*) ;; *) continue ;; esac
      case "$target" in "$proot"/*) ;; *) continue ;; esac
      printf '%s\n' "$real"
    done
  done | awk '!seen[$0]++'
  unset IFS
  set +f
}

# Planner panes already open in this session, as "PATH<TAB>BLOCK" lines.
# A few quick calls (block ls, then get on each planner); no find, no rex do.
open_planners() {
  "$REX" --timeout 2s block ls -s "$REX_BLOCK" --json 2>/dev/null |
    jq -r --arg p "$PLANNER" '.blocks[]? | select(.flavor == $p) | .block_id' 2>/dev/null |
  while IFS= read -r b; do
    path=$("$REX" --timeout 2s block call -s "$REX_BLOCK" -b "$b" get 2>/dev/null | jq -r '.path // empty' 2>/dev/null)
    [ -n "$path" ] && printf '%s\t%s\n' "$path" "$b"
  done
}

# Who started this session: the nearest ancestor process that is a Claude Code
# session (~/.claude/sessions/PID.json), else $PROJECT_LOG_PARENT, else "user".
find_parent() {
  if [ -n "${PROJECT_LOG_PARENT:-}" ]; then printf '%s' "$PROJECT_LOG_PARENT"; return; fi
  sessions="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/sessions"
  self=${CLAUDE_PID:-$PPID}
  pid=$(ps -o ppid= -p "$self" 2>/dev/null | tr -d ' ')
  i=0
  while [ -n "$pid" ] && [ "$pid" -gt 1 ] 2>/dev/null && [ $i -lt 12 ]; do
    if [ -f "$sessions/$pid.json" ]; then
      name=$(jq -r '.name // .sessionId // empty' "$sessions/$pid.json" 2>/dev/null)
      if [ -n "$name" ]; then printf '%s' "$name"; return; fi
    fi
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    i=$((i + 1))
  done
  printf 'user'
}

session_name() {
  name=$(field .session_title)
  if [ -z "$name" ] && [ "$agent" = claude ] && [ -n "${CLAUDE_PID:-}" ]; then
    name=$(jq -r '.name // empty' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/sessions/$CLAUDE_PID.json" 2>/dev/null)
  fi
  printf '%s' "$name"
}

# Keep the log out of git without touching tracked files.
exclude_log() {
  ex=$(git -C "$1" rev-parse --path-format=absolute --git-path info/exclude 2>/dev/null) || return 0
  grep -qxF "$LOG_NAME" "$ex" 2>/dev/null && return 0
  mkdir -p "$(dirname "$ex")" && printf '%s\n' "$LOG_NAME" >> "$ex"
}

append() { # PLAN EVENT
  log="$(dirname "$1")/$LOG_NAME"
  # A repo can commit the log as a symlink (to ~/.bashrc, say); never write
  # through one, and only to a plain file or a new one.
  if [ -L "$log" ] || { [ -e "$log" ] && [ ! -f "$log" ]; }; then return 0; fi
  exclude_log "$(dirname "$1")"
  jq -nc --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson ts "$(date +%s)" \
    --arg agent "$agent" --arg sid "$session_id" --arg name "${NAME_FROM_LOG-$(session_name)}" \
    --arg parent "${PARENT_FROM_LOG-$(find_parent)}" --arg cwd "$cwd" --arg event "$2" --arg transcript "$transcript" --arg plan "$1" \
    '{time: $time, ts: $ts, agent: $agent, session_id: $sid, session_name: $name, parent: $parent,
      cwd: $cwd, event: $event, transcript: $transcript, plan: $plan}' >> "$log"
}

case "$mode" in
session-start)
  case "$(field .source)" in
    resume) event=resumed ;;
    compact) exit 0 ;;          # same session, same context: nothing new
    *) event=started ;;
  esac
  # Outside a git repo ($HOME, /, ...) look only at the cwd's own widgets.json:
  # a recursive walk there can outlast the hook's timeout.
  depth=3
  if root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null); then
    plans=$(find_plans "$root")
  else
    root=$cwd
    depth=1
    plans=$(find_plans "$root" 1)
  fi
  if [ -z "$plans" ]; then
    # No plans, but widgets.json may declare standing agents (and the
    # orchestrator pane): open those, quietly and detached, like below.
    # agents-open.lua does nothing inside an agent's own session
    # ($AGENTWIDGETS_AGENT).
    if [ -n "${REX_BLOCK:-}" ] && [ -z "${AGENTWIDGETS_AGENT:-}" ] && command -v "$REX" >/dev/null 2>&1 &&
       find "$root" -maxdepth "$depth" -name widgets.json -not -path '*/node_modules/*' -exec grep -l '"agents"' {} + 2>/dev/null | grep -q .; then
      ( "$(dirname "$0")/widgets-open.sh" --quiet "$root" >/dev/null 2>&1 </dev/null & )
    fi
    exit 0
  fi
  printf '%s\n' "$plans" | while IFS= read -r p; do append "$p" "$event"; done

  live="" panes=""
  if [ -n "${REX_BLOCK:-}" ] && command -v "$REX" >/dev/null 2>&1 &&
     "$REX" --timeout 3s block types 2>/dev/null | grep -q "$PLANNER"; then
    live=1
    panes=$(open_planners)
    # In an agent's own tab ($AGENTWIDGETS_AGENT) this still opens the plan
    # panes; agents-open.sh, which widgets-open.sh runs last, checks the same
    # variable in shell and starts no agents.
    # Detached: opening panes can take seconds, and the hook's timeout would
    # otherwise kill the hook before the instructions below are printed.
    ( "$(dirname "$0")/widgets-open.sh" --quiet "$root" >/dev/null 2>&1 </dev/null & )
  fi
  # TODO(v2): when $live is empty because the server lacks $PLANNER (or any
  # flavor a widgets.json declares) but this is Rex, tell the agent to create
  # the pane itself, in this order: (1) if the server has Lua block types but
  # not this plugin, install it from nixstart's shared/dotfiles/rex/agent-widgets
  # (scripts/install.sh --rex, which ends with a non-disruptive
  # `rex config reload`), wait for the flavor, then run widgets-open.sh;
  # (2) else, if com.agentwidgets.checklist.checklist is listed, open one
  # checklist per plan seeded from the file (title from "# ", items from the
  # task lines with [ ]/[~]/[!]/[x] mapped to todo/doing/blocked/done, text
  # prefixed with its section) and mirror changes both ways by hand, the file
  # staying the source of truth; (3) else carry on with only the file. The
  # full spec is the TODO(v2) block at the top of widgets/planner/planner.lua.

  echo "This repo has plan files, declared in widgets.json:"
  TAB=$(printf '\t')
  printf '%s\n' "$plans" | while IFS= read -r p; do
    b=$(printf '%s\n' "$panes" | awk -F "$TAB" -v p="$p" '$1 == p { print $2; exit }')
    if [ -n "$b" ]; then
      echo "- $p (planner pane: $b)"
    elif [ -n "$live" ]; then
      echo "- $p (planner pane opening now; its ID: $(shq "$(dirname "$0")/widgets-open.sh") --which $(shq "$p"))"
    else
      echo "- $p"
    fi
  done
  cat <<EOF

Always work from them:
1. Read each plan file before you start, to see what is planned, in progress
   (\`- [~]\`), blocked (\`- [!]\`) and done (\`- [x]\`).
2. Keep them updated as you work: mark the task you start \`- [~]\`, mark it
   \`- [x]\` when done, \`- [!]\` when blocked, and add new tasks as \`- [ ]\`
   lines under the right heading. Edit only those markers and lines; leave the
   rest of the file as it is.
3. Done tasks stay visible: never delete or clear \`- [x]\` lines. They are the
   record of what was done.
4. For routine upkeep (marking tasks doing or done, adding tasks you found),
   you can hand the edit to a Haiku subagent as plan-keeper: spawn it with the
   Agent tool and model haiku, and tell it the plan file and exactly what to
   change. Keep judgment calls (re-planning, splitting tasks) yourself.
5. Who worked on a plan before you is in .project-log.jsonl beside it (one
   JSON object per line, newest last).
EOF
  if [ -n "$live" ]; then
    cat <<EOF
6. The Project planner pane beside you shows each plan live: your edits to the
   file appear in it at once, and the user's clicks in it write the file. You
   can also use its methods (rex block call -b BLOCK get / set_status / check /
   add / get_log), with the block ID above; see the rex-widgets skill.
EOF
  fi
  ;;
read)
  file=$(field "(.tool_input.file_path // .tool_input.absolute_path // .tool_input.path)")
  [ -n "$file" ] && [ -f "$file" ] || exit 0
  log="$(dirname "$file")/$LOG_NAME"
  [ -f "$log" ] || exit 0
  file=$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")
  # Only declared plans: the log's entries name the plan they belong to.
  # (-R + fromjson? skips torn or hand-edited lines, as the planner does.)
  jq -R -e --arg p "$file" 'fromjson? | select(.plan == $p)' "$log" >/dev/null 2>&1 || exit 0
  # Once per session start: skip when this session's last entry is a read.
  last=$(jq -R -r --arg s "$session_id" --arg p "$file" 'fromjson? | select(.session_id == $s and .plan == $p) | .event' "$log" 2>/dev/null | tail -1)
  [ "$last" = read ] && exit 0
  # The hook input for a tool call has no session name, so reuse what this
  # session's start entry recorded (when there is one).
  prev=$(jq -R -c --arg s "$session_id" 'fromjson? | select(.session_id == $s)' "$log" 2>/dev/null | tail -1)
  if [ -n "$prev" ]; then
    NAME_FROM_LOG=$(printf '%s' "$prev" | jq -r '.session_name // ""')
    PARENT_FROM_LOG=$(printf '%s' "$prev" | jq -r '.parent // "user"')
  fi
  append "$file" read
  ;;
*)
  echo "usage: project-hook.sh session-start|read [--agent claude|codex|gemini] < hook-input.json" >&2
  exit 2
  ;;
esac
exit 0
