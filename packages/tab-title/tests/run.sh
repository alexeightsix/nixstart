#!/usr/bin/env bash
# Runs tab-title against a throwaway Rex server (own socket, HOME and state): no other Rex, no real tab.
#   tests/run.sh REX_BINARY TAB_TITLE
set -uo pipefail
REX=${1:?usage: run.sh REX_BINARY TAB_TITLE}; TT=$(readlink -f "${2:?}")
T=$(mktemp -d); chmod 700 "$T"
export HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg XDG_STATE_HOME=$T/st XDG_DATA_HOME=$T/data XDG_CACHE_HOME=$T/cache
export REX_SERVER=unix://$T/s.sock PATH="$(dirname "$REX"):$PATH"
unset REX_SESSION REX_BLOCK REX_CLIENT
mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"; chmod 700 "$XDG_RUNTIME_DIR"
: > "$T/init.lua"
"$REX" server run --listen "$REX_SERVER" --state-dir "$T/state" --config "$T/init.lua" --restore=false > "$T/server.log" 2>&1 & SRV=$!
trap 'kill $SRV 2>/dev/null; wait 2>/dev/null; rm -rf "$T"' EXIT
for i in $(seq 50); do [[ -S $T/s.sock ]] && break; sleep 0.2; done
[[ -S $T/s.sock ]] || { echo "server did not start"; cat "$T/server.log"; exit 2; }

fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=$((fail + 1)); }
eq() { [[ "$2" == "$3" ]] && ok "$1" || bad "$1: got [$2] want [$3]"; }
has() { [[ "$2" == *"$3"* ]] && ok "$1" || bad "$1: got [$2] want it to contain [$3]"; }

rex new Test >/dev/null 2>&1
rex run -s Test --label agents --focus=false -- bash --norc >/dev/null; sleep 1   # a tab like the picker's
B=$(rex block ls -s Test | awk '$4=="agents"{print $1" "$2}'); BID=$(rex block ls -s Test | awk '$4=="agents"{print $2}')
FULL=$(rex block inspect -s Test "$BID" | sed -n 's/^block: //p')
WIN=$(rex block inspect -s Test "$BID" | sed -n 's/^window: //p')
OWN="Window ${WIN: -8}"
label() { rex window inspect -s Test "$WIN" | sed -n 's/^label: //p'; }
tt() { REX_BLOCK=$FULL "$TT" "$@" 2>&1; }

eq "a new tab has Rex's own name" "$(label)" "$OWN"
echo "-- in the tab itself (REX_BLOCK set by Rex)"
printf '%s' "$TT set 'first title' > $T/in-tab.out 2>&1" | rex send -s Test -b agents; rex send-key -s Test -b agents enter; sleep 3
eq "set from inside the tab renames it" "$(label)" "first title"
has "…and says so" "$(cat "$T/in-tab.out")" "set: first title"

echo "-- agent titles"
tt status | grep -q "(agent)" && ok "status says agent" || bad "status: $(tt status)"
tt set "second title" >/dev/null; eq "a newer agent title replaces the first" "$(label)" "second title"
tt set "$(printf "x%.0s" $(seq 60))" >/dev/null; l=$(label); eq "a long title is cut to 40" "${#l}" "40"
tt set "line one
line two" >/dev/null; eq "control characters become spaces" "$(label)" "line one line two"

echo "-- a title typed on the tab wins"
rex window rename -s Test "$WIN" "VS Code via Nix"
out=$(tt set "agent wants this"); has "set says kept" "$out" "kept"
eq "the typed title stays" "$(label)" "VS Code via Nix"
out=$(tt clear); has "clear says kept" "$out" "kept"; eq "…and keeps it" "$(label)" "VS Code via Nix"
tt status | grep -q "(manual)" && ok "status says manual" || bad "status: $(tt status)"
sleep 1; eq "still kept later" "$(label)" "VS Code via Nix"
rex window rename -s Test "$WIN" "line one line two"   # someone types exactly what the agent last set
out=$(tt set "after retype"); eq "the title the agent last set, typed again, is the agent's own" "$(label)" "after retype"

echo "-- handing the tab back"
rex window rename -s Test "$WIN" "typed again"
tt set "blocked" >/dev/null; eq "typed again is kept" "$(label)" "typed again"
rex window rename -s Test "$WIN" "$OWN"
tt set "agents may name it again" >/dev/null; eq "typing Rex's own name back hands the tab over" "$(label)" "agents may name it again"
tt clear >/dev/null; eq "clear gives Rex's own name back" "$(label)" "$OWN"
tt set "" >/dev/null; eq "an empty title is clear" "$(label)" "$OWN"

echo "-- never an orb's tab, never outside Rex"
rex run -s Test --label orb-fake --focus=false -- sleep 60 >/dev/null; sleep 1
OB=$(rex block ls -s Test | awk '$4=="orb-fake"{print $2}'); OFULL=$(rex block inspect -s Test "$OB" | sed -n 's/^block: //p')
OWIN=$(rex block inspect -s Test "$OB" | sed -n 's/^window: //p')
before=$(rex window inspect -s Test "$OWIN" | sed -n 's/^label: //p')
out=$(REX_BLOCK=$OFULL "$TT" set "rename the orb" 2>&1); has "an orb's tab is refused" "$out" "orbsctl set_title"
eq "…and its label is untouched" "$(rex window inspect -s Test "$OWIN" | sed -n 's/^label: //p')" "$before"
out=$(env -u REX_BLOCK "$TT" set x 2>&1); has "outside Rex it says so" "$out" "not a Rex tab"
"$TT" frobnicate >/dev/null 2>&1; eq "an unknown command exits 2" "$?" "2"

echo
[[ $fail -eq 0 ]] && { echo "all passed"; exit 0; } || { echo "$fail FAILED"; exit 1; }
