# Claude Code PreToolUse hook (matcher: Bash). A subagent's command runs in a cgroup
# slice of its own, app-agent-<id>.slice, so each subagent has its own memory and CPU
# budget, shared by everything it runs. The main agent's commands are left alone; its
# whole pane is capped already (hosts/server/limits.nix).
#   AGENT_MEM (4G) and AGENT_CORES (4) set the budget. A command that starts with
#   `capped` keeps the limits it asks for.
input=$(cat)
agent=$(jq -r '.agent_id // empty' <<<"$input")
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
[ -n "$agent" ] && [ -n "$cmd" ] || exit 0
case $cmd in capped\ *) exit 0 ;; esac

slice="app-agent-${agent//[^a-zA-Z0-9]/}.slice"
mem=${AGENT_MEM:-4G}
cores=${AGENT_CORES:-4}
systemctl --user set-property --runtime "$slice" \
  MemoryHigh="$mem" MemoryMax="$mem" MemorySwapMax=512M CPUQuota="$((cores * 100))%" >/dev/null 2>&1 || true

wrapped="systemd-run --user --scope --quiet --collect --slice=$slice -- bash -c $(printf %q "$cmd")"
jq -n --arg c "$wrapped" --argjson ti "$(jq '.tool_input' <<<"$input")" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", updatedInput: ($ti + {command: $c})}}'
