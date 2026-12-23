#!/bin/sh
# Claude Code SessionStart hook. Whatever this prints is added to the
# session's context.
#
# 1. Inside Rex: brief the agent on the widgets its Rex server offers. Built
#    from the live server (`rex block types --json`), so a new widget is in the
#    brief as soon as Rex loads it; each widget's description says when to use
#    it.
# 2. Anywhere: when the session's repo has widgets.json files that declare plan
#    files (PROJECT.md), scripts/project-hook.sh logs the session beside each
#    plan, opens the planner panes (in Rex), and tells the agent to read the
#    plans first and keep them updated. The TODO(v2) for servers without the
#    planner flavor sits next to that code in project-hook.sh.
# Prints nothing when neither applies. Installed by scripts/install.sh.

input=$(cat 2>/dev/null || true)

if [ -n "${REX_BLOCK:-}" ] && command -v rex >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  widgets=$(rex --timeout 3s block types --json 2>/dev/null | jq -r '
    [.creators[]? | select(.name | startswith("com.agentwidgets.")) | .flavors[]?]
    | .[] | "- \(.title) (`\(.flavor)`): \(.description)"' 2>/dev/null)
  if [ -n "$widgets" ]; then
    cat <<EOF
You are running in a Rex pane (REX_BLOCK=$REX_BLOCK). Rex widgets are available:
live panes beside yours that you update and the user can use with the keyboard.

$widgets

Reach for one when its use case fits the task. Open it beside you with
\`rex block new FLAVOR '{...options}' -b "\$REX_BLOCK" --focus=false\`, save the
block ID it prints, and always pass \`-b BLOCK\` to \`rex block call\` (without -b
the call goes to your own terminal). Load the rex-widgets skill for the methods
and rules before using one.

EOF
  fi
fi

printf '%s' "$input" | "$(dirname "$0")/project-hook.sh" session-start --agent claude
exit 0
