#!/usr/bin/env bash
# agent-picker in a REAL Rex terminal (private server): click bytes through Rex's pty and emulator, keys through Rex's own key
# encoder, resize through Rex's resize, and the emulator's own `modes` for cleanup. No live Rex, no real agent (DRY).
#   tests/boxes_rex.sh REX_BINARY
set -uo pipefail
REX=${1:?usage: boxes_rex.sh REX_BINARY}; HERE=$(cd "$(dirname "$0")/.." && pwd); PK=$HERE/agent-picker; FX=$HERE/tests/fixtures
export LC_ALL=C.UTF-8
T=$(mktemp -d); chmod 700 $T
export HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg XDG_STATE_HOME=$T/st XDG_DATA_HOME=$T/data XDG_CACHE_HOME=$T/cache REX_SERVER=unix://$T/s.sock PATH="$(dirname $REX):$PATH"
unset REX_SESSION REX_BLOCK REX_CLIENT; mkdir -p $HOME $XDG_RUNTIME_DIR; chmod 700 $XDG_RUNTIME_DIR; : > $T/init.lua
$REX server run --listen $REX_SERVER --state-dir $T/state --config $T/init.lua --restore=false > $T/server.log 2>&1 & SRV=$!
trap 'kill $SRV 2>/dev/null; wait 2>/dev/null; rm -rf $T' EXIT
for i in $(seq 50); do [[ -S $T/s.sock ]] && break; sleep 0.2; done
fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail + 1)); }
rex new Test >/dev/null 2>&1
rex run -s Test --label t --focus=false -- bash --norc >/dev/null; sleep 0.8; B=$(rex block ls -s Test | awk '$4=="t"{print $2}')
NOW=$(date -d "$(jq -r .generatedAt $FX/neon-studio.json)" +%s)
size() { rex block call -b $B resize "{\"columns\":$1,\"rows\":$2}" >/dev/null; sleep 0.4; }
scr() { rex block call -b $B format '{"format":"text","area":{"from":{"tag":"active","x":0,"y":0}}}' | jq -r .content; }
mode() { rex block call -b $B modes | jq -r --argjson n "$1" '[.modes[] | select(.number == $n and ((.ansi // false) | not)) | .set][0]'; }
typeline() { rex block call -b $B input "$(jq -nc --arg t "$1" '{parts:[{text:$t},{key:"enter"}]}')" >/dev/null; }
raw() { rex block call -b $B input "$(jq -nc --arg t "$1" '{parts:[{text:$t}]}')" >/dev/null; sleep 0.25; }
key() { rex send-key -s Test -b t "$@"; sleep 0.3; }
waitfor() { local i; for i in $(seq 40); do scr | grep -qE -- "$1" && return 0; sleep 0.2; done; return 1; }
gone() { local i; for i in $(seq 25); do scr | grep -qE -- "$1" || return 0; sleep 0.2; done; return 1; }
start() { # [extra env] -> a fresh picker (DRY: it prints what it would run)
  typeline "clear; env AGENT_PICKER_URL=$FX/${FIXTURE:-neon-studio}.json AGENT_PICKER_NOW=$NOW AGENT_PICKER_DRY=1 AGENT_PICKER_CLAUDE=C AGENT_PICKER_NEON=N AGENT_PICKER_CODEX=X AGENT_PICKER_CACHE=$T/pc ${1:-} $PK ${2:-}"
  waitfor 'Start an agent'; sleep 0.3; }
# geometry from what is DRAWN (not from the script's own numbers): title row, and the columns of the box corners
geom() { S=$(scr); TY=$(grep -n -m1 -E '^ *[│┃] (▶| ) [0-9] ' <<<"$S" | cut -d: -f1); BX=(); local top l i; top=$(sed -n "$((TY - 1))p" <<<"$S"); for ((i = 0; i < ${#top}; i++)); do [[ ${top:$i:1} == [┌┏] ]] && BX+=($((i + 1))); done; }
click() { # x y [button] -> press then release, as a terminal sends them (SGR)
  raw "$(printf '\e[<%d;%d;%dM\e[<%d;%d;%dm' "${3:-0}" "$1" "$2" "${3:-0}" "$1" "$2")"; sleep 0.3; }
pick_pid() { pgrep -f "^(/[^ ]*/)?bash $PK( |\$)" | head -1; }   # the picker's own process, nothing that merely mentions its path
ran() { scr | grep -oE 'would run: [A-Z]+' | tail -1; }
alive() { scr | grep -q 'Start an agent' && ! scr | grep -q 'would run'; }
clean() { [ "$(mode 1000)" != true ] && [ "$(mode 1006)" != true ] && [ "$(mode 25)" = true ]; }

echo "== real terminal: modes while it runs, and boxes drawn"
size 100 30; start; geom
[ "$(mode 1000)" = true ] && [ "$(mode 1006)" = true ] && [ "$(mode 25)" = false ] && ok "mouse reporting (1000+1006) on, cursor hidden while the picker runs" || bad "modes while running: 1000=$(mode 1000) 1006=$(mode 1006) cursor=$(mode 25)"
[ ${#BX[@]} -eq 3 ] && ok "three boxes drawn, corners at columns ${BX[*]}" || bad "boxes: ${BX[*]:-none}"
CY=$((TY + 2)); cx() { echo $((BX[$1] + 4)); }
echo "== one click on a box starts that agent (box order is most remaining first: Neon, Claude, Codex)"
click $(cx 1) $CY; [ "$(ran)" = "would run: C" ] && ok "click on box 2 -> Claude" || bad "box 2: $(ran)"
clean && ok "after the launch: mouse reporting off, cursor back" || bad "dirty terminal after launch: 1000=$(mode 1000) 1006=$(mode 1006) cursor=$(mode 25)"
start; geom; click $(cx 2) $CY; [ "$(ran)" = "would run: X" ] && ok "click on box 3 -> Codex" || bad "box 3: $(ran)"
start; geom; click $(cx 0) $CY; [ "$(ran)" = "would run: N" ] && ok "click on box 1 -> Neon" || bad "box 1: $(ran)"
start; geom; click $((BX[0] + 2)) $((TY + 6)); [ "$(ran)" = "would run: N" ] && ok "a click low in a box (its usage lines) counts" || bad "low click: $(ran)"
start; geom; click ${BX[1]} ${TY} ; [ "$(ran)" = "would run: C" ] && ok "a click on a box's own edge column counts" || bad "edge click: $(ran)"
echo "== clicks that must NOT start anything"
start; geom; W=$((BX[1] - 1)); click $W $CY; alive && ok "click in the gap between boxes: nothing" || bad "gap click started: $(ran)"
click $(cx 1) 1; alive && ok "click above the boxes: nothing" || bad "above click started: $(ran)"
click $(cx 1) $((CY + 40)); alive && ok "click below the boxes: nothing" || bad "below click started"
for b in 1 2 16 32 64 65 4 8; do click $(cx 1) $CY $b; done; alive && ok "middle/right/ctrl/alt/motion/wheel clicks: nothing" || bad "a modified click started: $(ran)"
raw "$(printf '\e[<0;%d;%dM\e[<0;%d;%dm' $(cx 0) $CY $(cx 2) $CY)"; alive && ok "press on one box, release on another: nothing" || bad "drag started: $(ran)"
for g in '\e[<99999999999;1;1M' '\e[<a;b;cM' '\e[<0;1M' '\e[999~' '\e[<0;0;0M' '\e[<-1;-1;-1m' '\e[<0;99999;99999M'; do raw "$(printf "$g")"; done; alive && ok "malformed/hostile mouse sequences are ignored" || bad "garbage started something: $(ran)"
click $(cx 1) $CY; [ "$(ran)" = "would run: C" ] && ok "...and the picker still answers a normal click afterwards" || bad "picker dead after garbage: $(ran)"
echo "== keyboard (Rex's own key encoder)"
for spec in "right enter:C" "tab tab enter:X" "shift+tab enter:X" "down enter:C" "up enter:X" "left enter:X" "2:C" "3:X" "1:N" "enter:N" "j j enter:X" "k enter:X" "r enter:N" "r 3:X"; do
  keys=${spec%%:*}; want=${spec##*:}; start; for k in $keys; do key $k; done; [ "$(ran)" = "would run: $want" ] && ok "keys [$keys] -> $want" || bad "keys [$keys] -> $(ran), wanted $want"
done
start; key q; gone 'Start an agent' && ! scr | grep -q 'would run' && clean && ok "q: leaves, runs nothing, terminal clean" || bad "q"
start 'AGENT_PICKER_MOUSE=0'; geom; [ "$(mode 1000)" != true ] && ok "AGENT_PICKER_MOUSE=0: mouse reporting never turned on" || bad "mouse on despite =0"
click $(cx 1) $CY; alive && ok "...and click bytes that arrive anyway are ignored" || bad "click acted with mouse off"; key 2; [ "$(ran)" = "would run: C" ] && ok "...keys still work" || bad "keys with mouse off"
echo "== resize: boxes <-> list <-> single column, hit-testing follows the new geometry"
size 100 30; start; size 60 30; waitfor '^  1 Neon'; ! scr | grep -q '┌' && ok "60 columns: the list" || bad "60 cols not list"
S=$(scr); LY=$(grep -n -m1 '^  2 Claude' <<<"$S" | cut -d: -f1); click 8 $((LY + 1)); [ "$(ran)" = "would run: C" ] && ok "click on the second row of the list -> Claude" || bad "list click: $(ran)"
size 100 30; start; size 40 30; waitfor '1 Neon'; S=$(scr); max=$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<<"$S"); [ "$max" -le 40 ] && ok "40 columns: single column, nothing wider than the terminal ($max)" || bad "40 cols max $max"
LY=$(grep -n -m1 '^  3 Codex\|> 3 Codex' <<<"$S" | cut -d: -f1); click 5 $((LY + 1)); [ "$(ran)" = "would run: X" ] && ok "click in the single column -> Codex" || bad "stack click: $(ran)"
size 60 30; start; size 100 30; waitfor '┌'; geom; click $(cx 1) $CY; [ "$(ran)" = "would run: C" ] && ok "list -> boxes while running: the click uses the NEW boxes" || bad "after widen: $(ran)"
size 100 8; start; ! scr | grep -q '┌' && ok "100x8 (too short for boxes): the list" || bad "short terminal still boxes"
size 100 30
echo "== cleanup on every way out"
start; kill -TERM "$(pick_pid)" 2>/dev/null; gone 'Start an agent'; clean && ok "SIGTERM: mouse reporting off, cursor back" || bad "SIGTERM left the terminal dirty: 1000=$(mode 1000) cursor=$(mode 25)"
typeline 'echo SANE-AFTER-TERM'; waitfor 'SANE-AFTER-TERM' && ok "the shell reads and echoes normally afterwards" || bad "shell not sane"
start; kill -INT "$(pick_pid)" 2>/dev/null; gone 'Start an agent'; clean && ok "SIGINT: terminal clean" || bad "SIGINT dirty"
start; kill -HUP "$(pick_pid)" 2>/dev/null; sleep 0.5; clean && ok "SIGHUP: terminal clean" || bad "SIGHUP dirty"
start '' --then-shell >/dev/null 2>&1; geom; AGENT_PICKER_SHELL=ZSH; click $(cx 2) $CY; sleep 0.4; scr | grep -q 'would run: X' && clean && ok "--then-shell: click starts the agent, terminal clean" || bad "then-shell click"
echo; [[ $fail -eq 0 ]] && echo "all passed" || echo "$fail FAILED"; [[ $fail -eq 0 ]]
