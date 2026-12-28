#!/usr/bin/env bash
# The composed flow (project step -> provider boxes) through a pty (`script`), keys typed in chunks. Synthetic project
# registry, fake provider launchers, sentinel rex/orbs/ssh/curl/systemctl that only log. Meant to run inside tests/sandbox.sh.
#   tests/sandbox.sh --host orb-test tests/compose_pty.sh
cd "$(dirname "$0")/.." || exit 1
[ -e /var/cache/shared ] && { echo "STOP: not isolated (/var/cache/shared visible); run inside tests/sandbox.sh"; exit 97; }
T=$(mktemp -d "${TMPDIR:?}/pty.XXXXXX"); trap 'rm -rf "$T"' EXIT
fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail + 1)); }
mkdir -p "$T/bin" "$T/sentinel"
for p in claude neon codex; do printf '#!/bin/sh\necho "FAKE-LAUNCH %s"\necho %s >> %s/launches\n' "$p" "$p" "$T" > "$T/bin/fake-$p"; done
printf '#!/bin/sh\necho "FAKE-SHELL $*"\n' > "$T/bin/fake-shell"
for s in rex orbs ssh curl systemctl tailscale; do printf '#!/bin/sh\necho "%s $*" >> %s/sentinel.log\nexit 1\n' "$s" "$T" > "$T/sentinel/$s"; done
chmod +x "$T"/bin/* "$T"/sentinel/*
export PATH="$T/sentinel:$PATH" NO_COLOR=1 XDG_CACHE_HOME=$T/cache
export AGENT_PICKER_URL=$PWD/tests/fixtures/neon-studio.json AGENT_PICKER_NOW=$(date -d "$(jq -r .generatedAt tests/fixtures/neon-studio.json)" +%s)
export AGENT_PICKER_PROJECTS=$T/list.json AGENT_PICKER_CLAIMS=$T/claims AGENT_PICKER_CACHE=$T/pc
export AGENT_PICKER_CLAUDE=$T/bin/fake-claude AGENT_PICKER_NEON=$T/bin/fake-neon AGENT_PICKER_CODEX=$T/bin/fake-codex AGENT_PICKER_SHELL=$T/bin/fake-shell
export AGENT_PICKER_COLS=100 AGENT_PICKER_ROWS=40
unset AGENT_PICKER_HOST   # the default comes from hostname: the sandbox is called orb-test
reg() { echo "$1" > "$T/list.json"; }
REG3='{"default":"Default","projects":["Default","Alpha","Beta"],"assigned":{"orb-other":"Alpha"}}'
reg "$REG3"
run() { # keys ("|" = a pause), args... -> OUT (screen text)
  local keys=$1 chunk; shift
  rm -rf "$T/claims" "$T/launches"
  OUT=$( { IFS='|' read -ra parts <<<"$keys"; for chunk in "${parts[@]}"; do printf "$chunk"; sleep 0.35; done; sleep 0.4; } \
    | timeout 25 script -qec "./agent-picker $*" /dev/null | tr -d '\r' | sed 's/\x1b\[H/\n/g; s/\x1b\[[0-9;?]*[A-Za-z]//g')
}
claim() { jq -c . "$T/claims/$(hostname).json" 2>/dev/null; }
launched() { cat "$T/launches" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
has() { grep -qF -- "$1" <<<"$OUT"; }

[ "$(hostname)" = orb-test ] || { echo "STOP: expected the sandbox hostname orb-test, got $(hostname)"; exit 97; }
echo "== project step: blank default, existing, new"
run '\n|\n'
has "Which project is this orb in?" && ok "an orb with no project is asked (host from hostname)" || bad "not asked"
grep -q '^> ( none for now )' <<<"$OUT" && ok "the highlighted answer starts blank (none for now)" || bad "blank not highlighted"
has "1 Default  (default)" && has "2 Alpha" && has "3 Beta" && ok "existing projects listed, the default marked" || bad "list"
[ -z "$(claim)" ] && has "Start an agent" && [ "$(launched)" = neon ] && ok "enter on blank: no claim, then the boxes; enter starts the top box (Neon)" || bad "blank: claim=$(claim) launched=$(launched)"
run '2|2'
[ "$(claim)" = '{"project":"Alpha","create":false}' ] && [ "$(launched)" = claude ] && ok "digit 2 = Alpha at once; digit 2 on the boxes = Claude" || bad "digit: $(claim) / $(launched)"
has "project Alpha" && ok "the chosen project shows beside the agent title" || bad "context label"
run '\033[B|\033[B|\n|3'
[ "$(claim)" = '{"project":"Alpha","create":false}' ] && [ "$(launched)" = codex ] && ok "down down enter = Alpha (blank, Default, Alpha)" || bad "arrows: $(claim) / $(launched)"
run 'j|j|j|\n|1'
[ "$(claim)" = '{"project":"Beta","create":false}' ] && ok "j moves like down" || bad "j: $(claim)"
run '\n|\n'
grep -q '^> ( none for now )' <<<"$OUT" && has "3 Beta  (last used)" && [ -z "$(claim)" ] && ok "last used is marked but blank stays the default" || bad "last used: $(claim)"
run 'n|Gamma\n|1'
[ "$(claim)" = '{"project":"Gamma","create":true}' ] && [ "$(launched)" = neon ] && ok "n + name: new project (create: true), then the boxes" || bad "new: $(claim) / $(launched)"
run 'n|Beta\n|1'
[ "$(claim)" = '{"project":"Beta","create":false}' ] && ok "n + an existing name: that project (create: false)" || bad "n existing: $(claim)"
run 'n|\n|s|1'
[ -z "$(claim)" ] && has "Which project" && [ "$(launched)" = neon ] && ok "n + empty name: back to the list (blank new-name field)" || bad "n empty: $(claim)"
run 'n|../evil\n|s|1'
[ -z "$(claim)" ] && has "not a project name" && ok "a bad new name is refused, said, nothing written" || bad "bad name: $(claim)"
run 'n|Orbs\n|s|1'
[ -z "$(claim)" ] && ok "the reserved name Orbs is refused" || bad "Orbs: $(claim)"
run 's|1'
[ -z "$(claim)" ] && [ "$(launched)" = neon ] && ok "s skips: no claim" || bad "skip"
run '9|\n|\033'
[ -z "$(claim)" ] && has "Which project" && ok "a digit with no such project does nothing" || bad "9: $(claim)"

echo "== cancel and the terminal jump"
run '\033'
[ -z "$(claim)" ] && [ -z "$(launched)" ] && ! has "Start an agent" && ok "esc on the project step: cancel, nothing written, nothing started" || bad "esc: $(claim) $(launched)"
run 'q'
[ -z "$(claim)" ] && [ -z "$(launched)" ] && ok "q: same" || bad "q"
run 't'
has "[ t  Terminal · no agent ]" && [ -z "$(claim)" ] && [ -z "$(launched)" ] && ok "t on the project step: Terminal button shown; nothing written or started" || bad "t project: $(claim) $(launched)"
run 't' --then-shell
has "FAKE-SHELL -l" && [ -z "$(launched)" ] && ok "--then-shell + t: becomes the shell" || bad "then-shell t"
run '2|t'
[ "$(claim)" = '{"project":"Alpha","create":false}' ] && [ -z "$(launched)" ] && has "[ t  Terminal · no agent ]" && ok "t on the boxes: no agent (the project already chosen stays chosen)" || bad "t boxes: $(launched)"
run '2|\033'
[ -z "$(launched)" ] && ok "esc on the boxes: nothing started" || bad "esc boxes"
has "t terminal" && ok "the footer names the terminal key" || bad "footer"

echo "== when the step is not shown"
reg '{"default":"Default","projects":["Default","Alpha"],"assigned":{"orb-test":"Alpha"}}'
run '1'; ! has "Which project" && [ "$(launched)" = neon ] && ok "an orb that already has a project: not asked" || bad "assigned"
reg "$REG3"
mv "$T/list.json" "$T/gone"; run '1'; mv "$T/gone" "$T/list.json"
! has "Which project" && [ "$(launched)" = neon ] && ok "no registry published: no step, boxes as before" || bad "no list"
reg '{"projects":"not-an-array"}'; run '1'; ! has "Which project" && ok "a malformed registry: no step" || bad "malformed reg"
reg "$REG3"
AGENT_PICKER_ASK_PROJECT=0 run '1'; ! has "Which project" && ok "AGENT_PICKER_ASK_PROJECT=0: never" || bad "ask 0"
AGENT_PICKER_HOST=server run '1'; ! has "Which project" && [ ! -d "$T/claims" ] && ok "outside an orb: not asked, nothing written" || bad "server"
AGENT_PICKER_HOST=server AGENT_PICKER_ASK_PROJECT=1 run '2|s|1'
has "Which project" && [ ! -e "$T/claims/server.json" ] && has "could not write the project claim" && ok "forced on a non-orb: asked, but no claim file for a non-orb name" || bad "non-orb claim"
run '1' --project Alpha; [ "$(claim)" = '{"project":"Alpha","create":false}' ] && ! has "Which project" && ok "--project: no screen" || bad "--project $(claim)"
run '1' --new-project Delta; [ "$(claim)" = '{"project":"Delta","create":true}' ] && ok "--new-project: create" || bad "--new-project $(claim)"
run '1' --project ../x; [ -z "$(claim)" ] && has "not a name that a project can have" && ok "bad --project: nothing written" || bad "bad --project"
run '1' --no-project; [ -z "$(claim)" ] && ! has "Which project" && ok "--no-project: not asked" || bad "--no-project"
out=$(./agent-picker --render); ! grep -q "Which project" <<<"$out" && [ ! -d "$T/claims" ] && ok "--render: no step, no claim" || bad "render"

echo "== hostile and large registries"
reg '{"default":"Default","projects":["Default","\u001b[31mRED","../up","x/y","'"$(printf 'L%.0s' {1..40})"'",42,null,"Ok name"],"assigned":{}}'
run 's|1'
! grep -q $'\e\[31m' <<<"$OUT" && ! has "../up" && ! has "x/y" && ! has "LLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLL" && has "2 Ok name" && ok "invalid names, escapes, numbers and nulls are not listed" || bad "hostile list"
reg "$(jq -nc '{default:"P01",projects:[range(1;61)|"P\(.|tostring|if length<2 then "0"+. else . end)"],assigned:{}}')"
AGENT_PICKER_ROWS=16 run 's|1'; n=$(grep -cE '^ +[0-9]? ?P[0-9]{2}' <<<"$(tail -n 20 <<<"$OUT")")
has "↓" && ok "60 projects at 16 rows: a scrolled window, the rest counted ($n rows shown)" || bad "scroll"
AGENT_PICKER_ROWS=16 run "$(printf 'j|%.0s' {1..50})\n|1"
[ "$(claim)" = '{"project":"P50","create":false}' ] && ok "at most 50 projects; arrows reach the 50th past the window" || bad "far project: $(claim)"
reg "$REG3"

echo "== narrow and short terminals (project step)"
for c in 60 40 24 12; do AGENT_PICKER_COLS=$c run 's|\033'; scr=$(grep -n 'Which' <<<"$OUT" | head -1 | cut -d: -f1); [ -n "$scr" ] || { bad "$c cols: project screen not seen"; continue; }
  pmax=$(sed -n "$scr,\$p" <<<"$OUT" | sed '/Start an agent/,$d' | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
  amax=$(sed -n '/Start an agent/,$p' <<<"$OUT" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
  [ "$pmax" -le "$c" ] && ok "$c columns: project step fits ($pmax)" || bad "$c cols: project step $pmax"
  if [ "$c" -ge 24 ]; then [ "$amax" -le "$c" ] && ok "$c columns: the agent screen after it fits ($amax)" || bad "$c cols: agent screen $amax"
  else echo "note $c columns: agent screen $amax wide (inherited: the frozen stack layout keeps 10 text columns minimum)"; fi; done
AGENT_PICKER_COLS=100 AGENT_PICKER_ROWS=6 run '2|1'; [ "$(claim)" = '{"project":"Alpha","create":false}' ] && ok "6 rows: still usable by keys" || bad "6 rows"

echo "== the shared-pool interface (no reservation is made here)"
printf '#!/bin/sh\necho "POOL $1 $2 project=[$AGENT_PICKER_PROJECT] new=$AGENT_PICKER_PROJECT_NEW host=$AGENT_PICKER_HOST" | tee -a %s/pool.log\nexit 0\n' "$T" > "$T/bin/pool-yes"
printf '#!/bin/sh\necho "POOL-NO $2" >> %s/pool.log\nexit 4\n' "$T" > "$T/bin/pool-no"; chmod +x "$T/bin/pool-yes" "$T/bin/pool-no"
rm -f "$T/pool.log"; AGENT_PICKER_POOL_STEP=$T/bin/pool-yes run '2|3'
grep -q 'POOL agent codex project=\[Alpha\] new=0 host=orb-test' "$T/pool.log" && [ "$(launched)" = codex ] && ok "pool step runs once before the start, with provider, project, host; exit 0 starts" || bad "pool yes: $(cat "$T/pool.log")"
rm -f "$T/pool.log"; AGENT_PICKER_POOL_STEP=$T/bin/pool-no run 's|2|t'
[ -z "$(launched)" ] && has "the pool step said no (status 4): Claude not started" && grep -q 'POOL-NO claude' "$T/pool.log" && ok "pool step refuses: not started, said, back on the boxes (then t leaves)" || bad "pool no: $(launched)"
rm -f "$T/pool.log"; AGENT_PICKER_POOL_STEP=$T/bin/pool-yes run 's|t'
[ ! -e "$T/pool.log" ] && ok "the Terminal button never runs the pool step" || bad "pool on terminal"
AGENT_PICKER_POOL_STEP=$T/nope run 's|1|t'; [ -z "$(launched)" ] && has "pool step not runnable" && ok "a missing pool step blocks the start (fail closed) and says so" || bad "pool missing"
run 's|1'; [ "$(launched)" = neon ] && ok "unset pool step: no step" || bad "pool unset"

echo "== nothing outside the claim file"
[ ! -s "$T/sentinel.log" ] && ok "never called rex, orbs, ssh, curl, systemctl or tailscale (moves no tab or window)" || bad "sentinels: $(cat "$T/sentinel.log")"
grep -qE 'transfer_window|session\.|rex |orbs ' agent-picker && bad "the picker mentions a tab-moving call" || ok "the picker has no rex/orbs/transfer call in its code"
echo; [ $fail -eq 0 ] && echo "all passed" || echo "$fail FAILED"; [ $fail -eq 0 ]
