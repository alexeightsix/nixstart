#!/usr/bin/env bash
# activation.sh v4 in a sandbox: every external command is a stub that logs calls and can be made to fail; the stubs also ENFORCE privilege
# (switch programs and nix-env profile writes refuse unless called through sudo). NOTHING real is touched.
#   act_test.sh ACTIVATION_SH
set -u
AS0=$(readlink -f "$1"); fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail+1)); }
mksb() {
  SB=$(mktemp -d /tmp/actsb.XXXXXX); mkdir -p $SB/{stub,svc,proc,home/.config/rex,home/.config/systemd/user/orbs-rex.service.d,home/.cache/orbs/bin,home/.gemini,run/orbs.service.d,profiles,tx,boot/loader/entries}
  TOP=$SB/store/TOP; OLD=$SB/store/OLD; mkdir -p $TOP/bin $TOP/sw/bin $TOP/etc/tmpfiles.d $TOP/etc/systemd/user $OLD/bin $SB/store/new
  echo "orbs-candidate-binary" > $TOP/sw/bin/orbs; echo dev > $SB/dev-orbs; echo installed > $SB/old-orbs
  echo "picker v2" > $TOP/picker; echo "picker v1" > $SB/home/.cache/orbs/bin/agent-picker
  W=$SB/store/new/watch.lua; echo w > $W; STAGED=$SB/staged/watch.lua; mkdir -p $SB/staged; echo s > $STAGED
  printf 'ExecStart=/x/rex do --autostart=false %s --all\n' "$W" > $TOP/etc/systemd/user/orbs-rex.service
  { echo "L+ $SB/home/.config/rex/init.lua - - - - $SB/store/INIT"; echo "L+ $SB/home/.config/rex/agent-tab.lua - - - - $SB/store/TAB"; echo "C $SB/home/.cache/orbs/bin/agent-picker 0755 u g - $TOP/picker"; } > $TOP/etc/tmpfiles.d/00-nixos.conf
  ln -s $SB/store/OLDINIT $SB/home/.config/rex/init.lua; ln -s $SB/store/OLDTAB $SB/home/.config/rex/agent-tab.lua
  ln -s $OLD $SB/profiles/system-58-link; ln -s system-58-link $SB/profiles/system; ln -s $OLD $SB/current-system
  printf '[Service]\nExecStart=\nExecStart=%s system serve\n' $SB/dev-orbs > $SB/run/orbs.service.d/socat-lookup.conf
  printf '[Service]\nExecStart=\nExecStart=%s --all\n' $STAGED > $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf
  echo 111 > $SB/svc/orbs.pid; echo 222 > $SB/svc/user-orbs-rex.pid; echo 333 > $SB/svc/user-rex.pid; mkdir -p $SB/proc/{111,222,333}; ln -sf $SB/dev-orbs $SB/proc/111/exe
  printf '/x/rex\0do\0--autostart=false\0%s\0--all\0' $STAGED > $SB/proc/222/cmdline
  : > $SB/calls.log; echo "$SB/run/orbs.service.d/socat-lookup.conf" > $SB/svc/loaded-sys; echo "$SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf" > $SB/svc/loaded-user
  echo "default nixos-generation-58.conf" > $SB/boot/loader/loader.conf; : > $SB/boot/loader/entries/nixos-generation-58.conf
  echo '{"sessions":[{"session_id":"session:s1","label":"Orbs"}]}' > $SB/svc/rex-list; echo '{"windows":[{"window_id":"window:w1","layers":[{"blocks":[{"block_id":"block:7","label":"orb-one"},{"block_id":"block:8","label":"x"}]}]},{"window_id":"window:w2","layers":[{"blocks":[{"block_id":"block:9","label":"y"}]}]}]}' > $SB/svc/rex-view
  cat > $SB/stub/sudo <<'EOS'
#!/usr/bin/env bash
echo "sudo $*" >> $SB/calls.log; SUDO_UID=0 exec "$@"
EOS
  cat > $SB/stub/systemctl <<'EOS'
#!/usr/bin/env bash
S=$SB/svc; user=0; [ "${1:-}" = --user ] && { user=1; shift; }; echo "systemctl $([ $user = 1 ] && echo --user) $*" >> $SB/calls.log
case $1 in
  is-active) u=${@: -1}; [ -e $S/inactive-$u ] && { echo inactive; exit 3; }; echo active ;;
  daemon-reload) if [ $user = 1 ]; then [ -n "${FAIL_RELOAD_USER:-}" ] && exit 1; { ls $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf 2>/dev/null || true; } > $S/loaded-user
    else [ -n "${FAIL_RELOAD_SYS:-}" ] && exit 1; { ls $SB/run/orbs.service.d/socat-lookup.conf 2>/dev/null || true; } > $S/loaded-sys; fi; exit 0 ;;
  show) prop=$3; unit=${@: -1}
    case $prop in
      MainPID) [ $user = 1 ] && cat $S/user-$unit.pid || cat $S/$unit.pid ;;
      DropInPaths) [ -n "${FAIL_SHOW_DROPIN:-}" ] && [ -e $S/failshow ] && exit 1; [ $user = 1 ] && cat $S/loaded-user || cat $S/loaded-sys ;;
      ActiveState) [ -e $S/inactive-$unit ] && echo inactive || echo active ;;
      FragmentPath) if [ $user = 1 ]; then [ -e $SB/home/.config/systemd/user/orbs-rex.service ] && echo $SB/home/.config/systemd/user/orbs-rex.service || echo /etc/systemd/user/orbs-rex.service; else echo /etc/systemd/system/orbs.service; fi ;;
    esac; exit 0 ;;
esac
exit 0
EOS
  cat > $SB/stub/nix-env <<'EOS'
#!/usr/bin/env bash
echo "nix-env $*" >> $SB/calls.log; [ "${SUDO_UID:-}" = 0 ] || { echo "nix-env: profile write needs privilege" >&2; exit 77; }
P=$2
case $3 in
  --set) [ -n "${FAIL_PROFILE_SET:-}" ] && exit 1; g=${NEWGEN:-59}; ln -sfn $4 $SB/profiles/system-$g-link; ln -sfn system-$g-link $P ;;
  --switch-generation) [ -n "${FAIL_GEN_SELECT:-}" ] && exit 1; if [ -n "${MISSELECT:-}" ]; then ln -sfn system-59-link $P; else ln -sfn system-$4-link $P; fi ;;
esac
exit 0
EOS
  cat > $SB/stub/nix-store <<'EOS'
#!/usr/bin/env sh
if [ -n "${ONLY_TMP_ROOT:-}" ]; then echo "/tmp/x -> $4"; else echo "/home/x/.local/state/switch-roots/result-final -> $4"; fi
EOS
  cat > $SB/stub/orbs <<'EOS'
#!/usr/bin/env bash
case $1 in
  ls) [ -n "${FAIL_ORBS:-}" ] && exit 1; echo "NAME STATUS"; echo "orb-one Up"; echo "orb-two Up"; echo 'orb-x;touch${IFS}'$SB'/PWNED Up'; echo "orb-stopped Stopped"; [ -e $SB/svc/orbs-extra ] && echo "orb-extra Up"; [ -n "${FAIL_ORBS_PARTIAL:-}" ] && exit 1 ;;
  share) [ -n "${FAIL_SHARE:-}" ] && exit 1; echo "ID URL"; { [ -n "${SHARE_LINKS:-}" ] || [ -e $SB/svc/newshare ]; } && echo "l1 http://x" ;;
esac
exit 0
EOS
  cat > $SB/stub/rex <<'EOS'
#!/usr/bin/env bash
echo "rex $*" >> $SB/calls.log
[ "$1" = api ] || exit 0
if [[ "$*" == *session.list* ]]; then [ -n "${FAIL_REX_LIST:-}" ] && exit 1; cat $SB/svc/rex-list
elif [[ "$*" == *session.view* ]]; then [ -n "${FAIL_REX_VIEW:-}" ] && exit 1; cat $SB/svc/rex-view; fi
exit 0
EOS
  for s in new old; do d=$([ $s = new ] && echo $TOP || echo $OLD); cat > $d/bin/switch-to-configuration <<EOS
#!/usr/bin/env bash
echo "S2C-$s \$*" >> $SB/calls.log
[ "\${SUDO_UID:-}" = 0 ] || { echo "switch-to-configuration: needs root" >&2; exit 77; }
if [ "$s" = new ]; then [ -n "\${FAIL_S2C_NEW:-}" ] && exit 1
  [ "\$1" = switch ] && [ -z "\${BOOT_NOENTRY:-}" ] && { g=\${NEWGEN:-59}; [ -n "\${BOOT_ENTRY_PREFIX:-}" ] && g=\${g}0; : > $SB/boot/loader/entries/nixos-generation-\$g.conf; echo "default nixos-generation-\${NEWGEN:-59}.conf" > $SB/boot/loader/loader.conf; }
  [ "\$1" = test ] || [ "\$1" = switch ] && { echo 666 > $SB/svc/orbs.pid; mkdir -p $SB/proc/666 $SB/proc/777; ln -sfn $TOP/sw/bin/orbs $SB/proc/666/exe; echo 777 > $SB/svc/user-orbs-rex.pid
    case "\${STUB_WATCH_ARGV:-good}" in good) printf '/x/rex\0do\0--autostart=false\0%s\0--all\0' $W > $SB/proc/777/cmdline ;; decoy) printf '/x/rex\0do\0--autostart=false\0%s-OLD\0--decoy=%s\0--all\0' $W $W > $SB/proc/777/cmdline ;; stale) printf '/x/rex\0do\0--autostart=false\0%s\0--all\0' $STAGED > $SB/proc/777/cmdline ;; esac
    ln -sfn $SB/store/INIT $SB/home/.config/rex/init.lua; ln -sfn $SB/store/TAB $SB/home/.config/rex/agent-tab.lua; cp $TOP/picker $SB/home/.cache/orbs/bin/agent-picker; ln -sfn $TOP $SB/current-system; ln -sfn /etc/agents/server.md $SB/home/.gemini/GEMINI.md; [ "\${STUB_RETAIN_PID:-}" = 1 ] && touch $SB/svc/inactive-orbs-rex; }
else [ -n "\${FAIL_S2C_OLD:-}" ] && exit 1; [ -n "\${S2C_OLD_NOOP:-}" ] && exit 0
  echo 888 > $SB/svc/orbs.pid; mkdir -p $SB/proc/888 $SB/proc/999; if [ -s $SB/svc/loaded-sys ]; then ln -sfn $SB/dev-orbs $SB/proc/888/exe; else ln -sfn $SB/old-orbs $SB/proc/888/exe; fi
  echo 999 > $SB/svc/user-orbs-rex.pid; [ -z "\${DEAD_WATCHER:-}" ] && printf '/x/rex\0do\0--autostart=false\0%s\0--all\0' $STAGED > $SB/proc/999/cmdline || touch $SB/svc/inactive-orbs-rex
  [ -n "\${REX_PID_CHANGED:-}" ] && echo 334 > $SB/svc/user-rex.pid; ln -sfn $OLD $SB/current-system; ln -sfn $SB/store/OLDINIT $SB/home/.config/rex/init.lua
  [ "\$1" = switch ] && echo "default nixos-generation-58.conf" > $SB/boot/loader/loader.conf; fi
exit 0
EOS
    chmod +x $d/bin/switch-to-configuration; done
  chmod +x $SB/stub/*
  sed "s#/run/current-system#\${CURSYS:-/run/current-system}#g" "$AS0" > $SB/act.sh; chmod +x $SB/act.sh; AS=$SB/act.sh
}
H() { ( cd $SB; env SB=$SB PATH=$SB/stub:$PATH HOME=$SB/home TOP=$TOP OLD=$OLD PROFILE=$SB/profiles/system OLDGEN=58 BOOTDIR=$SB/boot CURSYS=$SB/current-system \
    RUN_DROP=$SB/run/orbs.service.d/socat-lookup.conf USER_DROP=$SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf REX_DIR=$SB/home/.config/rex \
    PICKER=$SB/home/.cache/orbs/bin/agent-picker GEMINI=$SB/home/.gemini/GEMINI.md TXROOT=$SB/tx PROCROOT=$SB/proc SUDO=sudo VERIFY_WAIT=${VERIFY_WAIT:-0} REXLINKS="init.lua agent-tab.lua" "$AS" "$@" ); }
begin() { out=$(APPLY=1 H begin 2>&1); TXN=$(echo "$out" | sed -n 's/^transaction: //p'); }
has_call() { grep -qE "$1" $SB/calls.log; }
good() { mksb; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; APPLY=1 H test $TXN >/dev/null 2>&1; H verify $TXN >/dev/null 2>&1; }
persisted() { good; APPLY=1 H persist $TXN >/dev/null 2>&1; H verify $TXN >/dev/null 2>&1; }
vfail() { H verify $TXN 2>&1 | grep -q "$1"; }

echo "== preflight (complete, successful, structured snapshots only)"
mksb; H preflight >/dev/null 2>&1 && ok "good sandbox passes" || { bad "good sandbox failed"; H preflight 2>&1 | grep FAIL; }
mksb; FAIL_SHARE=1 H preflight 2>&1 | grep -q "cannot list web links" && ok "failed share listing is NOT treated as empty" || bad "failed share listing passed"
mksb; SHARE_LINKS=1 H preflight 2>&1 | grep -q "live web link" && ok "a live link blocks" || bad "live link did not block"; SHARE_LINKS=1 ALLOW_LINK_LOSS=1 H preflight >/dev/null 2>&1 && ok "ALLOW_LINK_LOSS=1 accepts it" || bad "ALLOW_LINK_LOSS unused"
mksb; ONLY_TMP_ROOT=1 H preflight 2>&1 | grep -q "rooted only from /tmp" && ok "a /tmp-only root fails" || bad "tmp-only root passed"
mksb; ln -sfn $SB/store/OTHER $SB/current-system; H preflight 2>&1 | grep -q "running system is not OLD" && ok "wrong running system fails" || bad "wrong running system passed"
mksb; rm $SB/profiles/system-58-link; ln -s $TOP $SB/profiles/system-58-link; H preflight 2>&1 | grep -q "generation 58 does not resolve" && ok "generation 58 not exactly OLD fails" || bad "gen58 mismatch passed"
mksb; FAIL_ORBS=1 H preflight >/dev/null 2>&1 && bad "unknown orbs state passed" || ok "unknown orbs state fails"
mksb; FAIL_ORBS_PARTIAL=1 H preflight >/dev/null 2>&1 && bad "partial nonzero orbs output passed" || ok "orbs output with a nonzero exit is not accepted"
mksb; FAIL_REX_LIST=1 H preflight 2>&1 | grep -q "no complete Rex snapshot" && ok "a failed session.list fails (Rex snapshot is mandatory)" || bad "failed session.list passed"
mksb; FAIL_REX_VIEW=1 H preflight 2>&1 | grep -q "no complete Rex snapshot" && ok "a failed session.view fails" || bad "failed session.view passed"
mksb; echo '{"windows":[]}' > $SB/svc/rex-view; H preflight 2>&1 | grep -q "no complete Rex snapshot" && ok "a session with no windows is not a complete snapshot" || bad "empty view passed"
mksb; touch $SB/home/.config/systemd/user/orbs-rex.service; H preflight 2>&1 | grep -q "shadows orbs-rex" && ok "a user unit file shadowing the Nix unit fails" || bad "shadow passed"

echo "== begin: gating, verified backup, data not code"
mksb; out=$(H begin 2>&1); echo "$out" | grep -q "needs APPLY=1" && [ -z "$(ls $SB/tx)" ] && ok "begin without APPLY changes nothing" || bad "begin without APPLY"
mksb; begin; [ -n "$TXN" ] && ok "begin ok: $TXN" || bad "begin failed: $out"; [ "$(sed -n 's/^maxgen=//p' $SB/tx/$TXN/meta)" = 58 ] && ok "the highest generation is recorded as the NUMBER 58 (not a directory listing)" || bad "maxgen recorded as: $(sed -n 's/^maxgen=//p' $SB/tx/$TXN/meta)"; [ ! -e $SB/PWNED ] && ok "orb names with shell syntax were data; nothing executed" || bad "A NAME WAS EXECUTED"
[ "$(wc -l < $SB/tx/$TXN/orbs-up.txt)" = 3 ] && grep -qF 'orb-x;touch${IFS}' $SB/tx/$TXN/orbs-up.txt && ok "all Up names kept, one per line, verbatim" || bad "orb names mangled"
sleep 1; out2=$(APPLY=1 H begin 2>&1); T2=$(echo "$out2" | sed -n 's/^transaction: //p'); [ -n "$T2" ] && [ "$T2" != "$TXN" ] && [ -d $SB/tx/$TXN ] && ok "a second begin makes a NEW dir; the first is intact" || bad "begin collided"
mksb; printf '#!/bin/sh\nexit 1\n' > $SB/stub/cp; chmod +x $SB/stub/cp; out=$(APPLY=1 H begin 2>&1); echo "$out" | grep -q "backup of .* failed" && [ -z "$(ls $SB/tx/*/backup.ok 2>/dev/null)" ] && ok "a failed backup copy stops begin; no backup.ok" || bad "failed backup passed"
mksb; printf '#!/bin/sh\ncase "$*" in *backup.ok*) exit 1;; esac; exec %s "$@"\n' "$(command -v touch)" > $SB/stub/touch; chmod +x $SB/stub/touch; out=$(APPLY=1 H begin 2>&1); echo "$out" | grep -q "backup marker" && ! echo "$out" | grep -q "backup verified" && ok "a failed backup-marker write is NOT reported as success" || bad "marker failure reported success: $out"
mksb; echo 0 > $SB/svc/orbs.pid; out=$(APPLY=1 H begin 2>&1); echo "$out" | grep -qE "no running process|cannot establish" && ok "a service with pid 0 refuses begin" || bad "pid 0 accepted"

echo "== detach: bound to what begin recorded; preserves what it did not create"
mksb; begin; out=$(APPLY=1 H detach 2>&1); echo "$out" | grep -q "TX is required" && ok "TX is required" || bad "implicit TX"
out=$(APPLY=1 H detach $TXN 2>&1); [ ! -e $SB/run/orbs.service.d/socat-lookup.conf ] && [ ! -e $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf ] && ok "both overrides detached" || bad "detach: $out"
grep -qE "^systemctl +daemon-reload" $SB/calls.log && has_call "systemctl --user daemon-reload" && ! has_call "restart" && ok "both managers reloaded; nothing restarted" || bad "reload/restart"
APPLY=1 H detach $TXN 2>&1 | grep -q "already attempted" && ok "detach twice: refused (one-way)" || bad "detach repeated"
mksb; begin; APPLY=1 FAIL_RELOAD_SYS=1 H detach $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && [ -e $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf ] && ok "failed system reload: override restored, user override untouched" || bad "failed system reload (rc=$rc)"
mksb; begin; chmod 555 $SB/run/orbs.service.d; APPLY=1 H detach $TXN >/dev/null 2>&1; rc=$?; chmod 755 $SB/run/orbs.service.d; [ $rc != 0 ] && [ -e $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf ] && ! has_call "systemctl --user daemon-reload" && ok "failed system override removal: user detach never reached" || bad "removal failure reached user detach"
mksb; begin; APPLY=1 FAIL_RELOAD_USER=1 H detach $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && [ -e $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf ] && ok "failed user reload: BOTH overrides restored" || bad "failed user reload"
mksb; begin; echo "tampered" > $SB/run/orbs.service.d/socat-lookup.conf; APPLY=1 H detach $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && ok "a changed RUNTIME override is refused, not removed" || bad "runtime override removed (rc=$rc)"
mksb; begin; echo "# user edited it" >> $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf; APPLY=1 H detach $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && grep -q "user edited" $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && ok "a changed USER override is refused, preserved; nothing was changed" || bad "changed user override removed (rc=$rc)"
mksb; begin; touch $SB/home/.config/systemd/user/orbs-rex.service; APPLY=1 H detach $TXN 2>&1 | grep -q "shadows" && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && ok "a user unit shadow that appeared after begin refuses detach before any change" || bad "shadow ignored"
mksb; begin; touch $SB/svc/failshow; APPLY=1 FAIL_SHOW_DROPIN=1 H detach $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && ok "a FAILED effective-unit query is not read as 'no override': restored, nonzero" || bad "failed query accepted (rc=$rc)"
mksb; begin; sed -i 's/^/#/' $SB/tx/$TXN/files/1; APPLY=1 H detach $TXN 2>&1 | grep -q "backup copy" && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && ok "a corrupted backup copy refuses detach" || bad "corrupt backup accepted"
echo "== inputs recorded at begin bind every later phase"
mksb; begin; ln -sfn $SB/store/ELSE $SB/current-system; APPLY=1 H detach $TXN 2>&1 | grep -q "running system changed" && ok "moved current-system refuses" || bad "drift ignored"
mksb; begin; touch $SB/svc/newshare; APPLY=1 H detach $TXN 2>&1 | grep -q "web link was shared" && ok "a share created after begin refuses" || bad "new share ignored"
mksb; begin; touch $SB/svc/orbs-extra; APPLY=1 H detach $TXN 2>&1 | grep -q "orbs Up changed" && ok "a changed set of orbs refuses" || bad "orbs change ignored"
mksb; begin; ln -s $TOP $SB/profiles/system-60-link; APPLY=1 H detach $TXN 2>&1 | grep -q "new profile generation" && ok "a competing new generation refuses" || bad "new generation ignored"
mksb; begin; ln -sfn system-60-link $SB/profiles/system; ln -s $SB/store/ELSE $SB/profiles/system-60-link; APPLY=1 H detach $TXN 2>&1 | grep -q "profile selection changed" && ok "competing profile selection refuses" || bad "profile drift ignored"
mksb; begin; sleep 2; out=$(APPLY=1 PREFLIGHT_MAX_AGE=1 H detach $TXN 2>&1); echo "$out" | grep -q "older than" && [ -e $SB/run/orbs.service.d/socat-lookup.conf ] && ok "a stale preflight refuses, nothing removed" || bad "stale preflight accepted: $out"

echo "== test: one-way, privileged"
mksb; begin; out=$(APPLY=1 H test $TXN 2>&1); echo "$out" | grep -q "phase 'detach' has not completed" && ! has_call "S2C-new" && ok "test refuses before detach" || bad "test ran without detach"
good; has_call "^sudo .*S2C|^sudo .*switch-to-configuration" && ok "the switch program was run through sudo (the stub refuses it otherwise)" || bad "switch program not privileged"
good; APPLY=1 H test $TXN 2>&1 | grep -q "already attempted" && ok "a second test is refused (one-way)" || bad "test repeated"
mksb; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; APPLY=1 FAIL_S2C_NEW=1 H test $TXN >/dev/null 2>&1; [ ! -e $SB/tx/$TXN/phase-test.done ] && ok "a failed test does NOT mark the test phase done" || bad "failed test marked done"
APPLY=1 H persist $TXN 2>&1 | grep -q "phase 'test' has not completed" && ! has_call "nix-env" && ok "persist refuses after a failed test (profile untouched)" || bad "persist after failed test"

echo "== verify: exact facts, real argv, bounded wait"
good && ok "verify passes after a good test activation" || { bad "verify failed on a good test"; H verify $TXN 2>&1 | grep FAIL | head -4; }
good; echo 0 > $SB/svc/orbs.pid; vfail "pid is 0" && ok "PID 0 is not a changed PID" || bad "pid 0 accepted"
good; ln -sfn $SB/dev-orbs $SB/proc/666/exe; vfail "does not run the candidate's binary" && ok "wrong executable fails" || bad "wrong exe accepted"
mksb; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; APPLY=1 STUB_WATCH_ARGV=decoy H test $TXN >/dev/null 2>&1; vfail "real argv is not the candidate" && ok "a prefixed path plus a decoy argument is NOT the candidate's watcher" || bad "decoy argv accepted"
mksb; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; APPLY=1 STUB_WATCH_ARGV=stale H test $TXN >/dev/null 2>&1; vfail "real argv is not the candidate" && ok "unit text may be right but a stale running argv fails" || bad "stale argv accepted"
mksb; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; APPLY=1 STUB_RETAIN_PID=1 H test $TXN >/dev/null 2>&1; vfail "watcher unit not active" && ok "an inactive watcher with a retained PID fails" || bad "inactive watcher accepted"
good; rm $SB/home/.cache/orbs/bin/agent-picker; echo stale > $SB/home/.cache/orbs/bin/agent-picker; vfail "picker bytes differ" && ok "picker byte mismatch fails" || bad "picker mismatch accepted"
good; sed -i 's/block:7/block:70/' $SB/svc/rex-view; vfail "block:7 from before is gone" && ok "block:70 does NOT stand in for block:7 (exact IDs)" || bad "prefix ID accepted"
good; echo '{"sessions":[{"session_id":"session:s2","label":"Orbs"}]}' > $SB/svc/rex-list; vfail "session:s1 from before is gone" && ok "a changed session id with the same label fails" || bad "session id swap accepted"
good; sed -i 's/block:8/block:80/' $SB/svc/rex-view; vfail "block:8 from before is gone" && ok "a lost block fails" || bad "block loss accepted"
good; FAIL_REX_VIEW=1 H verify $TXN 2>&1 | grep -q "no complete Rex snapshot" && ok "no snapshot, no pass" || bad "verify without snapshot passed"

echo "== persist: one-way, bound to the verified state, exact generation, privileged"
good; out=$(APPLY=1 H persist $TXN 2>&1); [ -e $SB/tx/$TXN/phase-persist.done ] && has_call "^sudo nix-env.* --set" && ok "persist: profile --set THEN switch, generation $(sed -n 's/^newgen=//p' $SB/tx/$TXN/meta)" || bad "persist: $out"
H verify $TXN >/dev/null 2>&1 && ok "verify after persist passes (profile, generation, exact boot entry, fallback, default)" || { bad "verify after persist failed"; H verify $TXN 2>&1 | grep FAIL; }
APPLY=1 H persist $TXN 2>&1 | grep -q "already started" && ok "persist twice: refused" || bad "persist repeated"
good; APPLY=1 FAIL_PROFILE_SET=1 H persist $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && ! has_call "S2C-new switch" && ok "failed profile registration: switch NOT run" || bad "failed --set reached switch"
: > $SB/calls.log; APPLY=1 H rollback $TXN >/dev/null 2>&1; ! has_call "switch-generation" && ! has_call "S2C-old switch" && has_call "S2C-old test" && ok "...and rollback then undoes only the live test (no profile change, no boot switch) because the profile never moved" || bad "rollback after failed --set did too much: $(grep -E 'S2C|nix-env' $SB/calls.log | tr '\n' ';')"
good; APPLY=1 NEWGEN=61 H persist $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && ! has_call "S2C-new switch" && ok "an unexpected new generation (61, not 59): switch NOT run" || bad "unexpected generation accepted"
good; touch $SB/svc/newshare; sed -i 's/^//' /dev/null 2>/dev/null; echo 667 > $SB/svc/orbs.pid; mkdir -p $SB/proc/667; ln -s $TOP/sw/bin/orbs $SB/proc/667/exe; APPLY=1 H persist $TXN 2>&1 | grep -q "verify has not passed for the CURRENT state" && ok "state moved after verify: the verify marker is stale; persist refuses" || bad "stale verify marker accepted"
good; APPLY=1 FAIL_S2C_NEW=1 H persist $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && [ ! -e $SB/tx/$TXN/phase-persist.done ] && [ -e $SB/tx/$TXN/phase-persist-failed.done ] && ok "failed switch after --set: not persisted, failure recorded" || bad "failed switch marked persisted"
good; APPLY=1 H rollback $TXN >/dev/null 2>&1; APPLY=1 H persist $TXN 2>&1 | grep -q "persistence after a rollback" && ok "persist after rollback: refused" || bad "persist after rollback accepted"
echo "== boot facts are exact (73 is not 730)"
good; APPLY=1 BOOT_ENTRY_PREFIX=1 H persist $TXN >/dev/null 2>&1; vfail "boot entry for generation 59 NOT confirmed" && ok "nixos-generation-590.conf does not stand in for generation 59" || bad "prefix boot entry accepted"
good; APPLY=1 BOOT_NOENTRY=1 H persist $TXN >/dev/null 2>&1; vfail "NOT confirmed" && ok "no boot entry at all fails" || bad "missing boot entry accepted"
good; APPLY=1 H persist $TXN >/dev/null 2>&1; mv $SB/boot/loader/entries/nixos-generation-58.conf $SB/boot/loader/entries/nixos-generation-580.conf; vfail "fallback boot entry NOT confirmed" && ok "nixos-generation-580.conf is not the generation-58 fallback" || bad "prefix fallback accepted"
good; APPLY=1 H persist $TXN >/dev/null 2>&1; echo "default nixos-generation-58.conf" > $SB/boot/loader/loader.conf; vfail "boot default is not generation" && ok "a boot default that is not the new generation fails" || bad "wrong default accepted"
good; APPLY=1 H persist $TXN >/dev/null 2>&1; chmod 000 $SB/boot/loader/entries; vfail "boot entries could not be listed" && ok "unreadable boot entries: persistence NOT confirmed" || bad "unreadable boot accepted"; chmod 755 $SB/boot/loader/entries

echo "== rollback: actual state decides, privileged, never overwrites"
good; APPLY=1 H rollback $TXN >/dev/null 2>&1; rc=$?; [ $rc = 0 ] && has_call "^sudo .*S2C-old test|S2C-old test" && ! has_call "switch-generation" && ok "after test only: overrides first, then OLD test (no profile change)" || bad "rollback-after-test (rc=$rc)"
VERIFY_WAIT=0 H verify-rollback $TXN >/dev/null 2>&1 && ok "verify-rollback passes: overrides byte-identical and effective, watcher running staged argv, Rex pid same" || { bad "verify-rollback failed on a good rollback"; H verify-rollback $TXN 2>&1 | grep FAIL | head -4; }
APPLY=1 H rollback $TXN 2>&1 | grep -q "already done" && ok "rollback twice: refused" || bad "rollback repeated"
good; APPLY=1 S2C_OLD_NOOP=1 H rollback $TXN >/dev/null 2>&1; H verify-rollback $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && ok "the old system never came back: verify-rollback FAILS (no false success)" || bad "candidate still running but rollback verified"
good; APPLY=1 DEAD_WATCHER=1 H rollback $TXN >/dev/null 2>&1; H verify-rollback $TXN 2>&1 | grep -q "restored watcher is not running" && ok "a dead restored watcher fails verify-rollback" || bad "dead watcher passed"
good; APPLY=1 REX_PID_CHANGED=1 H rollback $TXN >/dev/null 2>&1; H verify-rollback $TXN 2>&1 | grep -q "Rex server pid changed" && ok "a changed Rex server pid fails verify-rollback" || bad "rex pid change passed"
persisted; : > $SB/calls.log; APPLY=1 FAIL_GEN_SELECT=1 H rollback $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && ! has_call "S2C-" && ok "failed generation select: NO switch program ran" || bad "gen select failure still ran a switch (rc=$rc)"
persisted; : > $SB/calls.log; APPLY=1 MISSELECT=1 H rollback $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && ! has_call "S2C-" && ok "profile did not select OLD: no switch program" || bad "misselected profile ran a switch"
persisted; : > $SB/calls.log; APPLY=1 H rollback $TXN >/dev/null 2>&1; rc=$?; [ $rc = 0 ] && has_call "S2C-old switch" && ! has_call "S2C-new" && ok "persisted rollback: generation first, then OLD's OWN switch program" || bad "persisted rollback (rc=$rc)"
VERIFY_WAIT=0 H verify-rollback $TXN >/dev/null 2>&1 && ok "persisted rollback verifies, including the boot default" || { bad "persisted rollback does not verify"; H verify-rollback $TXN 2>&1 | grep FAIL | head -3; }
good; APPLY=1 FAIL_S2C_OLD=1 H rollback $TXN >/dev/null 2>&1; rc=$?; [ $rc != 0 ] && ok "failed OLD switch: rollback exits nonzero" || bad "failed OLD switch reported success"
mksb; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; chmod 555 $SB/run; : > $SB/calls.log; APPLY=1 H rollback $TXN >/dev/null 2>&1; rc=$?; chmod 755 $SB/run; [ $rc != 0 ] && ! has_call "S2C-" && ok "overrides could not be restored: the generation is NOT touched" || bad "rollback went on without the overrides (rc=$rc)"
mksb; begin; sed -i 's/^/#/' $SB/tx/$TXN/files/1; APPLY=1 H detach $TXN >/dev/null 2>&1; : > $SB/calls.log; APPLY=1 H rollback $TXN 2>&1 | grep -q "corrupted" && ! has_call "S2C-" && ok "a corrupted runtime backup is NOT copied back (and nothing else is touched)" || bad "corrupt backup copied"
good; mkdir -p $SB/home/.config/systemd/user/orbs-rex.service.d; echo "[Service]" > $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf; echo "# someone else's new override" >> $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf; : > $SB/calls.log; APPLY=1 H rollback $TXN 2>&1 | grep -q "preserved" && grep -q "someone else" $SB/home/.config/systemd/user/orbs-rex.service.d/titles-fix.conf && ! has_call "S2C-" && ok "a different override that appeared meanwhile is preserved, rollback stops before any generation change" || bad "new user override overwritten"
echo "== home state: restore only what the transaction changed"
good; APPLY=1 H rollback $TXN >/dev/null 2>&1; [ "$(readlink $SB/home/.config/rex/init.lua)" = "$SB/store/OLDINIT" ] && [ ! -e $SB/home/.gemini/GEMINI.md ] && [ "$(cat $SB/home/.cache/orbs/bin/agent-picker)" = "picker v1" ] && ok "links and picker restored; the Gemini link the transaction created is removed" || bad "home state not restored"
good; echo "someone edited the picker after the test" > $SB/home/.cache/orbs/bin/agent-picker; APPLY=1 H rollback $TXN 2>&1 | grep -q "left .*agent-picker" ; [ "$(cat $SB/home/.cache/orbs/bin/agent-picker)" = "someone edited the picker after the test" ] && ok "a picker edit made after the test is PRESERVED (and reported), not overwritten" || bad "concurrent picker edit overwritten"
mksb; ln -s /etc/agents/server.md $SB/home/.gemini/GEMINI.md; begin; APPLY=1 H detach $TXN >/dev/null 2>&1; APPLY=1 H test $TXN >/dev/null 2>&1; APPLY=1 H rollback $TXN >/dev/null 2>&1; [ "$(readlink $SB/home/.gemini/GEMINI.md)" = /etc/agents/server.md ] && ok "a PRE-EXISTING matching Gemini link is kept" || bad "pre-existing Gemini link removed"
good; rm $SB/home/.gemini/GEMINI.md; echo "my own gemini rules" > $SB/home/.gemini/GEMINI.md; APPLY=1 H rollback $TXN >/dev/null 2>&1; [ "$(cat $SB/home/.gemini/GEMINI.md)" = "my own gemini rules" ] && ok "a file the user made meanwhile is left alone" || bad "user's Gemini file removed"
echo "== separate authorisation"
mksb; n0=$(grep -c '^rex ' $SB/calls.log); out=$(H rex-reload 2>&1); n1=$(grep -c '^rex ' $SB/calls.log); echo "$out" | grep -q "separate" && [ "$n0" = "$n1" ] && ok "rex-reload is refused and made no Rex call" || bad "rex-reload"
mksb; out=$(H rollback x 2>&1); echo "$out" | grep -q "needs APPLY=1" && ok "rollback without APPLY refuses" || bad "rollback without APPLY"
rm -rf /tmp/actsb.*
echo; [ $fail = 0 ] && echo "all passed" || echo "$fail FAILED"; [ $fail = 0 ]
