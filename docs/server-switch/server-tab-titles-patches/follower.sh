#!/usr/bin/env bash
# Scoped activation of ONLY the Codex tab follower. Nothing changes unless APPLY=1 (otherwise changing steps are printed "+ ...").
#   follower.sh preflight   read-only: what it would rename, and every precondition
#   follower.sh start       stage the files, start ONE transient user service (tab-follow-live)
#   follower.sh status      the unit, and what each target tab is called
#   follower.sh stop        stop the unit (tabs keep their names)
#   follower.sh undo        stop; give back ONLY the names this follower recorded (ledger) and that are still unchanged; remove its own files
set -u
REV=${REV:-$(date +%Y%m%d)}; SRC=${SRC:-$HOME/dev/server-tab-titles-patches/follow}
STAGE=${STAGE:-$HOME/.local/share/tab-follow/$REV}; UNIT=tab-follow-live
REXBIN=${REXBIN:-/nix/store/py4ykkdggydyd4006g83ldqr0p1698bb-rex-1.1.0-preview.4/bin}
TT=${TT:-$(readlink -f "${TOPROOT:-$HOME/.local/state/switch-roots/result-final}/sw/bin/tab-title" 2>/dev/null)}
SYSRUN=${SYSRUN:-systemd-run}; SCTL=${SCTL:-systemctl}; SESSION=${TAB_FOLLOW_SESSION:-Orbs}
run() { if [ "${APPLY:-}" = 1 ]; then "$@"; else echo "+ $*"; fi; }
FAILS=0; ok() { echo "  ok   $*"; }; bad() { echo "  FAIL $*"; FAILS=$((FAILS+1)); }
targets() { rex block ls -s "$SESSION" --json | jq -r '.blocks[] | select(.flavor=="com.superlogical.terminal.shell" and .label=="agents") | .block_id'; }
label_of() { w=$(rex block inspect "$1" | sed -n 's/^window: //p'); rex window inspect "$w" | sed -n 's/^label: //p'; }
case ${1:-} in
preflight)
  echo "preflight (read-only)"
  [ -x "$SRC/tab-follow" ] && ok "tab-follow present ($(sha256sum "$SRC/tab-follow" | cut -c1-12))" || bad "no $SRC/tab-follow"
  [ -x "$TT" ] && ok "tab-title: $TT" || bad "tab-title wrapper not found (is the candidate rooted?)"
  command -v jq >/dev/null && ok "jq" || bad "jq"; [ -x "$REXBIN/rex" ] && ok "rex $REXBIN" || bad "rex binary"
  [ "$($SCTL --user is-active $UNIT 2>/dev/null)" = active ] && bad "$UNIT already running" || ok "no follower running yet"
  [ "$($SCTL --user is-active rex)" = active ] && ok "Rex server active (it is only READ, never reloaded)" || bad "rex not active"
  echo "  linger (do user units survive logout): $(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)"
  echo "  dry run on the LIVE session (rename stubbed, nothing typed, nothing renamed):"
  D=$(mktemp); printf '#!/bin/sh\necho "set: $2"\n' > $D; chmod +x $D
  PATH="$REXBIN:$PATH" TAB_FOLLOW_SESSION=$SESSION TAB_FOLLOW_TAB_TITLE=$D "$SRC/tab-follow" --once 2>&1 | sed 's/^tab-follow: /    would name /'
  rm -f $D
  for b in $(targets); do app=$(rex block call -b "$b" program_status 2>/dev/null | jq -r '[.records[]?|.effective_app]|first // "-"'); printf '    tab %s: agent=%-12s window label now: %s\n' "${b: -6}" "$app" "$(label_of $b)"; done
  [ -d "$HOME/.local/state/tab-title" ] && echo "  note: tab-title state exists: $(ls $HOME/.local/state/tab-title | wc -l) entries" || ok "no tab-title state yet (nothing named by an agent so far)"
  [ $FAILS = 0 ] && echo "preflight passed" || { echo "preflight: $FAILS problem(s)"; exit 1; } ;;
start)
  run mkdir -p "$STAGE"; run cp -p "$SRC/tab-follow" "$STAGE/tab-follow"
  run $SYSRUN --user --unit=$UNIT --collect --description="Name Codex tabs from the title Codex shows (read-only on tabs)" \
    -p Restart=on-failure -p RestartSec=10 -p KillMode=control-group -p Nice=10 -p MemoryMax=64M \
    --setenv=PATH="$REXBIN:/run/current-system/sw/bin" --setenv=TAB_FOLLOW_TAB_TITLE="$TT" --setenv=TAB_FOLLOW_SESSION="$SESSION" \
    --setenv=TAB_FOLLOW_APPS=codex --setenv=TAB_FOLLOW_LABEL=agents --setenv=TAB_FOLLOW_INTERVAL=5 "$STAGE/tab-follow" ;;
status)
  $SCTL --user show $UNIT -p ActiveState,SubState,MainPID,NRestarts,ActiveEnterTimestamp 2>&1; for b in $(targets); do printf 'tab %s: %s\n' "${b: -6}" "$(label_of $b)"; done ;;
stop) run $SCTL --user stop $UNIT ;;
undo)
  # Only what the follower itself recorded. A name is given back only if the tab STILL shows exactly that name and tab-title
  # still has it on record as the last one applied; a hand-typed name, or one the agent set itself later, is left alone.
  # The shared tab-title state directory is never removed: other agents use it too (tab-title removes only the entry it clears).
  L=${TAB_FOLLOW_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/tab-follow}; S=${XDG_STATE_HOME:-$HOME/.local/state}/tab-title
  run $SCTL --user stop $UNIT
  for f in "$L"/*; do [ -f "$f" ] || continue; w=${f##*/}; IFS=$'\t' read -r b t < "$f"
    cur=$(rex window inspect -s "$SESSION" "window:$w" 2>/dev/null | sed -n 's/^label: //p'); mine=$(cat "$S/$w" 2>/dev/null)
    if [ -n "$t" ] && [ "$cur" = "$t" ] && [ "$mine" = "$t" ]; then run env REX_BLOCK="$b" "$TT" clear
    else echo "  leave window $w: not the follower's name any more (typed by hand, or set by the agent itself)"; fi
    run rm -f "$f"
  done
  [ -d "$L" ] && run rmdir "$L" 2>/dev/null; run rm -rf "$STAGE" ;;
*) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
