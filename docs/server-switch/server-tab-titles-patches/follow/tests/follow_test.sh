#!/usr/bin/env bash
# tab-follow against a throwaway Rex server (own socket, HOME, state). Fake "agents" are tabs that keep printing a
# terminal title read from a file; which tab runs which agent is stubbed (TAB_FOLLOW_AGENT_CMD).
#   tests/follow_test.sh REX_BINARY TAB_TITLE TAB_FOLLOW
set -uo pipefail
REX=${1:?}; TT=$(readlink -f "${2:?}"); TF=$(readlink -f "${3:?}")
T=$(mktemp -d); chmod 700 $T
export HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg XDG_STATE_HOME=$T/st XDG_DATA_HOME=$T/data XDG_CACHE_HOME=$T/cache
export REX_SERVER=unix://$T/s.sock PATH="$(dirname $REX):$PATH"; unset REX_SESSION REX_BLOCK REX_CLIENT
mkdir -p $HOME $XDG_RUNTIME_DIR $XDG_CONFIG_HOME $XDG_STATE_HOME $T/titles; chmod 700 $XDG_RUNTIME_DIR; : > $T/init.lua
$REX server run --listen $REX_SERVER --state-dir $T/state --config $T/init.lua --restore=false > $T/server.log 2>&1 & SRV=$!
trap 'kill $SRV 2>/dev/null; wait 2>/dev/null; rm -rf $T' EXIT
for i in $(seq 50); do [[ -S $T/s.sock ]] && break; sleep 0.2; done
fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail+1)); }
eq() { [[ "$2" == "$3" ]] && ok "$1" || bad "$1: got [$2] want [$3]"; }
rex new Test >/dev/null 2>&1
HOST=$(hostname -s 2>/dev/null || hostname)
mk() { # name label  -> block id; the tab prints the title in titles/NAME every 0.4 s
  : > $T/titles/$1
  rex run -s Test --label "$2" --focus=false -- bash -c "while :; do printf '\\033]0;%s\\007' \"\$(cat $T/titles/$1)\"; sleep 0.4; done" >/dev/null; sleep 0.8
  rex block ls -s Test | awk -v l="$2" '$4==l{print $2}' | tail -1
}
setT() { printf '%s' "$2" > $T/titles/$1; sleep 1.2; }
win() { rex block inspect -s Test "$1" | sed -n 's/^window: //p'; }
lab() { rex window inspect -s Test "$(win $1)" | sed -n 's/^label: //p'; }
CODEX=$(mk codex agents); CLAUDE=$(mk claude agents); ORB=$(mk orbx orb-fake); SHELLT=$(mk sh shell); NOAG=$(mk none agents)
cat > $T/agent <<'EOS'
#!/bin/sh
case "$1" in *CODEX*) echo codex;; *CLAUDE*) echo claude-code;; *ORB*) echo codex;; *SH*) echo codex;; *) echo ;; esac
EOS
sed -i "s/CODEX/$CODEX/; s/CLAUDE/$CLAUDE/; s/ORB/$ORB/; s/SH\*/$SHELLT/" $T/agent; chmod +x $T/agent
export TAB_FOLLOW_SESSION=Test TAB_FOLLOW_AGENT_CMD=$T/agent TAB_FOLLOW_TAB_TITLE=$TT
pass() { "$TF" --once 2>>$T/follow.log; }
snap() { rex capture -s Test -b "$1" --trim | md5sum | cut -c1-8; }
own=$(lab $CODEX); before_cap=$(snap $CODEX)

echo "-- following a Codex tab"
setT codex "⠙ Build rink replay | $HOST"; pass; eq "Codex's own title becomes the tab name (spinner and host removed)" "$(lab $CODEX)" "Build rink replay"
setT codex "⠹ Build rink replay | $HOST"; pass; eq "only the spinner changed: same name" "$(lab $CODEX)" "Build rink replay"
setT codex "● Review replay validation | $HOST"; pass; eq "a new task follows" "$(lab $CODEX)" "Review replay validation"
setT codex "Codex"; pass; eq "the agent's bare name is not a title" "$(lab $CODEX)" "Review replay validation"
setT codex ""; pass; eq "an empty title changes nothing" "$(lab $CODEX)" "Review replay validation"

echo "-- manual override"
rex window rename -s Test "$(win $CODEX)" "VS Code via Nix"
setT codex "⠦ Fix the goalie model | $HOST"; pass; pass; eq "a name typed on the tab wins over a changed agent title" "$(lab $CODEX)" "VS Code via Nix"
rex window rename -s Test "$(win $CODEX)" "$own"; pass; eq "typing the tab's own name back hands it to the follower" "$(lab $CODEX)" "Fix the goalie model"

echo "-- what it must not touch"
setT claude "Claude thing | $HOST"; setT orbx "orb work | $HOST"; setT sh "shell work | $HOST"; setT none "mystery | $HOST"
oo=$(lab $ORB); os=$(lab $SHELLT); on=$(lab $NOAG); oc=$(lab $CLAUDE); pass
eq "another agent's tab (not in TAB_FOLLOW_APPS) untouched" "$(lab $CLAUDE)" "$oc"
eq "an orb tab untouched even if it looked like Codex" "$(lab $ORB)" "$oo"
eq "a tab that is not a picker tab untouched" "$(lab $SHELLT)" "$os"
eq "a tab with no agent status untouched" "$(lab $NOAG)" "$on"
grep -q "tab-follow:" $T/follow.log && ok "it logs only what it set" || bad "no log"
eq "nothing was typed into the Codex tab (screen unchanged)" "$(snap $CODEX)" "$before_cap"
echo; [[ $fail -eq 0 ]] && { echo "all passed"; exit 0; } || { echo "$fail FAILED"; exit 1; }
