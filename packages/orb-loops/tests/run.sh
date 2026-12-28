#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")/.." && pwd); L=$here/orb-loops
export ORB_LOOPS_DIR=$(mktemp -d) ORBS_BIN=$here/tests/fake-orbs FAKE_LOG=$(mktemp) ORB_LOOPS_NOW=1798700000
pass=0 fail=0
ok() { if [ "$2" = 1 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1"; fi; }
t() { local n=$1; shift; if "$@" >/dev/null 2>&1; then ok "$n" 1; else ok "$n" 0; fi; }
f() { local n=$1; shift; if "$@" >/dev/null 2>&1; then ok "$n" 0; else ok "$n" 1; fi; }
waitrun() { sleep 0.4; for _ in $(seq 150); do pgrep -f "orb-loops _run $1" >/dev/null || return 0; sleep 0.1; done; return 1; }
tick() { ORB_LOOPS_NOW=$1 $L tick >/dev/null; }

f "no args to add" $L add
f "bad schedule" $L add --name a --prompt p --schedule "whenever"
f "bad agent" $L add --name a --prompt p --schedule "every 1h" --agent gpt
f "bad stop" $L add --name a --prompt p --schedule "every 1h" --stop-on maybe
f "every under a minute" $L add --name a --prompt p --schedule "every 10s"
f "bad weekly day" $L add --name a --prompt p --schedule "weekly funday 03:00"
f "bad time" $L add --name a --prompt p --schedule "daily 25:00"
id=$($L add --name "Nightly tests" --prompt "run tests" --schedule "every 1h" --lifetime 2h --fail-lifetime 3d --stop-on code:7 --max-runs 5)
t "id made" test -f "$ORB_LOOPS_DIR/$id.json"
[ "$(jq -r .next $ORB_LOOPS_DIR/$id.json)" = 1798703600 ] ; ok "first run an hour out" $(( $? == 0 ))
tick 1798700100; [ ! -s $FAKE_LOG ]; ok "not due: nothing runs" $(( $? == 0 ))
tick 1798703600; waitrun $id; ok "run finished" $(( $? == 0 ))
grep -q '^create' $FAKE_LOG; ok "orb created" $(( $? == 0 ))
grep -q "^exec orb-fake-[0-9]* claude -p run tests" $FAKE_LOG; ok "agent run with the prompt" $(( $? == 0 ))
grep -q "^gc orb-fake-[0-9]* --in 2h" $FAKE_LOG; ok "success: gc in lifetime" $(( $? == 0 ))
[ "$(jq -r .runs $ORB_LOOPS_DIR/$id.json)" = 1 ] && [ "$(jq -r .last_exit $ORB_LOOPS_DIR/$id.json)" = 0 ]; ok "state: 1 run exit 0" $(( $? == 0 ))
[ "$(jq -r .next $ORB_LOOPS_DIR/$id.json)" -gt 1798703600 ]; ok "next moved on" $(( $? == 0 ))
: >$FAKE_LOG; export FAKE_EXIT=3
tick 1798800000; waitrun $id
grep -q "^gc orb-fake-[0-9]* --in 3d" $FAKE_LOG; ok "failure: gc in fail-lifetime" $(( $? == 0 ))
[ "$(jq -r .failures $ORB_LOOPS_DIR/$id.json)" = 1 ] && [ "$(jq -r .state $ORB_LOOPS_DIR/$id.json)" = active ]; ok "failure counted, still active" $(( $? == 0 ))
export FAKE_EXIT=7; tick 1798900000; waitrun $id
[ "$(jq -r .state $ORB_LOOPS_DIR/$id.json)" = ended ] && jq -r .end_reason $ORB_LOOPS_DIR/$id.json | grep -q "exited with 7"; ok "stop-on code:7 ends it" $(( $? == 0 ))
: >$FAKE_LOG; tick 1799900000; [ ! -s $FAKE_LOG ]; ok "ended loop never runs" $(( $? == 0 ))
[ "$($L runs $id | wc -l)" = 3 ]; ok "3 runs logged" $(( $? == 0 ))
# max-runs
export FAKE_EXIT=0
m=$($L add --name m --prompt p --schedule "after 1m" --max-runs 2)
tick 1798700000; waitrun $m; tick 1798700100; waitrun $m
[ "$(jq -r .state $ORB_LOOPS_DIR/$m.json)" = ended ] && [ "$(jq -r .runs $ORB_LOOPS_DIR/$m.json)" = 2 ]; ok "max-runs 2 ends after 2" $(( $? == 0 ))
# max-failures + keep
export FAKE_EXIT=1; : >$FAKE_LOG
k=$($L add --name k --prompt p --schedule "after 1m" --max-failures 2 --fail-lifetime keep)
tick 1798700000; waitrun $k; tick 1798700100; waitrun $k
[ "$(jq -r .state $ORB_LOOPS_DIR/$k.json)" = ended ]; ok "2 failures in a row end it" $(( $? == 0 ))
! grep -q '^gc' $FAKE_LOG; ok "fail-lifetime keep: no gc" $(( $? == 0 ))
# never rm / destroy an orb
! grep -qE '^(rm|destroy|stop)' $FAKE_LOG; ok "never removes an orb itself" $(( $? == 0 ))
# pause / resume / run
export FAKE_EXIT=0; : >$FAKE_LOG
p=$($L add --name p --prompt p --schedule "every 1h")
$L pause $p >/dev/null; tick 1799999999; [ ! -s $FAKE_LOG ]; ok "paused does not run" $(( $? == 0 ))
$L resume $p >/dev/null; [ "$(jq -r .state $ORB_LOOPS_DIR/$p.json)" = active ]; ok "resume activates" $(( $? == 0 ))
$L run $p >/dev/null; waitrun $p; [ "$(jq -r .runs $ORB_LOOPS_DIR/$p.json)" = 1 ]; ok "run now" $(( $? == 0 ))
# overlap skip: a live pid blocks
jq '.running={pid:'$$',since:1,orb:null}|.next=1' $ORB_LOOPS_DIR/$p.json >$ORB_LOOPS_DIR/x && mv $ORB_LOOPS_DIR/x $ORB_LOOPS_DIR/$p.json
: >$FAKE_LOG; tick 1799999999; [ ! -s $FAKE_LOG ]; ok "overlap skip: nothing started" $(( $? == 0 ))
f "rm refused while running" $L rm $p
jq '.running={pid:999999,since:1,orb:null}' $ORB_LOOPS_DIR/$p.json >$ORB_LOOPS_DIR/x && mv $ORB_LOOPS_DIR/x $ORB_LOOPS_DIR/$p.json
tick 1799999999; waitrun $p; ok "dead pid cleared" $(( $? == 0 ))
t "rm" $L rm $p
# preview
[ "$($L preview 'daily 03:00' 3 | wc -l)" = 3 ]; ok "preview daily" $(( $? == 0 ))
[ "$($L preview 'weekly mon,thu 03:00' 4 | wc -l)" = 4 ]; ok "preview weekly" $(( $? == 0 ))
[ "$($L preview 'every 6h' 2 | wc -l)" = 2 ]; ok "preview every" $(( $? == 0 ))
f "id traversal refused" $L show ../x
# tags, log, stats
tg=$($L add --name tagged --prompt p --schedule "after 1m" --tag perf,nightly --tag perf --max-runs 3)
[ "$(jq -c .tags $ORB_LOOPS_DIR/$tg.json)" = '["nightly","perf"]' ]; ok "tags unique and sorted" $(( $? == 0 ))
f "bad tag refused" $L add --name x --prompt p --schedule "every 1h" --tag "bad tag!"
[ "$($L tag $tg +extra -perf)" = '["extra","nightly"]' ]; ok "tag add/remove" $(( $? == 0 ))
$L tag $tg +perf >/dev/null
export FAKE_EXIT=0; : >$FAKE_LOG
tick 1798800000; waitrun $tg; export FAKE_EXIT=5; tick 1798800100; waitrun $tg
[ "$($L log --tag perf --json | wc -l)" = 2 ]; ok "log by tag: 2 runs" $(( $? == 0 ))
[ "$($L log --tag perf --failed --json | wc -l)" = 1 ]; ok "log --failed" $(( $? == 0 ))
$L log --tag perf --json | jq -e 'select(.run==1)|.trigger=="schedule" and .orb_up_s==3600 and (.total_s|type=="number") and (.agent_s|type=="number") and (.create_s|type=="number") and .lifetime=="1h"' >/dev/null; ok "run record has trigger, timings, orb uptime" $(( $? == 0 ))
$L log --tag perf --json | jq -e 'select(.run==2)|.orb_up_s==86400 and .ok==false' >/dev/null; ok "failed run: orb up for the fail lifetime" $(( $? == 0 ))
[ "$($L stats --by tag --json | jq -r '.[]|select(.group=="perf")|.runs')" = 2 ] && [ "$($L stats --by tag --json | jq -r '.[]|select(.group=="perf")|.ok_pct')" = 50 ]; ok "stats by tag: 2 runs, 50% ok" $(( $? == 0 ))
$L stats --by loop >/dev/null && $L log >/dev/null; ok "tables print" $(( $? == 0 ))
f "stats bad --by" $L stats --by nope
[ "$($L ls --tag perf --json | jq length)" = 1 ]; ok "ls --tag" $(( $? == 0 ))
$L run $tg >/dev/null 2>&1; waitrun $tg; $L log --loop $tg --json | tail -1 | jq -e '.trigger=="manual"' >/dev/null; ok "manual trigger recorded" $(( $? == 0 ))
# ingest from an orb's claim
C=$(mktemp -d); export ORB_LOOPS_CLAIMS=$C
echo '{"name":"from orb","agent":"codex","prompt":"hi","schedule":"daily 03:00","folder":"/etc","notify":true}' >$C/a.json
echo '{"name":"bad","prompt":"x","schedule":"never"}' >$C/b.json
ln -s /etc/passwd $C/c.json
before=$(ls $ORB_LOOPS_DIR/*.json | wc -l); $L ingest >/dev/null
[ "$(ls $ORB_LOOPS_DIR/*.json | wc -l)" = $((before+1)) ]; ok "claim ingested" $(( $? == 0 ))
[ -f $C/b.rejected ] && [ ! -f $C/a.json ]; ok "bad claim rejected, good one removed" $(( $? == 0 ))
[ -L $C/c.json ]; ok "symlink claim untouched" $(( $? == 0 ))
jq -e 'select(.name=="from orb")|.folder==""' $ORB_LOOPS_DIR/*.json >/dev/null; ok "an orb cannot set the folder" $(( $? == 0 ))
echo "$pass passed, $fail failed"; [ $fail = 0 ]
