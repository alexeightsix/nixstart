#!/usr/bin/env bash
# Activation helper for the combined Server candidate (picker links + tab titles + Resources + socat).
# NOTHING changes unless APPLY=1; without it every changing step is only printed ("+ ...").
#   activation.sh preflight   read-only checks (safe any time)
#   activation.sh backup      copy both drop-ins, link targets, picker copy, state snapshot
#   activation.sh detach      remove BOTH drop-ins and daemon-reload (no restart of anything)
#   activation.sh test        switch-to-configuration test   (restarts orbs, then orbs-rex)
#   activation.sh verify      after test/switch
#   activation.sh switch      nix-env --set (system profile, a new generation) THEN switch-to-configuration switch
#   activation.sh rollback    drop-ins back first (no restart), then the old system, then links
# Not used on purpose: velvet's rollback.sh (it restarts orbs at once).
set -u
TOP=${TOP:-/nix/store/ml2xxr4zb0pycrxhwxkzrg04db4fni7l-nixos-system-server-26.11.20261223.a70507a}
OLD=${OLD:-/nix/store/f4fxj0k8q0mssi3kggw99mskbi1dz7hn-nixos-system-server-26.11.20261223.a70507a}
SUDO=${SUDO-sudo}; SYSTEMCTL=${SYSTEMCTL:-systemctl}
RUN_DROP=${RUN_DROP:-/run/systemd/system/orbs.service.d/socat-lookup.conf}
USER_DROP=${USER_DROP:-$HOME/.config/systemd/user/orbs-rex.service.d/titles-fix.conf}
REX_DIR=${REX_DIR:-$HOME/.config/rex}; PICKER=${PICKER:-$HOME/.cache/orbs/bin/agent-picker}; GEMINI=${GEMINI:-$HOME/.gemini/GEMINI.md}
BK_ROOT=${BK_ROOT:-$HOME/.local/state}; WANT_INIT=${WANT_INIT:-/nix/store/kba52pjril8hj6qlz5h8g5nmna3wf2pq-rex-init.lua}
BK=${BK:-$(ls -d "$BK_ROOT"/switch-backup-* 2>/dev/null | tail -1)}
run() { if [ "${APPLY:-}" = 1 ]; then "$@"; else echo "+ $*"; fi; }
ok() { echo "  ok   $*"; }; bad() { echo "  FAIL $*"; FAILS=$((FAILS+1)); }; FAILS=0
cmd=${1:-}
case $cmd in
preflight)
  echo "preflight (read-only)"
  [ -d "$TOP" ] && ok "candidate exists: ${TOP##*/}" || bad "candidate missing"
  [ -d "$OLD" ] && ok "previous system exists" || bad "previous system missing"
  [ "$(readlink -f /run/current-system 2>/dev/null)" = "$OLD" ] && ok "running system is the previous one" || bad "running system is not $OLD (a new generation was switched meanwhile: rebuild!)"
  nix-store -q --roots "$TOP" 2>/dev/null | grep -v '^{' | grep -vq '^/tmp/' && ok "candidate has a root outside /tmp" || bad "candidate is rooted only from /tmp (register ~/.local/state/switch-roots/result-final)"
  [ "${SKIP_SUDO:-}" = 1 ] || { $SUDO -n true 2>/dev/null && ok "passwordless sudo" || bad "no passwordless sudo"; }
  [ -e "$RUN_DROP" ] && ok "runtime socat drop-in present (will be detached first)" || echo "  note: no runtime drop-in present"
  [ -e "$USER_DROP" ] && ok "user titles drop-in present (will be detached first)" || echo "  note: no user drop-in present"
  LINKS=$(orbs share --list 2>/dev/null | tail -n +2 | grep -c .); [ "$LINKS" = 0 ] && ok "no live web link" || bad "$LINKS live web link(s): the orbs restart ends them (set ALLOW_LINK_LOSS=1 to accept)"
  echo "  orbs up: $(orbs ls 2>/dev/null | tail -n +2 | awk '$2=="Up"{print $1}' | sort | tr '\n' ' ')"
  for u in orbs; do [ "$(systemctl is-active $u)" = active ] && ok "$u active" || bad "$u not active"; done
  for u in rex orbs-rex; do [ "$(systemctl --user is-active $u)" = active ] && ok "user $u active" || bad "user $u not active"; done
  [ "$(readlink "$REX_DIR/init.lua")" = "$WANT_INIT" ] && ok "init.lua -> the rooted store file the candidate also links" || bad "init.lua is $(readlink "$REX_DIR/init.lua")"
  [ -f "$TOP/etc/tmpfiles.d/00-nixos.conf" ] && grep -q "L+ $REX_DIR/init.lua - - - - $WANT_INIT" "$TOP/etc/tmpfiles.d/00-nixos.conf" && ok "candidate keeps that init.lua" || bad "candidate would re-point init.lua"
  [ -e "$TOP/etc/systemd/user/rex.service" ] && cmp -s /etc/systemd/user/rex.service "$TOP/etc/systemd/user/rex.service" && ok "rex.service identical (not restarted)" || bad "rex.service differs"
  echo "  user timing: orbs restarts first (system units), orbs-rex a few seconds later (user units)"
  [ $FAILS = 0 ] && echo "preflight passed" || { echo "preflight: $FAILS problem(s)"; exit 1; } ;;
backup)
  BK=$BK_ROOT/switch-backup-$(date +%Y%m%d-%H%M%S); run mkdir -p -m 700 "$BK"
  [ -e "$RUN_DROP" ] && run cp -p "$RUN_DROP" "$BK/socat-lookup.conf"
  [ -e "$USER_DROP" ] && run cp -p "$USER_DROP" "$BK/titles-fix.conf"
  for l in init.lua agent-tab.lua; do [ -L "$REX_DIR/$l" ] && { [ "${APPLY:-}" = 1 ] && readlink "$REX_DIR/$l" > "$BK/link-$l" || echo "+ readlink $REX_DIR/$l > $BK/link-$l"; }; done
  [ -f "$PICKER" ] && run cp -p "$PICKER" "$BK/agent-picker"
  if [ "${APPLY:-}" = 1 ]; then { echo "orbs_pid=$(systemctl show -p MainPID --value orbs)"; echo "orbs_exe=$(readlink /proc/$(systemctl show -p MainPID --value orbs)/exe)"; echo "orbsrex_pid=$(systemctl --user show -p MainPID --value orbs-rex)"; echo "rex_pid=$(systemctl --user show -p MainPID --value rex)"; echo "up=$(orbs ls | tail -n +2 | awk '$2=="Up"{print $1}' | sort | tr '\n' ' ')"; echo "windows=$(rex window ls | md5sum | cut -c1-12)"; } > "$BK/state"; echo "backup in $BK"; fi ;;
detach)
  echo "detach: no restart, running processes keep their binaries until the switch restarts them"
  run $SUDO rm -f "$RUN_DROP"; run $SUDO rmdir "$(dirname "$RUN_DROP")"; run $SUDO $SYSTEMCTL daemon-reload
  run rm -f "$USER_DROP"; run rmdir "$(dirname "$USER_DROP")"; run $SYSTEMCTL --user daemon-reload ;;
test)
  echo "test: activation only (no profile, no boot entry; a reboot returns to the previous generation). orbs.service restarts (web links end, attachments reconnect, orbs keep running), then orbs-rex"
  run $SUDO ${S2C:-$TOP/bin/switch-to-configuration} test ;;
switch)
  # As nixos-rebuild does: the system PROFILE is set first (systemd-boot lists the profile's system-N-link generations, so
  # without this there is no boot entry for the candidate), then the configuration is switched.
  echo "switch: persistent. profile -> candidate (new generation), then switch-to-configuration switch"
  run $SUDO nix-env -p ${PROFILE:-/nix/var/nix/profiles/system} --set "$TOP"
  run $SUDO ${S2C:-$TOP/bin/switch-to-configuration} switch ;;
verify)
  echo "verify"; [ -f "$BK/state" ] && . "$BK/state"
  NP=$(systemctl show -p MainPID --value orbs); [ "$NP" != "${orbs_pid:-}" ] && ok "orbs restarted ($orbs_pid -> $NP)" || bad "orbs not restarted"
  echo "  orbs exe: $(readlink /proc/$NP/exe)  (expect the candidate's patched binary, not the installed one)"
  [ "$(orbs ls | tail -n +2 | awk '$2=="Up"{print $1}' | sort | tr '\n' ' ')" = "${up:-x}" ] && ok "same orbs Up" || bad "orbs Up set changed"
  RP=$(systemctl --user show -p MainPID --value orbs-rex); [ "$RP" != "${orbsrex_pid:-}" ] && ok "orbs-rex restarted" || bad "orbs-rex NOT restarted: the one manual step is: systemctl --user restart orbs-rex"
  systemctl --user show orbs-rex -p ExecStart --value | grep -q "orbs-rex-titles" && ok "orbs-rex runs the Nix watcher" || bad "orbs-rex ExecStart is not the Nix watcher"
  [ "$(systemctl --user show -p MainPID --value rex)" = "${rex_pid:-}" ] && ok "rex server untouched (same PID)" || bad "rex server PID changed"
  [ "$(rex window ls | md5sum | cut -c1-12)" = "${windows:-x}" ] && ok "same Rex windows" || echo "  note: windows differ (orbs may have changed them meanwhile)"
  [ "$(rex window ls | grep -c Resources)" = 1 ] && ok "one Resources window" || bad "Resources windows: $(rex window ls | grep -c Resources)"
  [ -L "$GEMINI" ] && ok "GEMINI.md link present" || bad "GEMINI.md link missing"; command -v tab-title >/dev/null && ok "tab-title on PATH" || echo "  note: tab-title is on PATH for NEW shells"
  [ $FAILS = 0 ] || exit 1 ;;
rollback)
  [ -d "$BK" ] || { echo "no backup dir: run backup first"; exit 1; }
  echo "rollback from $BK"
  echo "1. drop-ins back FIRST, without restart: the switch back then restarts onto them in one step"
  [ -f "$BK/socat-lookup.conf" ] && { run $SUDO install -d -m 755 "$(dirname "$RUN_DROP")"; run $SUDO cp -p "$BK/socat-lookup.conf" "$RUN_DROP"; run $SUDO $SYSTEMCTL daemon-reload; }
  [ -f "$BK/titles-fix.conf" ] && { run install -d -m 755 "$(dirname "$USER_DROP")"; run cp -p "$BK/titles-fix.conf" "$USER_DROP"; run $SYSTEMCTL --user daemon-reload; }
  if [ "${SWITCHED:-}" = 1 ]; then
    echo "2. previous system back (re-runs its tmpfiles: init.lua goes to the OLD target)"
    if [ "${MODE:-test}" = switch ]; then   # the candidate was made persistent: the profile goes back to generation ${OLDGEN:-58} first
      run $SUDO nix-env -p ${PROFILE:-/nix/var/nix/profiles/system} --switch-generation "${OLDGEN:-58}"
      run $SUDO ${S2C_OLD:-${PROFILE:-/nix/var/nix/profiles/system}/bin/switch-to-configuration} switch
    else run $SUDO ${S2C_OLD:-$OLD/bin/switch-to-configuration} test; fi
  else echo "2. (no switch happened: skipped)"; fi
  echo "3. links as they were"; for l in init.lua agent-tab.lua; do [ -f "$BK/link-$l" ] && run ln -sfn "$(cat "$BK/link-$l")" "$REX_DIR/$l"; done
  [ -L "$GEMINI" ] && case "$(readlink "$GEMINI")" in /etc/agents/server.md) run rm -f "$GEMINI";; esac
  [ -f "$BK/agent-picker" ] && run cp -p "$BK/agent-picker" "$PICKER"
  echo "4. then: $0 verify-rollback is manual: orbs exe must be the candidate dev binary again, titles watcher the staged one" ;;
*) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
