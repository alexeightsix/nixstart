#!/usr/bin/env bash
# follower.sh undo: scope and ownership, on a throwaway Rex server and private state. Never touches a live Rex.
#   tests/undo_test.sh REX TAB_TITLE TAB_FOLLOW FOLLOWER_SH
set -uo pipefail
REX=${1:?}; TT=$(readlink -f "$2"); TF=$(readlink -f "$3"); FS=$(readlink -f "$4")
T=$(mktemp -d); chmod 700 $T
export HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg XDG_STATE_HOME=$T/st XDG_DATA_HOME=$T/data XDG_CACHE_HOME=$T/cache
export REX_SERVER=unix://$T/s.sock PATH="$(dirname $REX):$PATH"; unset REX_SESSION REX_BLOCK REX_CLIENT
mkdir -p $HOME $XDG_RUNTIME_DIR $XDG_CONFIG_HOME $XDG_STATE_HOME $T/titles; chmod 700 $XDG_RUNTIME_DIR; : > $T/init.lua
$REX server run --listen $REX_SERVER --state-dir $T/state --config $T/init.lua --restore=false > $T/server.log 2>&1 & SRV=$!
trap 'kill $SRV 2>/dev/null; wait 2>/dev/null; rm -rf $T' EXIT
for i in $(seq 50); do [[ -S $T/s.sock ]] && break; sleep 0.2; done
fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail+1)); }; eq() { [[ "$2" == "$3" ]] && ok "$1" || bad "$1: got [$2] want [$3]"; }
rex new Test >/dev/null 2>&1; HOST=$(hostname -s 2>/dev/null || hostname)
mk() { : > $T/titles/$1; rex run -s Test --label "$2" --focus=false -- bash -c "while :; do printf '\\033]0;%s\\007' \"\$(cat $T/titles/$1)\"; sleep 0.4; done" >/dev/null; sleep 0.8; rex block ls -s Test | awk -v l="$2" '$4==l{print $2}' | tail -1; }
win() { rex block inspect -s Test "$1" | sed -n 's/^window: //p'; }; lab() { rex window inspect -s Test "$(win $1)" | sed -n 's/^label: //p'; }
A=$(mk a agents); B=$(mk b agents); C=$(mk c agents); D=$(mk d agents); E=$(mk e agents); ownA=$(lab $A)
cat > $T/agent <<EOS
#!/bin/sh
case "\$1" in *${A: -6}*|*${C: -6}*|*${E: -6}*) echo codex;; *) echo ;; esac
EOS
chmod +x $T/agent
printf '%s' "⠙ Followed codex work | $HOST" > $T/titles/a; printf '%s' "⠙ Codex work to be typed over | $HOST" > $T/titles/c; printf '%s' "⠙ Codex work the agent renames | $HOST" > $T/titles/e; sleep 1.2
export TAB_FOLLOW_SESSION=Test TAB_FOLLOW_AGENT_CMD=$T/agent TAB_FOLLOW_TAB_TITLE=$TT
"$TF" --once 2>/dev/null
# B: another agent used tab-title itself (shared state, not the follower's)
REX_BLOCK=$B "$TT" set "Claude's own title" >/dev/null
ownD=$(lab $D); ownB=$(lab $B)
eq "follower named the Codex tabs" "$(lab $A)|$(lab $C)|$(lab $E)" "Followed codex work|Codex work to be typed over|Codex work the agent renames"
rex window rename -s Test "$(win $C)" "typed by hand"                       # C: someone typed a name afterwards
REX_BLOCK=$E "$TT" set "agent set this itself" >/dev/null                    # E: the agent itself renamed it later through tab-title
ls $XDG_STATE_HOME/tab-follow | wc -l | tr -d ' ' | { read n; eq "ledger has exactly the three tabs the follower named" "$n" "3"; }
before_shared=$(ls $XDG_STATE_HOME/tab-title | sort | tr '\n' ' ')
export SCTL="echo systemctl" STAGE=$T/stage; mkdir -p $STAGE; touch $STAGE/tab-follow; export TT
APPLY=1 "$FS" undo > $T/undo.out 2>&1
eq "A (followed, unchanged): given back its own name" "$(lab $A)" "$ownA"
eq "B (named by another agent via tab-title): untouched" "$(lab $B)" "Claude's own title"
eq "C (typed by hand after the follower): untouched" "$(lab $C)" "typed by hand"
eq "E (the agent renamed it itself later): untouched" "$(lab $E)" "agent set this itself"
eq "D (never named): untouched" "$(lab $D)" "$ownD"
[[ -d $XDG_STATE_HOME/tab-title ]] && ok "the shared tab-title state directory still exists" || bad "shared state directory was removed"
after_shared=$(ls $XDG_STATE_HOME/tab-title | sort | tr '\n' ' ')
for w in $(win $B) $(win $E); do [[ -e $XDG_STATE_HOME/tab-title/${w#window:} ]] || bad "another agent's state entry for $w was removed"; done; ok "other agents' state entries (B, E) are still there"
[[ $(echo $after_shared | wc -w) -eq $(( $(echo $before_shared | wc -w) - 1 )) ]] && ok "only the one entry for A was cleared (shared state $before_shared-> $after_shared)" || bad "shared state changed: [$before_shared] -> [$after_shared]"
[[ ! -d $XDG_STATE_HOME/tab-follow ]] && ok "the follower's own ledger is gone" || bad "ledger left: $(ls $XDG_STATE_HOME/tab-follow)"
grep -c "leave window" $T/undo.out | sed 's/^/  (told it left: /;s/$/ tabs)/'
echo; [[ $fail -eq 0 ]] && { echo "all passed"; exit 0; } || { echo "$fail FAILED"; exit 1; }
