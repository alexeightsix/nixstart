#!/usr/bin/env bash
# Tests for agent-picker: fixtures only, no network. Run: tests/run.sh
cd "$(dirname "$0")/.." || exit 1
fx=tests/fixtures; fail=0
export AGENT_PICKER_NOW=$(date -d "$(jq -r .generatedAt $fx/live-snapshot.json)" +%s)
export AGENT_PICKER_COLS=100 AGENT_PICKER_ROWS=1   # a short, wide terminal: the list layout; tests/boxes_render.sh covers the boxes
check() { # name, haystack, needle
  if grep -qF -- "$3" <<<"$2"; then echo "ok   $1"; else echo "FAIL $1: missing '$3'"; fail=1; fi; }
absent() { if grep -qF -- "$3" <<<"$2"; then echo "FAIL $1: found '$3'"; fail=1; else echo "ok   $1"; fi; }
r() { AGENT_PICKER_URL=$1 ./agent-picker --render; }

out=$(r $fx/live-snapshot.json)
check "claude weekly shown" "$out" "1% used"
check "codex 16% shown" "$out" "16% used"
check "neon unavailable not invented" "$out" "usage unavailable (burn status: error)"
absent "no escape codes when piped" "$out" $'\e'

out=$(AGENT_PICKER_NOW=$(date -d "$(jq -r .generatedAt $fx/neon-studio.json)" +%s) r $fx/neon-studio.json)
check "neon usage says Studio measured it" "$out" "usage measured on Studio"
check "neon launch readiness is not claimed" "$out" "sign-in not verified"
check "neon limits shown" "$out" "5h Shared Gemini limits"
absent "no readiness note for claude/codex" "$(sed -n '/1 Claude/,/2 Neon/p;/3 Codex/,$p' <<<"$out")" "sign-in not verified"

out=$(r $fx/no-neon.json); check "missing agent says so" "$out" "burn does not report it"
out=$(r $fx/malformed.json); check "malformed snapshot" "$out" "unexpected"
out=$(r tests/fixtures/nonexistent.json); check "missing file" "$out" "unreadable"
out=$(AGENT_PICKER_URL=http://127.0.0.1:9/usage.json ./agent-picker --render); check "unreachable burn" "$out" "burn unreachable"
out=$(AGENT_PICKER_NOW=$((AGENT_PICKER_NOW+3600)) r $fx/live-snapshot.json); check "stale warning" "$out" "60m old"

# Interactive, through a pty: keys are typed in, the launch command is printed (DRY).
key() { # keys, expected
  got=$(printf "$1" | AGENT_PICKER_DRY=1 AGENT_PICKER_URL=/nonexistent script -qec ./agent-picker /dev/null | tr -d '\r' | sed 's/.*would run/would run/' | grep -a '^would run' | head -1)
  if [ "$got" = "would run: $2" ]; then echo "ok   keys $1 -> $2"; else echo "FAIL keys $1: got '$got'"; fail=1; fi; }
export AGENT_PICKER_CLAUDE=C AGENT_PICKER_NEON=N AGENT_PICKER_CODEX=X
key '\n' C
key '2' N
key '3' X
key '\033[B\n' N
key '\033[A\n' X
key 'jj\n' X
key 'kk\n' N
key 'rr3' X
got=$(printf 'q' | AGENT_PICKER_DRY=1 AGENT_PICKER_URL=/nonexistent script -qec ./agent-picker /dev/null | grep -ac 'would run')
[ "$got" = 0 ] && echo "ok   q launches nothing" || { echo "FAIL q launched"; fail=1; }
# --then-shell: after an agent, or on q, the tab becomes a shell
tkey() { got=$(printf "$1" | AGENT_PICKER_DRY=1 AGENT_PICKER_SHELL=ZSH AGENT_PICKER_URL=/nonexistent script -qec "./agent-picker --then-shell" /dev/null | tr -d '\r' | sed 's/.*would run/would run/' | grep -a '^would run' | tr '\n' '|')
  if [ "$got" = "$2" ]; then echo "ok   then-shell keys $1"; else echo "FAIL then-shell $1: got '$got'"; fail=1; fi; }
tkey '2' 'would run: N|would run shell: ZSH|'
tkey 'q' 'would run shell: ZSH|'
tkey '\033' 'would run shell: ZSH|'
# Order: most remaining (of the most constrained displayed limit) first, unknown last
names() { grep -E '^ +[0-9] ' <<<"$1" | sed -E 's/^ +[0-9] //' | tr '\n' ' '; }
now_of() { AGENT_PICKER_NOW=$(date -d "$(jq -r .generatedAt $1)" +%s); }
out=$(AGENT_PICKER_NOW=$(date -d "$(jq -r .generatedAt $fx/neon-studio.json)" +%s) r $fx/neon-studio.json)
[ "$(names "$out")" = "Neon Claude Codex " ] && echo "ok   order: 100% > 98% > 74% remaining" || { echo "FAIL order neon-studio: $(names "$out")"; fail=1; }
out=$(r $fx/live-snapshot.json)
[ "$(names "$out")" = "Claude Codex Neon " ] && echo "ok   order: unknown (neon error) last" || { echo "FAIL order live: $(names "$out")"; fail=1; }
out=$(r $fx/no-neon.json)
[ "$(names "$out")" = "Claude Codex Neon " ] && echo "ok   order: agent burn omits goes last" || { echo "FAIL order no-neon: $(names "$out")"; fail=1; }
out=$(r /nonexistent)
[ "$(names "$out")" = "Claude Neon Codex " ] && echo "ok   order: burn unreadable keeps the default order" || { echo "FAIL order unreadable: $(names "$out")"; fail=1; }
# interactive: the number is the displayed position, so 1 is the most remaining
got=$(printf '1' | AGENT_PICKER_DRY=1 AGENT_PICKER_URL=$fx/neon-studio.json script -qec ./agent-picker /dev/null | tr -d '\r' | sed 's/.*would run/would run/' | grep -a '^would run' | head -1)
[ "$got" = "would run: N" ] && echo "ok   key 1 starts the top (Neon) option" || { echo "FAIL key 1 with order: '$got'"; fail=1; }
got=$(printf '3' | AGENT_PICKER_DRY=1 AGENT_PICKER_URL=$fx/neon-studio.json script -qec ./agent-picker /dev/null | tr -d '\r' | sed 's/.*would run/would run/' | grep -a '^would run' | head -1)
[ "$got" = "would run: X" ] && echo "ok   key 3 starts the bottom (Codex) option" || { echo "FAIL key 3 with order: '$got'"; fail=1; }
exit $fail
