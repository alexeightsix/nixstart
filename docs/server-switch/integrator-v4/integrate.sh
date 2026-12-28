#!/usr/bin/env bash
# integrate.sh v4: puts the three layers (0001 titles/prompt/tab-title, 0002 Resources, 0003 socat) into a nixstart checkout, or takes
# exactly them out again, without touching anyone else's worktree, index or HEAD.
#   integrate.sh check  [TARGET]              read-only: strict dry run of all layers, in order, on a mirror of ONLY the touched files
#   integrate.sh apply  [TARGET]              needs APPLY=1 and FROZEN=1 (an exclusive edit window you attest)
#   integrate.sh revert [TARGET] --run ID     needs APPLY=1 and FROZEN=1; the run is never guessed
#   integrate.sh verify [TARGET] --run ID     read-only: is the checkout (files, index, HEAD) exactly as that run left it
# Rules
#  * Per-run, never-overwritten records: HEAD, every index record, every file's type/mode/hash (symlinks are described, never followed).
#  * Strict `git apply` only (no fuzz). Any drift before a mutation refuses.
#  * Index changes are ONE git call each (add -N / rm --cached), so they happen entirely or not at all. Intent-to-add is recognised by
#    git's own flag, not by the empty blob (an ordinary staged empty file has the same blob).
#  * A revert rechecks, immediately before replacing each path, that it is still exactly what this run left; if any path is not, or an index
#    record is not ours, it refuses BEFORE changing anything, or undoes what it already swapped. Nothing is deleted on a guess (no "empty file" cleanup).
#  * Residual, said plainly: between a path's last check and its replacement (microseconds) a writer can still win; the FROZEN window is what closes that.
set -u
set -o pipefail
export LC_ALL=C
MODE=${1:-}; shift || true; TARGET=$HOME/dev/nixstart; RUN=
while [ $# -gt 0 ]; do case $1 in --run) RUN=${2:-}; shift 2 ;; *) TARGET=$1; shift ;; esac; done
PD=${PATCHDIR:-$(cd "$(dirname "$0")" && pwd)}
LAYERS=("$PD/0001-server-tab-titles.patch" "$PD/0002-resources-dashboard.patch" "$PD/0003-orbs-socat.patch")
die() { echo "integrate: $*" >&2; exit "${2:-1}"; }
cd "$TARGET" 2>/dev/null || die "no such checkout: $TARGET" 2
git rev-parse --git-dir >/dev/null 2>&1 || die "not a git checkout" 2
cd "$(git rev-parse --show-toplevel)" || exit 2
GD=$(cd "$(git rev-parse --git-dir)" && pwd)
for l in "${LAYERS[@]}"; do [ -r "$l" ] || die "missing layer $l" 2; done
testhook() { [ "${INTEGRATE_TEST:-}" = 1 ] && [ -n "${INTEGRATE_TEST_HOOK:-}" ] && eval "$INTEGRATE_TEST_HOOK"; return 0; }   # tests only

touched() { for l in "${LAYERS[@]}"; do grep -h '^+++ b/' "$l" | sed -e 's#^+++ b/##' -e 's#[[:space:]].*$##'; done | sort -u; }
newfiles() { for l in "${LAYERS[@]}"; do awk '/^\+\+\+ b\//{p=$2; sub("^b/","",p)} /^@@ -0,0 /{print p}' "$l"; done | sort -u; }
fhash() { if [ -L "$1" ]; then readlink "$1" | sha256sum | cut -c1-64; else sha256sum < "$1" | cut -c1-64; fi; }
wt() { # type<TAB>mode<TAB>hash<TAB>path of every tracked/untracked-unignored path (symlinks described, not followed)
  git ls-files -c -o --exclude-standard -z | sort -z | while IFS= read -r -d '' p; do
    if [ -L "$p" ]; then printf 'l\t-\t%s\t%s\n' "$(fhash "$p")" "$p"
    elif [ -f "$p" ]; then printf 'f\t%s\t%s\t%s\n' "$(stat -c %a "$p")" "$(fhash "$p")" "$p"
    elif [ -e "$p" ]; then printf 'o\t-\t-\t%s\n' "$p"
    else printf 'x\t-\t-\t%s\n' "$p"; fi
  done
}
idx() { git ls-files -s | sort -t$'\t' -k2; }
ita() { # is the index entry of $1 an intent-to-add entry (git's own flag, bit 0x20000000)?
  local f; f=$(git ls-files --debug -- "$1" | sed -n 's/.*flags: *//p' | head -1); [[ $f =~ ^[0-9a-fA-F]+$ ]] && [ $(( 0x$f & 0x20000000 )) -ne 0 ]; }
has_entry() { git ls-files --error-unmatch -- "$1" >/dev/null 2>&1; }
only() { awk -F'\t' 'NR==FNR{t[$0]=1;next} !($NF in t)' "$1" -; }
sel() { awk -F'\t' 'NR==FNR{t[$0]=1;next} ($NF in t)' "$1" -; }
snap() { wt > "$1/wt.tsv" || return 1; idx > "$1/idx.txt" || return 1; git rev-parse HEAD > "$1/head" || return 1; }
same() { cmp -s "$1" "$2"; }
journal() { [ -n "${R:-}" ] && printf '%s %s\n' "$(date +%s)" "$*" >> "$R/journal"; }
mirror_check() { # strict, in order, on a mirror holding ONLY the touched files; expected-after goes to $1/expected.tsv
  local M=$1/mirror p l; rm -rf "$M"; mkdir -p "$M" || return 1
  while IFS= read -r p; do
    if [ -L "$p" ] || { [ -e "$p" ] && [ ! -f "$p" ]; }; then die "refused: touched path $p is not a plain file" 3; fi
    [ -f "$p" ] && { mkdir -p "$M/$(dirname "$p")" && cp -p -- "$p" "$M/$p" || die "cannot mirror $p" 4; }
  done < "$1/touched.txt"
  for l in "${LAYERS[@]}"; do (cd "$M" && git apply --whitespace=nowarn "$l") 2>"$1/mirror.err" || { echo "REFUSED: ${l##*/} does not apply strictly, in order, to this checkout as it is now:"; head -3 "$1/mirror.err"; return 1; }; done
  : > "$1/expected.tsv"
  while IFS= read -r p; do
    if [ -f "$M/$p" ] && [ ! -L "$M/$p" ]; then printf 'f\t%s\t%s\t%s\n' "$(stat -c %a "$M/$p")" "$(fhash "$M/$p")" "$p"; else printf 'x\t-\t-\t%s\n' "$p"; fi
  done < "$1/touched.txt" >> "$1/expected.tsv"
}
tmpdir() { D=$(mktemp -d "$GD/integrate-tmp.XXXXXX") || die "no temp dir" 4; touched > "$D/touched.txt"; newfiles > "$D/new.txt"; }
lock() { exec 8>"$GD/integrate.lock"; flock -n 8 || die "another integrate run holds the lock" 4; }
need_window() { [ "${APPLY:-}" = 1 ] && [ "${FROZEN:-}" = 1 ] || die "refused: $1 needs APPLY=1 and FROZEN=1 (an exclusive edit window you attest)" 2; }

case $MODE in
check)
  tmpdir; trap 'rm -rf "$D"' EXIT
  mirror_check "$D" || exit 1; echo "check ok: all ${#LAYERS[@]} layers apply strictly, in order, to $(wc -l < "$D/touched.txt") touched files; nothing was changed"; exit 0 ;;
apply)
  need_window apply; lock
  RUNID=$(date +%Y%m%d-%H%M%S)-$$; R=$GD/integrate/$RUNID; mkdir -p "$GD/integrate" && mkdir "$R" || die "cannot create $R (never overwritten)" 4
  touched > "$R/touched.txt" || die "touched list" 4; newfiles > "$R/new.txt" || die "new list" 4
  snap "$R" || die "cannot take the manifest" 4; journal "manifest taken"
  mirror_check "$R" || { echo "(run directory kept: $R)"; exit 1; }
  testhook
  mkdir "$R/pre"; snap "$R/pre" || die "cannot re-read the checkout" 4
  for f in head idx.txt wt.tsv; do same "$R/$f" "$R/pre/$f" || die "REFUSED: the checkout changed ($f) after the manifest was taken; nothing was changed" 5; done
  applied=(); : > "$R/owned-adds.txt"
  unwind() { # only what THIS run did. The index first (one call), then the layers, then the files it created.
    local i p ours=()
    while IFS= read -r p; do [ -n "$p" ] && has_entry "$p" && ita "$p" && ours+=("$p"); done < "$R/owned-adds.txt"
    if [ ${#ours[@]} -gt 0 ]; then
      git rm --cached -q -- "${ours[@]}" 2>"$R/rm.err" || { journal "PARTIAL: could not drop ${#ours[@]} intent entries"; echo "PARTIAL: the layers are applied AND ${#ours[@]} intent-to-add entries could not be removed ($(head -1 "$R/rm.err")). The checkout is in the fully applied state; nothing was half-undone. After the other git process is gone: revert --run $RUNID" >&2; return 1; }
    fi
    local mine=(); while IFS= read -r p; do [ -f "$p" ] && [ "$(fhash "$p")" = "$(awk -F'\t' -v q="$p" '$4==q{print $3}' "$R/expected.tsv")" ] && ! has_entry "$p" && mine+=("$p"); done < "$R/new.txt"
    for ((i=${#applied[@]}-1;i>=0;i--)); do git apply --whitespace=nowarn -R --check "${applied[$i]}" 2>/dev/null && git apply --whitespace=nowarn -R "${applied[$i]}" || { journal "PARTIAL: unwind stopped at ${applied[$i]##*/}"; echo "UNWIND STOPPED at ${applied[$i]##*/}: partial state; run $RUNID kept for review" >&2; return 1; }; done
    for p in "${mine[@]}"; do [ -e "$p" ] && [ ! -s "$p" ] && rm -f -- "$p"; done   # only files this run created and its own reverse just emptied
    return 0; }
  for l in "${LAYERS[@]}"; do
    git apply --whitespace=nowarn --check "$l" 2>"$R/apply.err" && git apply --whitespace=nowarn "$l" 2>>"$R/apply.err" || { echo "FAILED at ${l##*/}: $(head -1 "$R/apply.err")"; unwind && echo "layers already applied were taken out again"; exit 1; }
    applied+=("$l"); journal "applied ${l##*/}"
  done
  adds=(); while IFS= read -r p; do if has_entry "$p"; then echo "note: $p already has an index entry (someone else's): left alone" >&2; else adds+=("$p"); fi; done < "$R/new.txt"
  if [ ${#adds[@]} -gt 0 ]; then
    git add -N -- "${adds[@]}" 2>"$R/add.err" || { echo "git add -N failed ($(head -1 "$R/add.err")): nothing was added to the index"; unwind && echo "layers taken out again"; exit 1; }
    printf '%s\n' "${adds[@]}" > "$R/owned-adds.txt"; journal "intent entries added: ${#adds[@]}"
  fi
  mkdir "$R/post"; snap "$R/post" || { echo "cannot take the post manifest"; exit 1; }; bad=0; drift=0
  [ "$(cat "$R/head")" = "$(cat "$R/post/head")" ] || { echo "VERIFY: HEAD changed"; drift=1; }
  sel "$R/touched.txt" < "$R/post/wt.tsv" | sort -t$'\t' -k4 > "$R/post-touched.tsv"; sort -t$'\t' -k4 "$R/expected.tsv" > "$R/exp-sorted.tsv"
  same "$R/post-touched.tsv" "$R/exp-sorted.tsv" || { echo "VERIFY: our files are not exactly the expected bytes/modes"; bad=1; }
  while IFS= read -r p; do [ -n "$p" ] && { has_entry "$p" && ita "$p" || { echo "VERIFY: $p is not an intent-to-add entry"; bad=1; }; }; done < "$R/owned-adds.txt"
  only "$R/touched.txt" < "$R/wt.tsv" > "$R/o1"; only "$R/touched.txt" < "$R/post/wt.tsv" > "$R/o2"; same "$R/o1" "$R/o2" || { echo "VERIFY: another file changed meanwhile:"; diff "$R/o1" "$R/o2" | grep '^[<>]' | cut -f4 | sort -u | head -5; drift=1; }
  only "$R/touched.txt" < "$R/idx.txt" > "$R/i1"; only "$R/touched.txt" < "$R/post/idx.txt" > "$R/i2"; same "$R/i1" "$R/i2" || { echo "VERIFY: another index record changed"; drift=1; }
  if [ $bad != 0 ]; then echo "OUR changes are not as expected: unwinding only what this run owns"; unwind; exit 1; fi
  touch "$R/complete"
  if [ $drift != 0 ]; then echo "APPLIED, but another change landed in the checkout meanwhile (ours are intact). Review; undo with: revert --run $RUNID"; echo "run: $RUNID"; exit 6; fi
  echo "applied; every other file, index record and HEAD identical to the manifest"; echo "run: $RUNID"; exit 0 ;;
verify|revert)
  [ -n "$RUN" ] || die "--run RUNID is required (never guessed)" 2; R=$GD/integrate/$RUN; [ -e "$R/complete" ] || die "no such completed run: $RUN" 2
  [ $MODE = revert ] && { need_window revert; lock; }
  tmpdir; trap 'rm -rf "$D"' EXIT; snap "$D" || die "cannot take the manifest" 4
  sel "$R/touched.txt" < "$D/wt.tsv" | sort -t$'\t' -k4 > "$D/now-touched.tsv"
  owned_ok=1; same "$D/now-touched.tsv" "$R/exp-sorted.tsv" || owned_ok=0
  only "$R/touched.txt" < "$D/wt.tsv" > "$D/o3"; only "$R/touched.txt" < "$R/post/wt.tsv" > "$D/o4"
  only "$R/touched.txt" < "$D/idx.txt" > "$D/i3"; only "$R/touched.txt" < "$R/post/idx.txt" > "$D/i4"
  # index records of the touched paths must be what the run left (existing targets) and ours (intent-to-add) for new files
  idx_ok=1; sel "$R/touched.txt" < "$D/idx.txt" > "$D/it-now" 2>/dev/null; sel "$R/touched.txt" < "$R/post/idx.txt" > "$D/it-post"; same "$D/it-now" "$D/it-post" || idx_ok=0
  while IFS= read -r p; do [ -n "$p" ] && { has_entry "$p" && ita "$p" || idx_ok=0; }; done < "$R/owned-adds.txt"
  if [ $MODE = verify ]; then
    [ $owned_ok = 1 ] && echo "ours (files): still exactly as the run left them" || echo "ours (files): CHANGED since the run"
    [ $idx_ok = 1 ] && echo "ours (index): intent entries and touched records as left" || echo "ours (index): CHANGED since the run"
    [ "$(git rev-parse HEAD)" = "$(cat "$R/head")" ] && echo "HEAD: unchanged" || echo "HEAD: MOVED since the run"
    drift=0; same "$D/o3" "$D/o4" || { echo "others (files): changed since the run (not ours):"; diff "$D/o3" "$D/o4" | grep '^[<>]' | cut -f4 | sort -u | head -8; drift=1; }
    same "$D/i3" "$D/i4" || { echo "others (index): changed since the run (not ours)"; drift=1; }
    [ $owned_ok = 1 ] && [ $idx_ok = 1 ] && [ "$(git rev-parse HEAD)" = "$(cat "$R/head")" ]; exit $? ; fi
  # ---- revert: every ownership check BEFORE the first change
  [ $owned_ok = 1 ] || die "REFUSED: a file this run owns was changed since (not ours any more); nothing was changed" 5
  [ $idx_ok = 1 ] || die "REFUSED: an index record this run owns is not as it left it (someone staged it, or it is not an intent-to-add entry any more); nothing was changed" 5
  [ "$(git rev-parse HEAD)" = "$(cat "$R/head")" ] || die "REFUSED: HEAD moved since the run; nothing was changed" 5
  M=$D/mirror; mkdir -p "$M"; while IFS= read -r p; do [ -f "$p" ] && { mkdir -p "$M/$(dirname "$p")" && cp -p -- "$p" "$M/$p"; }; done < "$R/touched.txt"
  for ((i=${#LAYERS[@]}-1;i>=0;i--)); do (cd "$M" && git apply --whitespace=nowarn -R "${LAYERS[$i]}") 2>"$D/rev.err" || die "REFUSED: ${LAYERS[$i]##*/} does not reverse strictly (someone edited near it?): $(head -1 "$D/rev.err"); nothing was changed" 5; done
  while IFS= read -r p; do [ -e "$M/$p" ] && [ ! -s "$M/$p" ] && rm -f -- "$M/$p"; done < "$R/new.txt"   # (mirror only) a new file reverses to empty = absent
  mkdir -p "$D/fwd"; while IFS= read -r p; do [ -f "$p" ] && { mkdir -p "$D/fwd/$(dirname "$p")" && cp -p -- "$p" "$D/fwd/$p"; }; done < "$R/touched.txt"
  testhook
  swapped=()
  compensate() { local q; for q in "${swapped[@]}"; do if [ -f "$D/fwd/$q" ]; then cp -p -- "$D/fwd/$q" "$q.fwd.$$" && mv -f -- "$q.fwd.$$" "$q"; else rm -f -- "$q"; fi; done; }
  while IFS= read -r p; do
    want=$(awk -F'\t' -v q="$p" '$4==q{print $3}' "$R/exp-sorted.tsv")
    [ -f "$p" ] && [ ! -L "$p" ] && [ "$(fhash "$p")" = "$want" ] || { echo "REVERT STOPPED: $p changed under us; undoing what was already swapped"; compensate; journal "revert stopped at $p"; exit 1; }
    if [ -f "$M/$p" ]; then cp -p -- "$M/$p" "$p.rev.$$" && mv -f -- "$p.rev.$$" "$p" || { echo "REVERT STOPPED: cannot replace $p; undoing"; rm -f -- "$p.rev.$$"; compensate; exit 1; }
    else rm -f -- "$p" || { echo "REVERT STOPPED: cannot remove $p; undoing"; compensate; exit 1; }; fi
    swapped+=("$p")
  done < "$R/touched.txt"
  ours=(); while IFS= read -r p; do [ -n "$p" ] && has_entry "$p" && ita "$p" && ours+=("$p"); done < "$R/owned-adds.txt"
  if [ ${#ours[@]} -gt 0 ]; then git rm --cached -q -- "${ours[@]}" 2>"$D/rm.err" || { echo "REVERT STOPPED: the index could not be updated ($(head -1 "$D/rm.err")); putting the files back as they were"; compensate; exit 1; }; fi
  mkdir "$D/after"; snap "$D/after" || die "cannot verify" 4; fail=0
  sel "$R/touched.txt" < "$D/after/wt.tsv" | sort -t$'\t' -k4 > "$D/a-touched.tsv"; sel "$R/touched.txt" < "$R/wt.tsv" | sort -t$'\t' -k4 > "$D/b-touched.tsv"
  same "$D/a-touched.tsv" "$D/b-touched.tsv" || { echo "VERIFY: touched files are not back to their original bytes/modes/absence"; fail=1; }
  only "$R/touched.txt" < "$D/after/wt.tsv" > "$D/o5"; same "$D/o5" "$D/o3" || { echo "VERIFY: another file changed during the revert"; fail=1; }
  same "$D/after/idx.txt" "$R/idx.txt" || { echo "NOTE: the index differs from the pre-run manifest (others' own staging since)"; only "$R/touched.txt" < "$D/after/idx.txt" > "$D/i5"; same "$D/i5" "$D/i3" || fail=1; }
  [ $fail = 0 ] && { echo "reverted: only this run's changes were undone"; exit 0; } || exit 1 ;;
*) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
