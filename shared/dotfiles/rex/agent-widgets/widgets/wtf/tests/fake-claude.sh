#!/bin/sh
# A stand-in for `claude -p` in tests/gather_test.lua. It appends its argv
# (one argument per line, then "--") to $FAKE_DIR/claude.argv and prints canned
# output shaped like the real thing:
#   stream-json runs: an init event (Linear and Fathom with the statuses in
#     $FAKE_LINEAR and $FAKE_FATHOM, default connected), tool calls with their
#     results, then a result event. $FAKE_NOTOOLS=N makes the first N runs
#     answer without calling a tool. Each run reports a cost of $FAKE_COST
#     (default 0.01) dollars.
#   --output-format json runs (the brief): { "result": "<markdown>" }.
set -eu
d=${FAKE_DIR:?}
for a in "$@"; do printf '%s\n' "$a"; done >>"$d/claude.argv"
echo -- >>"$d/claude.argv"
prompt=$2
format=json
case " $* " in *" stream-json "*) format=stream ;; esac
if [ $format = json ]; then
  cat >/dev/null   # the context arrives on stdin
  printf '{"type":"result","total_cost_usd":'"${FAKE_COST:-0.01}"',"is_error":false,"result":"## What it is\\nA made-up brief [Linear]."}\n'
  exit 0
fi
n=$(cat "$d/runs" 2>/dev/null || echo 0); n=$((n + 1)); echo $n >"$d/runs"
lin=${FAKE_LINEAR:-connected} fat=${FAKE_FATHOM:-connected}
printf '{"type":"system","subtype":"init","mcp_servers":[{"name":"claude.ai Linear","status":"%s"},{"name":"claude.ai Fathom","status":"%s"}]}\n' "$lin" "$fat"
if [ "$n" -le "${FAKE_NOTOOLS:-0}" ]; then
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":"OK"}]}}\n'
  printf '{"type":"result","total_cost_usd":'"${FAKE_COST:-0.01}"',"is_error":false,"result":"OK"}\n'
  exit 0
fi
call() {  # call ID TOOL RESULT_JSON
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"%s","name":"%s","input":{}}]}}\n' "$1" "$2"
  jq -cn --arg id "$1" --arg c "$3" '{type:"user",message:{content:[{type:"tool_result",tool_use_id:$id,content:$c}]}}'
}
case $prompt in
  *GetCurrentUser*)
    [ "$lin" = connected ] || { printf '{"type":"result","total_cost_usd":'"${FAKE_COST:-0.01}"',"result":"no tools"}\n'; exit 0; }
    call t1 mcp__claude_ai_Linear__ListIssues '{"page":{"hasMore":true},"issues":[{"identifier":"ACME-2","title":"Two","updatedAt":"2026-12-02T00:00:00Z"},{"identifier":"ACME-1","title":"One","updatedAt":"2026-12-01T00:00:00Z"}]}'
    call t2 mcp__claude_ai_Linear__ListIssues '{"page":{"hasMore":false},"issues":[{"identifier":"ACME-3","title":"Three","updatedAt":"2026-12-03T00:00:00Z"},{"identifier":"ACME-1","title":"One","updatedAt":"2026-12-01T00:00:00Z"},{"identifier":"ACME-9","title":"Gone","trashed":true}]}'
    call t3 mcp__claude_ai_Linear__GetCurrentUser '{"id":"u-1","name":"Sam Rivera","email":"x"}' ;;
  *RetrieveEntities*)
    [ "$lin" = connected ] || { printf '{"type":"result","total_cost_usd":'"${FAKE_COST:-0.01}"',"result":"no tools"}\n'; exit 0; }
    call t1 mcp__claude_ai_Linear__RetrieveEntities '{"entities":[{"identifier":"ACME-7","title":"Seven","gitBranchName":"sam/acme-7","comments":{"items":[{"body":"hi"}]},"pullRequests":[{"url":"https://github.com/acme/shop/pull/12"}],"attachments":[]}]}'
    call t2 mcp__claude_ai_Linear__QueryIssueActivity '{"timeline":[{"at":"2026-12-01","actor":"Sam","description":"created"}]}' ;;
  *Fathom*)
    [ "$fat" = connected ] && call f1 mcp__claude_ai_Fathom__find_relevant_meetings '{"search_id":"s1"}'
    printf '{"type":"result","total_cost_usd":'"${FAKE_COST:-0.01}"',"is_error":false,"result":"","structured_output":{"meetings":[{"title":"Standup","url":"https://fathom.video/calls/1","excerpts":[{"timestamp":"01:00","text":"about ACME-7"}]}],"searched":["ACME-7"]}}\n'
    exit 0 ;;
esac
printf '{"type":"result","total_cost_usd":'"${FAKE_COST:-0.01}"',"is_error":false,"result":"OK"}\n'
