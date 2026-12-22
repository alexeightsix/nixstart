#!/bin/sh
# Claude Code SessionStart hook: brief the agent on the widgets its Rex server
# offers. Whatever this prints is added to the session's context.
#
# Built from the live server (`rex block types --json`), so a new widget is in
# the brief as soon as Rex loads it; each widget's description says when to
# use it. Prints nothing outside Rex, or when the server has no widgets.
# Installed by scripts/install.sh.

[ -n "${REX_BLOCK:-}" ] || exit 0
command -v rex >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || exit 0

widgets=$(rex --timeout 3s block types --json 2>/dev/null | jq -r '
  [.creators[]? | select(.name | startswith("com.agentwidgets.")) | .flavors[]?]
  | .[] | "- \(.title) (`\(.flavor)`): \(.description)"' 2>/dev/null)
[ -n "$widgets" ] || exit 0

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
