#!/usr/bin/env bash
# activation.sh v4: persistent-switch helper for the combined Server candidate. HELD: nothing runs without APPLY=1; nothing here reloads
# or restarts Rex or touches a session. Phases are one-way and each is bound to what `begin` recorded; any surprise stops and preserves.
#   preflight                 read-only checks, exit 1 on any failure
#   begin                     (APPLY=1) preflight + VERIFIED, never-overwritten backup + the immutable inputs; prints TX
#   detach TX | test TX | persist TX | rollback TX     (APPLY=1) in that order, each once
#   verify TX | verify-rollback TX                     read-only, exit 1 on any mismatch (verify waits a bounded time for services)
#   rex-reload                refused: a separate, separately authorised step
# Privilege: every system-changing program (switch-to-configuration, nix-env, systemctl on the system manager, /run, /boot reads) goes through
# $SUDO (default sudo); the user-manager commands do not. State is data (read with sed/read, never sourced).
set -u
TOP=${TOP:?TOP (candidate toplevel) is required}; OLD=${OLD:?OLD (previous toplevel) is required}
PROFILE=${PROFILE:-/nix/var/nix/profiles/system}; OLDGEN=${OLDGEN:-58}; BOOTDIR=${BOOTDIR:-/boot}
RUN_DROP=${RUN_DROP:-/run/systemd/system/orbs.service.d/socat-lookup.conf}
USER_DROP=${USER_DROP:-$HOME/.config/systemd/user/orbs-rex.service.d/titles-fix.conf}
REX_DIR=${REX_DIR:-$HOME/.config/rex}; PICKER=${PICKER:-$HOME/.cache/orbs/bin/agent-picker}; GEMINI=${GEMINI:-$HOME/.gemini/GEMINI.md}
TXROOT=${TXROOT:-$HOME/.local/state/switch-tx}; PROCROOT=${PROCROOT:-/proc}; PREFLIGHT_MAX_AGE=${PREFLIGHT_MAX_AGE:-1800}
VERIFY_WAIT=${VERIFY_WAIT:-60}; SUDO=${SUDO-sudo}; REXLINKS=${REXLINKS:-"init.lua keys.lua orbs.lua blocks.lua agent-tab.lua agentwidgets"}
USER_UNIT_SHADOW=${USER_UNIT_SHADOW:-$(dirname "$(dirname "$USER_DROP")")/orbs-rex.service}
FAILS=0; ok() { echo "  ok   $*"; }; bad() { echo "  FAIL $*"; FAILS=$((FAILS+1)); }
die() { echo "activation: $*" >&2; exit "${2:-1}"; }
need_apply() { [ "${APPLY:-}" = 1 ] || die "refused: this changes the system; it needs APPLY=1 (held until authorised)" 2; }
cmd=${1:-}; TXID=${2:-}
tx() { [ -n "$TXID" ] || die "TX is required (never guessed)" 2; TX=$TXROOT/$TXID; [ -d "$TX" ] || die "no such transaction: $TXID" 2; }
kv() { sed -n "s/^$1=//p" "$TX/meta" 2>/dev/null | tail -1; }
setkv() { printf '%s=%s\n' "$1" "$2" >> "$TX/meta" || die "cannot write transaction state" 4; }
phase_done() { [ -e "$TX/phase-$1.done" ]; }
mark() { : > "$TX/phase-$1.done" || die "cannot record phase $1" 4; }
need_phase() { phase_done "$1" || die "refused: phase '$1' has not completed successfully for $TXID" 2; }
once() { phase_done "$1" && die "refused: phase '$1' was already $2 for $TXID (phases are one-way)" 2; return 0; }
stat_line() { local p=$1
  if [ -L "$p" ]; then printf 'link|%s|%s|%s' "$(stat -c %a "$p")" "$(stat -c %U:%G "$p")" "$(readlink "$p")"
  elif [ -f "$p" ]; then printf 'file|%s|%s|%s' "$(stat -c %a "$p")" "$(stat -c %U:%G "$p")" "$(sha256sum < "$p" | cut -c1-64)"
  elif [ -d "$p" ]; then printf 'dir|%s|%s|-' "$(stat -c %a "$p")" "$(stat -c %U:%G "$p")"
  elif [ -e "$p" ]; then printf 'other|-|-|-'
  else printf 'absent|-|-|-'; fi
}
watched() { echo "$RUN_DROP"; echo "$USER_DROP"; for n in $REXLINKS; do echo "$REX_DIR/$n"; done; echo "$PICKER"; dirname "$PICKER"; echo "$GEMINI"; }
# Complete, successful, structured snapshots only: any failure or empty answer is a failure (never an empty set).
live_ids() {
  local sl ids s v
  sl=$(rex api call session.list 2>/dev/null) || return 1; ids=$(jq -r '.sessions[]? | .session_id' <<<"$sl" 2>/dev/null) || return 1; [ -n "$ids" ] || return 1
  while IFS= read -r s; do printf 'session %s\n' "$s"
    v=$(rex api call -s "$s" session.view 2>/dev/null) || return 1
    jq -e '(.windows | type == "array") and (.windows | length >= 1)' <<<"$v" >/dev/null 2>&1 || return 1
    jq -r '.windows[]? | "window \(.window_id)", (.layers[]?.blocks[]? | "block \(.block_id)")' <<<"$v" 2>/dev/null || return 1
  done <<<"$ids"
}
orbs_up() { local o; o=$(orbs ls 2>/dev/null) || return 1; [ -n "$o" ] || return 1; awk 'NR>1 && $2=="Up"{print $1}' <<<"$o" | sort; }
pid_of() { if [ "${1:-}" = --user ]; then systemctl --user show -p MainPID --value "$2" 2>/dev/null; else systemctl show -p MainPID --value "$1" 2>/dev/null; fi; }
prop() { # [--user] unit property -> value, rc nonzero when the query itself failed
  if [ "${1:-}" = --user ]; then systemctl --user show -p "$3" --value "$2" 2>/dev/null; else systemctl show -p "$2" --value "$1" 2>/dev/null; fi; }
expected_orbs() { readlink -f "$TOP/sw/bin/orbs"; }
expected_watch() { grep -h '^ExecStart' "$TOP/etc/systemd/user/orbs-rex.service" | grep -oE '/[^ ]*watch\.lua' | head -1; }
tmpf_links() { grep -E "^L\+? $REX_DIR/[^ ]+ " "$TOP/etc/tmpfiles.d/00-nixos.conf" | awk '{print $2, $NF}'; }
maxgen() { local f; for f in "$PROFILE"-*-link; do [ -L "$f" ] && printf '%s\n' "$f"; done | sed -E 's#.*-([0-9]+)-link$#\1#' | grep -E '^[0-9]+$' | sort -n | tail -1; }   # the link NAMES (ls on a link to a directory lists the directory)
argv_has_watch() { # pid path -> the process's real argv has exactly this script followed by --all (NUL-separated, exact elements)
  local a; mapfile -d '' -t a < "$PROCROOT/$1/cmdline" 2>/dev/null || return 1
  local i; for ((i=0;i<${#a[@]}-1;i++)); do [ "${a[$i]}" = "$2" ] && [ "${a[$((i+1))]}" = "--all" ] && return 0; done; return 1; }
wait_for() { local i; for ((i=0;i<VERIFY_WAIT;i++)); do eval "$1" >/dev/null 2>&1 && return 0; sleep 1; done; eval "$1" >/dev/null 2>&1; }
state_hash() { { readlink -f "${CURSYS:-/run/current-system}"; readlink -f "$PROFILE"; pid_of orbs; pid_of --user orbs-rex orbs-rex; } 2>/dev/null | sha256sum | cut -c1-32; }
boot_entry() { $SUDO ls "$BOOTDIR/loader/entries" 2>/dev/null; }
boot_default() { $SUDO cat "$BOOTDIR/loader/loader.conf" 2>/dev/null | sed -n 's/^default[[:space:]]*//p' | head -1; }

preflight() {
  FAILS=0; echo "preflight (read-only)"
  [ -d "$TOP" ] && [ -x "$TOP/bin/switch-to-configuration" ] && ok "candidate present" || bad "candidate missing or not a system"
  [ -d "$OLD" ] && ok "previous system present" || bad "previous system missing"
  [ "$(readlink -f "${CURSYS:-/run/current-system}")" = "$(readlink -f "$OLD")" ] && ok "running system is the previous one" || bad "running system is not OLD (drift: rebuild/recheck)"
  [ "$(readlink -f "$PROFILE-$OLDGEN-link")" = "$(readlink -f "$OLD")" ] && ok "generation $OLDGEN is exactly OLD" || bad "generation $OLDGEN does not resolve to OLD"
  [ "$(readlink -f "$PROFILE")" = "$(readlink -f "$OLD")" ] && ok "the system profile currently selects OLD" || bad "the system profile does not select OLD"
  if nix-store -q --roots "$TOP" 2>/dev/null | grep -v '^{' | awk '{print $1}' | grep -qvE '^/tmp/'; then ok "candidate has a GC root outside /tmp"; else bad "candidate is rooted only from /tmp"; fi
  [ -z "${CHECK_SUDO:-}" ] || { $SUDO -n true 2>/dev/null && ok "passwordless sudo" || bad "no passwordless sudo"; }
  if shares=$(orbs share --list 2>&1); then n=$(printf '%s\n' "$shares" | tail -n +2 | grep -c .); if [ "$n" = 0 ]; then ok "no live web link"; elif [ "${ALLOW_LINK_LOSS:-}" = 1 ]; then ok "$n live link(s): loss accepted (ALLOW_LINK_LOSS=1)"; else bad "$n live web link(s) would end"; fi; else bad "cannot list web links (treated as NOT empty)"; fi
  up=$(orbs_up) && [ -n "$up" ] && ok "orbs Up: $(echo "$up" | wc -l)" || bad "cannot establish which orbs are Up (complete, successful listing required)"
  live_ids >/dev/null && ok "Rex sessions, windows and blocks: complete structured snapshot" || bad "no complete Rex snapshot (session.list/view failed or empty)"
  [ "$(systemctl is-active orbs 2>/dev/null)" = active ] || bad "orbs not active"
  for u in rex orbs-rex; do [ "$(systemctl --user is-active $u 2>/dev/null)" = active ] || bad "user $u not active"; done
  [ -e "$RUN_DROP" ] && ok "runtime override present" || bad "runtime override missing (expected for this plan)"
  [ -e "$USER_DROP" ] && ok "user override present" || bad "user override missing (expected for this plan)"
  [ ! -e "$USER_UNIT_SHADOW" ] && ok "no user unit shadows the Nix orbs-rex unit" || bad "a user unit file shadows orbs-rex: $USER_UNIT_SHADOW"
  [ -f "$TOP/etc/tmpfiles.d/00-nixos.conf" ] && [ -n "$(expected_watch)" ] && ok "expected links and watcher derivable from the candidate" || bad "cannot derive expectations from the candidate"
  [ $FAILS = 0 ]
}
valid_backup() { # the backup copy of a watched file still has the recorded hash
  local p=$1 i rec h; i=$(awk -F'\t' -v q="$p" '$1==q{print NR; exit}' "$TX/files.tsv"); [ -n "$i" ] || return 1
  rec=$(awk -F'\t' -v q="$p" '$1==q{print $2}' "$TX/files.tsv"); h=${rec##*|}; [ "$(sha256sum < "$TX/files/$i" 2>/dev/null | cut -c1-64)" = "$h" ]; }
bk_index() { awk -F'\t' -v q="$1" '$1==q{print NR; exit}' "$TX/files.tsv"; }
revalidate() { # the inputs recorded at begin must still hold: nothing moved since
  [ "$(readlink -f "${CURSYS:-/run/current-system}")" = "$(kv current)" ] || die "refused: the running system changed since begin" 5
  [ "$(readlink -f "$PROFILE")" = "$(kv profiletarget)" ] || die "refused: the system profile selection changed since begin (someone else switched?)" 5
  [ "$(maxgen)" = "$(kv maxgen)" ] || die "refused: a new profile generation appeared since begin" 5
  [ $(( $(date +%s) - $(kv begun) )) -le "$PREFLIGHT_MAX_AGE" ] || die "refused: preflight is older than ${PREFLIGHT_MAX_AGE}s; begin again" 5
  [ "$(orbs share --list 2>/dev/null | tail -n +2 | grep -c .)" = 0 ] || [ "${ALLOW_LINK_LOSS:-}" = 1 ] || die "refused: a web link was shared since begin" 5
  [ "$(orbs_up)" = "$(cat "$TX/orbs-up.txt")" ] || die "refused: the set of orbs Up changed since begin" 5
}
case $cmd in
preflight) preflight; r=$?; [ $r = 0 ] && echo "preflight passed" || echo "preflight: $FAILS problem(s)"; exit $r ;;
begin)
  need_apply; preflight || die "preflight failed: nothing was backed up or changed"
  TXID=$(date +%Y%m%d-%H%M%S)-$$; TX=$TXROOT/$TXID; mkdir -p "$TXROOT" && chmod 700 "$TXROOT" && mkdir -m 700 "$TX" || die "cannot create a NEW transaction dir (never overwritten)" 4
  mkdir "$TX/files" || die "cannot create backup dir" 4
  { echo "top=$(readlink -f "$TOP")"; echo "old=$(readlink -f "$OLD")"; echo "profile=$PROFILE"; echo "oldgen=$OLDGEN"; echo "current=$(readlink -f "${CURSYS:-/run/current-system}")"; echo "profiletarget=$(readlink -f "$PROFILE")"; echo "maxgen=$(maxgen)"; echo "begun=$(date +%s)"; } > "$TX/meta" || die "meta" 4
  : > "$TX/files.tsv" || die "files.tsv" 4; i=0
  while IFS= read -r p; do i=$((i+1)); printf '%s\t%s\n' "$p" "$(stat_line "$p")" >> "$TX/files.tsv" || die "record of $p" 4
    if [ -f "$p" ] && [ ! -L "$p" ]; then cp -p -- "$p" "$TX/files/$i" || die "backup of $p failed" 4; cmp -s "$p" "$TX/files/$i" || die "backup of $p does not verify" 4; fi
  done < <(watched)
  orbs_up > "$TX/orbs-up.txt" && live_ids > "$TX/rex-ids.txt" && [ -s "$TX/orbs-up.txt" ] && [ -s "$TX/rex-ids.txt" ] || die "complete identity records could not be taken" 4
  { echo "orbs $(pid_of orbs) $(readlink "$PROCROOT/$(pid_of orbs)/exe" 2>/dev/null)"; echo "orbs-rex $(pid_of --user orbs-rex orbs-rex)"; echo "rex $(pid_of --user rex rex)"; } > "$TX/proc.txt" || die "proc record" 4
  awk '{ if ($2 == "" || $2 == "0") exit 1 }' "$TX/proc.txt" || die "a service has no running process: refusing to begin" 4
  touch "$TX/preflight.ok" || die "cannot record preflight" 4; touch "$TX/backup.ok" || die "cannot record the backup marker (so the backup does not count)" 4
  echo "transaction: $TXID"; echo "backup verified: $(wc -l < "$TX/files.tsv") paths, $(wc -l < "$TX/orbs-up.txt") orbs, $(wc -l < "$TX/rex-ids.txt") Rex identities" ;;
detach)
  need_apply; tx; once detach-attempted "attempted"; [ -e "$TX/backup.ok" ] && [ -e "$TX/preflight.ok" ] || die "refused: no verified backup/preflight for $TXID" 2
  revalidate
  for p in "$RUN_DROP" "$USER_DROP"; do valid_backup "$p" || die "refused: the backup copy of $p is missing or does not match its record" 5
    [ "$(stat_line "$p")" = "$(awk -F'\t' -v q="$p" '$1==q{print $2}' "$TX/files.tsv")" ] || die "refused: $p is not the file that was backed up (changed since begin); nothing was changed" 5; done
  [ ! -e "$USER_UNIT_SHADOW" ] || die "refused: a user unit file shadows orbs-rex; nothing was changed" 5
  mark detach-attempted
  restore_sys() { local i; i=$(bk_index "$RUN_DROP"); $SUDO install -d -m 755 "$(dirname "$RUN_DROP")" && $SUDO cp -p "$TX/files/$i" "$RUN_DROP" && $SUDO systemctl daemon-reload; }
  restore_user() { local i; i=$(bk_index "$USER_DROP"); mkdir -p "$(dirname "$USER_DROP")" && cp -p "$TX/files/$i" "$USER_DROP" && systemctl --user daemon-reload; }
  $SUDO rm -f "$RUN_DROP" && { $SUDO rmdir "$(dirname "$RUN_DROP")" 2>/dev/null; true; }; [ ! -e "$RUN_DROP" ] || die "could not remove the runtime override; nothing else was changed" 1
  if ! $SUDO systemctl daemon-reload; then restore_sys; die "system daemon-reload failed after removing the override: override restored (verify it); user override untouched" 1; fi
  di=$(prop orbs DropInPaths) || { restore_sys; die "cannot query the effective system unit: override restored" 1; }
  grep -qF "$RUN_DROP" <<<"$di" && { restore_sys; die "the runtime override is still in effect after reload: restored" 1; }
  setkv sys_detached 1
  rm -f "$USER_DROP" && { rmdir "$(dirname "$USER_DROP")" 2>/dev/null; true; }
  if [ -e "$USER_DROP" ] || ! systemctl --user daemon-reload; then restore_user; restore_sys || echo "WARNING: could not restore the system override: use rollback" >&2; die "user override detach failed: BOTH overrides restored where possible; inspect before anything else" 1; fi
  udi=$(prop --user orbs-rex DropInPaths) || { restore_user; restore_sys; die "cannot query the effective user unit: both overrides restored" 1; }
  fp=$(prop --user orbs-rex FragmentPath) || { restore_user; restore_sys; die "cannot read the user unit's FragmentPath: both overrides restored" 1; }
  if grep -qF "$USER_DROP" <<<"$udi" || [ -n "$udi" ] || [ -e "$USER_UNIT_SHADOW" ]; then restore_user; restore_sys; die "an override or shadow still applies to orbs-rex ($udi): both overrides restored" 1; fi
  setkv user_detached 1; mark detach; echo "detached: both overrides removed and their managers reloaded; no service was restarted" ;;
test)
  need_apply; tx; need_phase detach; once test-attempted "attempted"; revalidate
  mark test-attempted
  $SUDO "$TOP/bin/switch-to-configuration" test || { setkv test_failed 1; die "switch-to-configuration test FAILED: do NOT persist; use rollback (the candidate may be partly active)" 1; }
  while IFS= read -r p; do printf '%s\t%s\n' "$p" "$(stat_line "$p")"; done < <(watched) > "$TX/post.tsv" || die "cannot record the state the test activation produced" 4
  mark test; echo "test activation finished: run verify $TXID (separate step)" ;;
persist)
  need_apply; tx; need_phase test; once persist-set-started "started"; phase_done rollback && die "refused: persistence after a rollback is not allowed for this transaction" 2
  [ -e "$TX/verify.ok" ] && [ "$(cat "$TX/verify.ok")" = "$(state_hash)" ] || die "refused: verify has not passed for the CURRENT state (it must be re-run if anything moved)" 2
  [ "$(readlink -f "$PROFILE")" = "$(kv old)" ] || die "refused: the profile no longer selects OLD" 5
  [ "$(readlink -f "$PROFILE-$(kv oldgen)-link")" = "$(kv old)" ] || die "refused: generation $(kv oldgen) no longer resolves to OLD" 5
  [ "$(maxgen)" = "$(kv maxgen)" ] || die "refused: a new profile generation appeared since begin" 5
  mark persist-set-started
  $SUDO nix-env -p "$PROFILE" --set "$TOP" || die "profile registration FAILED: NOT switching; the live test activation stays; use rollback" 1
  link=$(readlink "$PROFILE") || die "cannot read the profile link" 1; gen=${link#system-}; gen=${gen%-link}
  [[ $gen =~ ^[0-9]+$ ]] || die "cannot determine the new generation number from '$link': NOT switching" 1
  [ "$gen" = "$(( $(kv maxgen) + 1 ))" ] || die "the new generation is $gen, not the expected $(( $(kv maxgen) + 1 )) (someone else moved the profile): NOT switching" 1
  [ "$(readlink -f "$PROFILE")" = "$(kv top)" ] && [ "$(readlink -f "$PROFILE-$gen-link")" = "$(kv top)" ] || die "the profile does not select the candidate after --set: NOT switching" 1
  setkv newgen "$gen"; mark persist-set-done
  $SUDO "$TOP/bin/switch-to-configuration" switch || { mark persist-failed; die "switch-to-configuration switch FAILED after the profile moved to generation $gen: use rollback (it handles the profile)" 1; }
  mark persist; rm -f "$TX/verify.ok"; echo "persisted as generation $gen: run verify $TXID" ;;
rollback)
  need_apply; tx; once rollback "done"; rc=0
  [ -e "$TX/backup.ok" ] || die "refused: no verified backup" 2
  # 0. everything we will copy back must still match its record, and nothing may have been put in the way since
  for p in "$RUN_DROP" "$USER_DROP"; do rec=$(awk -F'\t' -v q="$p" '$1==q{print $2}' "$TX/files.tsv"); k=${rec%%|*}
    if [ "$k" = file ]; then valid_backup "$p" || die "refused: the backup copy of $p is corrupted or missing; nothing was changed" 5
      cur=$(stat_line "$p"); if [ "$cur" != "$rec" ] && [ "$cur" != "absent|-|-|-" ]; then die "refused: $p exists but is not the backed-up file (someone created or edited it); it is preserved and nothing was changed" 5; fi; fi; done
  # 1. both overrides back FIRST (no restart): the switch back then lands on them
  for p in "$RUN_DROP" "$USER_DROP"; do i=$(bk_index "$p"); rec=$(awk -F'\t' -v q="$p" '$1==q{print $2}' "$TX/files.tsv"); [ "${rec%%|*}" = file ] || continue; [ "$(stat_line "$p")" = "$rec" ] && continue
    if [ "$p" = "$RUN_DROP" ]; then $SUDO install -d -m 755 "$(dirname "$p")" && $SUDO cp -p "$TX/files/$i" "$p" || { echo "FAILED to restore $p"; rc=1; }
    else mkdir -p "$(dirname "$p")" && cp -p "$TX/files/$i" "$p" || { echo "FAILED to restore $p"; rc=1; }; fi; done
  $SUDO systemctl daemon-reload || { echo "FAILED: system daemon-reload"; rc=1; }; systemctl --user daemon-reload || { echo "FAILED: user daemon-reload"; rc=1; }
  [ $rc = 0 ] || die "overrides could not be restored/loaded: NOT touching the system generation; fix this first (state kept in $TX)" 1
  # 2. the previous system back, along the path that matches the ACTUAL state (markers alone do not say what happened)
  cs=$(readlink -f "${CURSYS:-/run/current-system}"); pt=$(readlink -f "$PROFILE")
  if [ "$pt" != "$(kv old)" ]; then
    [ "$(readlink -f "$PROFILE-$(kv oldgen)-link")" = "$(kv old)" ] || die "generation $(kv oldgen) no longer resolves to OLD: NOT switching anything" 1
    $SUDO nix-env -p "$PROFILE" --switch-generation "$(kv oldgen)" || die "could not select generation $(kv oldgen): NOT running any switch program (the profile's would be the candidate's)" 1
    [ "$(readlink -f "$PROFILE")" = "$(kv old)" ] || die "the profile does not select OLD after --switch-generation: NOT running any switch program" 1
    $SUDO "$(kv old)/bin/switch-to-configuration" switch || die "OLD/switch-to-configuration switch FAILED: system state uncertain; do not assume rollback" 1
  elif [ "$cs" != "$(kv old)" ]; then $SUDO "$(kv old)/bin/switch-to-configuration" test || die "OLD/switch-to-configuration test FAILED: system state uncertain" 1
  else echo "the system already is OLD on OLD's profile: only the overrides needed restoring"; fi
  # 3. home state: restore only what the transaction itself changed; anything else changed since is preserved and reported
  while IFS=$'\t' read -r p rec; do IFS='|' read -r kind mode owner data <<<"$rec"; case $p in "$RUN_DROP"|"$USER_DROP"|"$(dirname "$PICKER")") continue ;; esac
    cur=$(stat_line "$p"); [ "$cur" = "$rec" ] && continue
    post=$(awk -F'\t' -v q="$p" '$1==q{print $2}' "$TX/post.tsv" 2>/dev/null)
    if [ -z "$post" ] || [ "$cur" != "$post" ]; then echo "left $p: it changed after the transaction (not by it): preserved"; rc=1; continue; fi
    case $kind in
      link) ln -sfn "$data" "$p" || { echo "FAILED to restore link $p"; rc=1; } ;;
      file) j=$(bk_index "$p"); valid_backup "$p" && cp -p "$TX/files/$j" "$p" || { echo "FAILED to restore $p (backup invalid)"; rc=1; } ;;
      absent) rm -f -- "$p" || rc=1 ;;
      dir) echo "note: metadata of $p differs ($cur); not touched" ;;
    esac; done < "$TX/files.tsv"
  mark rollback-attempted; [ $rc = 0 ] || die "rollback finished with problems (see above); run verify-rollback" 1
  mark rollback; echo "rollback steps completed: run verify-rollback $TXID before believing it" ;;
verify)
  tx; FAILS=0; echo "verify (read-only; waits up to ${VERIFY_WAIT}s for services)"
  wait_for 'orbs ls'; wait_for '[ "$(pid_of --user orbs-rex orbs-rex)" != 0 ] && [ -n "$(pid_of --user orbs-rex orbs-rex)" ]'
  np=$(pid_of orbs); op=$(awk '$1=="orbs"{print $2}' "$TX/proc.txt")
  if [ -n "$np" ] && [ "$np" != 0 ] && [ "$np" != "$op" ]; then ok "orbs restarted (new pid $np)"; else bad "orbs not restarted, or pid is 0/empty ($np)"; fi
  [ "$(readlink "$PROCROOT/$np/exe" 2>/dev/null)" = "$(expected_orbs)" ] && ok "orbs runs the candidate's binary" || bad "orbs does not run the candidate's binary"
  [ "$(prop orbs ActiveState)" = active ] && ok "orbs active" || bad "orbs not active"
  orbs ls >/dev/null 2>&1 && ok "orbs CLI answers" || bad "orbs CLI does not answer"
  up=$(orbs_up) && [ "$up" = "$(cat "$TX/orbs-up.txt")" ] && ok "same orbs Up" || bad "the set of orbs Up changed (or could not be listed)"
  wp=$(pid_of --user orbs-rex orbs-rex); owp=$(sed -n 's/^orbs-rex //p' "$TX/proc.txt")
  if [ -n "$wp" ] && [ "$wp" != 0 ] && [ "$wp" != "$owp" ]; then ok "watcher restarted"; else bad "watcher not restarted, or pid 0/empty"; fi
  [ "$(prop --user orbs-rex ActiveState)" = active ] && ok "watcher unit active" || bad "watcher unit not active"
  argv_has_watch "$wp" "$(expected_watch)" && ok "the running watcher's argv has exactly the candidate's watch.lua followed by --all" || bad "the running watcher's real argv is not the candidate's watch.lua"
  [ -z "$(prop orbs DropInPaths)" ] && ok "no override on orbs" || bad "override on orbs (or the query failed)"
  [ -z "$(prop --user orbs-rex DropInPaths)" ] && ok "no override on orbs-rex" || bad "override on orbs-rex (or the query failed)"
  [ "$(pid_of --user rex rex)" = "$(sed -n 's/^rex //p' "$TX/proc.txt")" ] && ok "Rex server process unchanged" || bad "Rex server pid changed"
  if LIVE=$(live_ids); then awk '{print $1" "$2}' <<<"$LIVE" | sort > "$TX/live-now.txt"; gone=0; while read -r k id rest; do grep -Fxq -- "$k $id" "$TX/live-now.txt" || { bad "Rex $k $id from before is gone"; gone=1; }; done < "$TX/rex-ids.txt"; [ $gone = 0 ] && ok "every Rex session/window/block identity from before still exists (exact IDs)"; else bad "no complete Rex snapshot"; fi
  while read -r p tgt; do [ "$(readlink "$p" 2>/dev/null)" = "$tgt" ] && ok "link $(basename "$p") exact" || bad "link $(basename "$p") is not exactly the candidate's"; done < <(tmpf_links)
  src=$(grep -E "^C $PICKER " "$TOP/etc/tmpfiles.d/00-nixos.conf" | awk '{print $NF}'); [ -n "$src" ] && cmp -s "$src" "$PICKER" && ok "picker bytes equal the candidate's" || bad "picker bytes differ from the candidate's"
  [ "$(readlink "$GEMINI" 2>/dev/null)" = /etc/agents/server.md ] && ok "Gemini link exact" || bad "Gemini link missing/wrong"
  [ "$(readlink -f "${CURSYS:-/run/current-system}")" = "$(kv top)" ] && ok "current-system is the candidate" || bad "current-system is not the candidate"
  if phase_done persist; then ng=$(kv newgen)
    [ "$(readlink -f "$PROFILE")" = "$(kv top)" ] && [ "$(readlink -f "$PROFILE-$ng-link")" = "$(kv top)" ] && ok "profile and generation $ng select the candidate" || bad "profile/generation do not select the candidate"
    be=$(boot_entry) || be=; [ -n "$be" ] || bad "boot entries could not be listed: boot persistence NOT confirmed"
    grep -Fxq "nixos-generation-$ng.conf" <<<"$be" && ok "boot entry nixos-generation-$ng.conf exists (exact)" || bad "boot entry for generation $ng NOT confirmed"
    grep -Fxq "nixos-generation-$(kv oldgen).conf" <<<"$be" && ok "fallback boot entry (generation $(kv oldgen)) retained" || bad "fallback boot entry NOT confirmed"
    [ "$(boot_default)" = "nixos-generation-$ng.conf" ] && ok "boot default is generation $ng" || bad "boot default is not generation $ng ($(boot_default))"
  else [ "$(readlink -f "$PROFILE")" = "$(kv old)" ] && ok "profile still selects OLD (test only)" || bad "profile moved during a test-only run"; fi
  if [ $FAILS = 0 ]; then state_hash > "$TX/verify.ok" && { echo "verify passed"; exit 0; } || { echo "verify passed but could not be recorded"; exit 1; }; else rm -f "$TX/verify.ok"; echo "verify: $FAILS problem(s)"; exit 1; fi ;;
verify-rollback)
  tx; FAILS=0; echo "verify-rollback (read-only; waits up to ${VERIFY_WAIT}s)"
  wait_for 'orbs ls'; wait_for '[ -n "$(pid_of --user orbs-rex orbs-rex)" ] && [ "$(pid_of --user orbs-rex orbs-rex)" != 0 ]'
  [ "$(readlink -f "${CURSYS:-/run/current-system}")" = "$(kv old)" ] && ok "current-system is OLD" || bad "current-system is NOT OLD"
  [ "$(readlink -f "$PROFILE")" = "$(kv old)" ] && ok "profile selects OLD" || bad "profile does not select OLD"
  np=$(pid_of orbs); [ -n "$np" ] && [ "$np" != 0 ] && ok "orbs running" || bad "orbs not running"
  [ "$(readlink "$PROCROOT/$np/exe" 2>/dev/null)" = "$(awk '$1=="orbs"{print $3}' "$TX/proc.txt")" ] && ok "orbs runs the same binary as before" || bad "orbs binary differs from before"
  for p in "$RUN_DROP" "$USER_DROP"; do i=$(bk_index "$p"); [ -n "$i" ] && [ -e "$p" ] && cmp -s "$p" "$TX/files/$i" && ok "override $(basename "$p") restored byte-for-byte" || bad "override $(basename "$p") not restored"; done
  prop orbs DropInPaths | grep -qF "$RUN_DROP" && ok "runtime override is in effect" || bad "runtime override NOT in effect"
  prop --user orbs-rex DropInPaths | grep -qF "$USER_DROP" && ok "user override is in effect" || bad "user override NOT in effect"
  wp=$(pid_of --user orbs-rex orbs-rex); staged=$(grep -oE '/[^ ]*watch\.lua' "$TX/files/$(bk_index "$USER_DROP")" 2>/dev/null | head -1)
  [ "$(prop --user orbs-rex ActiveState)" = active ] && [ -n "$wp" ] && [ "$wp" != 0 ] && [ -n "$staged" ] && argv_has_watch "$wp" "$staged" && ok "the restored watcher is running with the staged watch.lua (real argv)" || bad "the restored watcher is not running as before (dead, or wrong argv)"
  [ "$(pid_of --user rex rex)" = "$(sed -n 's/^rex //p' "$TX/proc.txt")" ] && ok "Rex server process unchanged" || bad "Rex server pid changed"
  while IFS=$'\t' read -r p rec; do case $p in "$RUN_DROP"|"$USER_DROP") continue ;; esac; [ "$(stat_line "$p")" = "$rec" ] || bad "$p is not as it was before"; done < "$TX/files.tsv"
  if LIVE=$(live_ids); then awk '{print $1" "$2}' <<<"$LIVE" | sort > "$TX/live-now.txt"; while read -r k id rest; do grep -Fxq -- "$k $id" "$TX/live-now.txt" || bad "Rex $k $id from before is gone"; done < "$TX/rex-ids.txt"; else bad "no complete Rex snapshot"; fi
  up=$(orbs_up) && [ "$up" = "$(cat "$TX/orbs-up.txt")" ] && ok "same orbs Up" || bad "orbs Up set differs (or could not be listed)"
  if phase_done persist-set-done; then be=$(boot_entry) || be=; [ "$(boot_default)" = "nixos-generation-$(kv oldgen).conf" ] && grep -Fxq "nixos-generation-$(kv oldgen).conf" <<<"$be" && ok "boot default is generation $(kv oldgen) again" || bad "boot default is not generation $(kv oldgen) (or boot entries unreadable)"; fi
  echo "NOTE: if Rex's config was reloaded separately, restoring it needs its own authorised reload (not done here)"
  [ $FAILS = 0 ] && echo "rollback verified" || { echo "verify-rollback: $FAILS problem(s): NOT restored"; exit 1; } ;;
rex-reload) die "refused: a Rex config reload (and its session-survival check) is a separate step needing separate authorisation; this helper never does it" 2 ;;
*) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
