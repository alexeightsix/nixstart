#!/usr/bin/env bash
# The composed flow in a REAL Rex terminal on a PRIVATE Rex server (own socket in a temp dir, --restore=false, empty config):
# clicks through Rex's pty and emulator, keys through Rex's key encoder, resize through Rex's resize, modes from the emulator.
# Synthetic registry, DRY launches (fake commands C/N/X), claims in the temp dir. Meant to run inside tests/sandbox.sh:
#   tests/sandbox.sh --host orb-test tests/compose_rex.sh REX_BINARY
set -uo pipefail
REX=${1:?usage: compose_rex.sh REX_BINARY}; HERE=$(cd "$(dirname "$0")/.." && pwd); PK=$HERE/agent-picker; FX=$HERE/tests/fixtures
[ -e /var/cache/shared ] && { echo "STOP: not isolated (/var/cache/shared visible)"; exit 97; }
[ "$(hostname)" = orb-test ] || { echo "STOP: expected the sandbox hostname orb-test"; exit 97; }
export LC_ALL=C.UTF-8
T=$(mktemp -d "${TMPDIR:?}/rex.XXXXXX"); chmod 700 "$T"
export HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg XDG_STATE_HOME=$T/st XDG_DATA_HOME=$T/data XDG_CACHE_HOME=$T/cache REX_SERVER=unix://$T/s.sock PATH="$(dirname "$REX"):$PATH"
unset REX_SESSION REX_BLOCK REX_CLIENT REX_BIN_DIR; mkdir -p "$HOME" "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"; : > "$T/init.lua"
rex() { case $REX_SERVER in "unix://$T/"*) command rex "$@" ;; *) echo "STOP: rex would talk to $REX_SERVER" >&2; exit 97 ;; esac; }
"$REX" server run --listen "$REX_SERVER" --state-dir "$T/state" --config "$T/init.lua" --restore=false > "$T/server.log" 2>&1 & SRV=$!
trap 'kill $SRV 2>/dev/null; wait 2>/dev/null; rm -rf "$T"' EXIT
for i in $(seq 50); do [[ -S $T/s.sock ]] && break; sleep 0.2; done
[[ -S $T/s.sock ]] || { echo "STOP: private server did not start"; cat "$T/server.log"; exit 97; }
fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail + 1)); }
rex new Test >/dev/null 2>&1
rex run -s Test --label t --focus=false -- bash --norc >/dev/null; sleep 0.8; B=$(rex block ls -s Test | awk '$4=="t"{print $2}')
NOW=$(date -d "$(jq -r .generatedAt "$FX/neon-studio.json")" +%s)
REG3='{"default":"Default","projects":["Default","Alpha","Beta"],"assigned":{"orb-other":"Alpha"}}'
reg() { echo "$1" > "$T/list.json"; }
size() { rex block call -b "$B" resize "{\"columns\":$1,\"rows\":$2}" >/dev/null; sleep 0.4; }
scr() { rex block call -b "$B" format '{"format":"text","area":{"from":{"tag":"active","x":0,"y":0}}}' | jq -r .content; }
mode() { rex block call -b "$B" modes | jq -r --argjson n "$1" '[.modes[] | select(.number == $n and ((.ansi // false) | not)) | .set][0]'; }
typeline() { rex block call -b "$B" input "$(jq -nc --arg t "$1" '{parts:[{text:$t},{key:"enter"}]}')" >/dev/null; }
raw() { rex block call -b "$B" input "$(jq -nc --arg t "$1" '{parts:[{text:$t}]}')" >/dev/null; sleep 0.25; }
key() { rex send-key -s Test -b t "$@"; sleep 0.35; }
waitfor() { local i; for i in $(seq 40); do scr | grep -qE -- "$1" && return 0; sleep 0.2; done; return 1; }
gone() { local i; for i in $(seq 25); do scr | grep -qE -- "$1" || return 0; sleep 0.2; done; return 1; }
claim() { jq -c . "$T/claims/orb-test.json" 2>/dev/null; }
start() { # [extra env] [args] -> a fresh picker on the project step (or the boxes when no step)
  rm -rf "$T/claims"
  typeline "clear; env AGENT_PICKER_URL=$FX/neon-studio.json AGENT_PICKER_NOW=$NOW AGENT_PICKER_DRY=1 AGENT_PICKER_CLAUDE=C AGENT_PICKER_NEON=N AGENT_PICKER_CODEX=X AGENT_PICKER_CACHE=$T/pc AGENT_PICKER_PROJECTS=$T/list.json AGENT_PICKER_CLAIMS=$T/claims ${1:-} $PK ${2:-}"
  waitfor 'Which project|Start an agent'; sleep 0.3; }
row() { scr | grep -n -m1 -E -- "$1" | cut -d: -f1; }   # the screen row (1-based) of the first line matching
click() { raw "$(printf '\e[<%d;%d;%dM\e[<%d;%d;%dm' "${3:-0}" "$1" "$2" "${3:-0}" "$1" "$2")"; sleep 0.3; }
ran() { scr | grep -oE 'would run: [A-Z]+' | tail -1; }
on_projects() { scr | grep -q 'Which project' && ! scr | grep -q 'would run'; }
on_boxes() { scr | grep -q 'Start an agent' && ! scr | grep -q 'would run'; }
clean() { [ "$(mode 1000)" != true ] && [ "$(mode 1006)" != true ] && [ "$(mode 25)" = true ]; }
geom() { S=$(scr); TY=$(grep -n -m1 -E '^ *[│┃] (▶| ) [0-9] ' <<<"$S" | cut -d: -f1); BX=(); local top i; top=$(sed -n "$((TY - 1))p" <<<"$S"); for ((i = 0; i < ${#top}; i++)); do [[ ${top:$i:1} == [┌┏] ]] && BX+=($((i + 1))); done; }
reg "$REG3"

echo "== project step in a real terminal"
size 100 30; start
on_projects && [ "$(mode 1000)" = true ] && [ "$(mode 1006)" = true ] && [ "$(mode 25)" = false ] && ok "project step drawn; mouse reporting on, cursor hidden" || bad "project step modes: 1000=$(mode 1000) cursor=$(mode 25)"
scr | grep -q '^> ( none for now )' && ok "blank is highlighted" || bad "blank not highlighted"
echo "== one click on a project row"
click 10 "$(row '^[> ] 2 Alpha')"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Alpha","create":false}' ] && scr | grep -q 'project Alpha' && ok "click on Alpha: claim Alpha, then the boxes, labelled" || bad "click Alpha: $(claim)"
geom; [ ${#BX[@]} -eq 3 ] && ok "boxes after the project step: three, corners at ${BX[*]}" || bad "boxes: ${BX[*]:-none}"
click $((BX[1] + 4)) $((TY + 2)); [ "$(ran)" = "would run: C" ] && clean && ok "then one click on box 2 starts Claude; terminal clean" || bad "box click after project: $(ran)"
start; click 30 "$(row '^[> ] 3 Beta')"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Beta","create":false}' ] && ok "a click far right on a row still counts (the row is full width)" || bad "far-right row click: $(claim)"; key q
start; click 4 "$(row '^> \( none for now \)')"; waitfor 'Start an agent'; [ -z "$(claim)" ] && on_boxes && ok "click on blank: no claim, the boxes" || bad "blank click: $(claim)"; key q
echo "== new project by click"
start; click 6 "$(row 'New project')"; waitfor 'New project name'; [ "$(mode 1000)" != true ] && [ "$(mode 25)" = true ] && ok "new-name prompt: mouse reporting off, cursor shown while typing" || bad "prompt modes: 1000=$(mode 1000) cursor=$(mode 25)"
typeline "Gamma"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Gamma","create":true}' ] && [ "$(mode 1000)" = true ] && ok "typed name: create claim; mouse back on the boxes" || bad "new by click: $(claim)"
key q
start; click 6 "$(row 'New project')"; waitfor 'New project name'; typeline ""; waitfor 'Which project'; on_projects && [ "$(mode 1000)" = true ] && [ -z "$(claim)" ] && ok "empty name: back to the list, mouse on again" || bad "empty name"
key q
echo "== the Terminal button"
start; TR=$(row 'Terminal · no agent'); click 5 "$TR"; gone 'Which project'; [ -z "$(claim)" ] && ! scr | grep -q 'would run' && clean && ok "click Terminal on the project step: nothing written, nothing started, terminal clean" || bad "terminal click (project): $(claim)"
start; key s; waitfor 'Start an agent'; TR=$(row 'Terminal · no agent'); click 5 "$TR"; gone 'Start an agent'; ! scr | grep -q 'would run' && clean && ok "click Terminal on the boxes: nothing started, terminal clean" || bad "terminal click (boxes): $(ran)"
start '' --then-shell; key s; waitfor 'Start an agent'; click 5 "$(row 'Terminal · no agent')"; sleep 0.5; scr | grep -q 'would run shell' && ! scr | grep -q 'would run: ' && clean && ok "--then-shell: Terminal button becomes the shell" || bad "then-shell terminal"
echo "== clicks on the project step that must NOT act"
start; Y=$(row 'New project'); click 5 $((Y + 1)); on_projects && ok "the blank line under New project: nothing" || bad "gap click acted"
click 40 "$(row 'Terminal · no agent')"; on_projects && ok "right of the Terminal button: nothing" || bad "beside button acted"
click 2 "$(row 'Terminal · no agent')"; on_projects && ok "left of the Terminal button: nothing" || bad "left of button acted"
click 5 1; click 5 2; on_projects && [ -z "$(claim)" ] && ok "the heading lines: nothing" || bad "heading acted"
click 5 29; on_projects && ok "below everything: nothing" || bad "below acted"
raw "$(printf '\e[<0;5;%dM\e[<0;5;%dm' "$(row '^[> ] 2 Alpha')" "$(row '^[> ] 3 Beta')")"; on_projects && [ -z "$(claim)" ] && ok "press on Alpha, release on Beta: nothing" || bad "drag acted: $(claim)"
for b in 1 2 16 32 64 65 4 8; do click 5 "$(row '^[> ] 2 Alpha')" $b; done; on_projects && [ -z "$(claim)" ] && ok "middle/right/modified/motion/wheel on a row: nothing" || bad "modified click acted: $(claim)"
for g in '\e[<99999999999;1;1M' '\e[<a;b;cM' '\e[<0;1M' '\e[<0;0;0M' '\e[<0;99999;99999M'; do raw "$(printf "$g")"; done; on_projects && ok "malformed mouse sequences: ignored" || bad "garbage acted"
click 5 "$(row '^[> ] 2 Alpha')"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Alpha","create":false}' ] && ok "...and a plain click still works afterwards" || bad "dead after garbage"
key q
echo "== keyboard on the project step (Rex's own key encoder)"
for spec in "down down enter:Alpha" "2:Alpha" "3:Beta" "up up enter:+ new" "j j j enter:Beta" "tab tab enter:Alpha" "shift+tab shift+tab enter:+ new"; do
  keys=${spec%%:*}; want=${spec##*:}; start; for k in $keys; do key "$k"; done
  if [ "$want" = "+ new" ]; then waitfor 'New project name' && ok "keys [$keys] -> the new-project prompt" || bad "keys [$keys] -> $(scr | head -3 | tr '\n' ' ')"; typeline ""; key q; continue; fi
  waitfor 'Start an agent'; [ "$(claim)" = "{\"project\":\"$want\",\"create\":false}" ] && ok "keys [$keys] -> $want" || bad "keys [$keys] -> $(claim), wanted $want"; key q
done
start; key escape; gone 'Which project'; [ -z "$(claim)" ] && clean && ok "escape: cancel, nothing written, terminal clean" || bad "escape"
start; key t; gone 'Which project'; [ -z "$(claim)" ] && ! scr | grep -q 'would run' && clean && ok "t: terminal, nothing written" || bad "t"
start; key s; waitfor 'Start an agent'; key 3; [ "$(ran)" = "would run: X" ] && [ -z "$(claim)" ] && ok "s then 3: no claim, Codex" || bad "s 3: $(ran)"
start 'AGENT_PICKER_MOUSE=0'; [ "$(mode 1000)" != true ] && ok "AGENT_PICKER_MOUSE=0: no mouse reporting on the project step" || bad "mouse on with =0"
click 5 "$(row '^[> ] 2 Alpha')"; on_projects && [ -z "$(claim)" ] && ok "...click bytes ignored" || bad "click acted with mouse off"; key 2; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Alpha","create":false}' ] && ok "...keys work" || bad "keys mouse off"; key q
echo "== resize during the project step: layout and hit-testing follow"
size 100 30; start; size 40 30; waitfor 'Which project'; S=$(scr); max=$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<<"$S"); [ "$max" -le 40 ] && ok "100 -> 40 columns: nothing wider than the terminal ($max)" || bad "40 cols: $max"
click 5 "$(row '^[> ] 3 Beta')"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Beta","create":false}' ] && ok "click after the resize uses the new rows" || bad "click after resize: $(claim)"; key q
size 24 12; start; S=$(scr); max=$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<<"$S"); [ "$max" -le 24 ] && scr | grep -q 'Terminal' && ok "24x12: fits ($max), Terminal button visible" || bad "24x12: $max"
click 3 "$(row '^[> ] 1 Default')"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Default","create":false}' ] && ok "24x12: click on Default" || bad "24x12 click: $(claim)"; key q
reg "$(jq -nc '{default:"P01",projects:[range(1;31)|"P\(.|tostring|if length<2 then "0"+. else . end)"],assigned:{}}')"
size 60 14; start; scr | grep -q '↓' && ok "30 projects in 14 rows: scrolled window" || bad "no scroll marker"
for i in $(seq 12); do key down; done; Y=$(row '^>'); click 5 "$Y"; waitfor 'Start an agent'
[ "$(claim)" = '{"project":"P12","create":false}' ] && ok "after scrolling (12 down from blank), a click on the highlighted row = that project (P12)" || bad "scrolled click: $(claim)"; key q
reg "$REG3"
size 40 30; start; size 100 30; waitfor 'Which project'; click 60 "$(row '^[> ] 2 Alpha')"; waitfor 'Start an agent'; [ "$(claim)" = '{"project":"Alpha","create":false}' ] && ok "40 -> 100: a click at column 60 counts (rows widened)" || bad "widen click: $(claim)"; key q
size 100 30
echo "== cleanup on every way out of the project step"
for sig in TERM INT HUP; do start; pkill -"$sig" -f "^(/[^ ]*/)?bash $PK( |\$)"; sleep 0.6; clean && [ -z "$(claim)" ] && ok "SIG$sig on the project step: terminal clean, nothing written" || bad "SIG$sig dirty"; done
typeline 'echo SANE-AFTER'; waitfor 'SANE-AFTER' && ok "the shell reads and echoes normally afterwards" || bad "shell not sane"
echo; [[ $fail -eq 0 ]] && echo "all passed" || echo "$fail FAILED"; [[ $fail -eq 0 ]]
