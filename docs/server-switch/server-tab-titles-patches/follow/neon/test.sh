#!/bin/sh
# isolated contract test of the hook: sample stdin only, throwaway state, no agent involved
H=$(readlink -f "$1"); T=$(mktemp -d); trap 'rm -rf $T' EXIT
export NEON_CONTEXT_STATE=$T/state NEON_CONTEXT_FILE=$T/server.md; fail=0
printf '## This machine: the server\n\nYou run on the server. `tab-title set "TITLE"`.\n' > $NEON_CONTEXT_FILE
t() { if [ "$2" = ok ]; then echo "ok   $1"; else echo "FAIL $1"; fail=$((fail+1)); fi; }
o1=$(echo '{"conversationId":"ec33ebf9-0cba-4100-8142-c61503f6c587","invocationNum":1}' | $H)
echo "$o1" | jq -e '.injectSteps[0].systemMessage.systemMessage | contains("tab-title set")' >/dev/null && t "first turn: injects the Server text as a system message (documented shape)" ok || t "first turn injects" no
o2=$(echo '{"conversationId":"ec33ebf9-0cba-4100-8142-c61503f6c587","invocationNum":2}' | $H); [ "$o2" = '{}' ] && t "same conversation, next turn: nothing (once only)" ok || t "once only" no
o3=$(echo '{"conversationId":"11111111-2222-3333-4444-555555555555"}' | $H); echo "$o3" | jq -e '.injectSteps|length==1' >/dev/null && t "another conversation gets it too" ok || t "another conversation" no
[ "$(echo 'not json' | $H)" = '{}' ] && t "bad stdin: {} and exit 0" ok || t "bad stdin" no
[ "$(echo '{"conversationId":"../../etc/x"}' | $H)" = '{}' ] && t "a hostile conversationId is refused (no path escape)" ok || t "hostile id" no
ls $NEON_CONTEXT_STATE | grep -q '\.\.' && t "no odd file written" no || t "state holds only the two ids" ok
NEON_CONTEXT_FILE=$T/none sh -c "echo '{\"conversationId\":\"aaa\"}' | $H" | grep -qx '{}' && t "no Server text on this machine (an orb): {}" ok || t "missing file" no
echo "$o1" | jq -e . >/dev/null && t "all output is valid JSON" ok || t "valid json" no
jq -e '."server-context".PreInvocation[0].command' $(dirname $H)/hooks.json >/dev/null && t "hooks.json fragment parses and uses the documented PreInvocation shape" ok || t "hooks.json" no
[ $fail = 0 ] && echo "all passed" || echo "$fail FAILED"
