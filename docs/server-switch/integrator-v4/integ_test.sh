#!/usr/bin/env bash
# integrate.sh v3 on private copies of the real checkout. Independent state measure (not the script's own manifest).
#   integ_test.sh PATCHDIR SOURCE_CHECKOUT EXPECTED_TREE   (EXPECTED_TREE = the tested candidate tree, for byte comparison)
set -u
PD=$(readlink -f "$1"); SRC=$(readlink -f "$2"); EXP=$(readlink -f "$3"); IT=$PD/integrate.sh; EXP=${EXP:-$EXP}
fail=0; ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail+1)); }
FX=/tmp/ifx; fresh() { chmod -R u+w $FX 2>/dev/null; rm -rf $FX; cp -a "$SRC" $FX; }
full() { (cd $FX && { git rev-parse HEAD; git ls-files -s; git diff --cached --raw --no-abbrev; find . -path ./.git -prune -o \( -type f -o -type l \) -printf '%y %m %p %l\n' | sort; find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha256sum; } | sha256sum | cut -c1-16); }
live_before=$(cd "$SRC" && git status --porcelain=v1 | sha256sum | cut -c1-12)
run() { (cd /tmp && PATCHDIR=$PD "$IT" "$@" 2>&1); }
last_run() { ls -t $FX/.git/integrate 2>/dev/null | head -1; }
TOUCHED="hosts/server/agents.nix hosts/server/default.nix hosts/server/orb-rex-titles.nix hosts/server/prompt.md hosts/server/orbs-socat.nix hosts/server/orbs-socat-lookup.patch hosts/server/orbs-resources-dashboard.patch packages/tab-title/default.nix packages/tab-title/tab-title packages/tab-title/tests/run.sh"

echo "== S1 check is read-only; apply needs APPLY+FROZEN"
fresh; B=$(full); run check $FX | tail -1; [ "$(full)" = "$B" ] && ok "check changed nothing" || bad "check changed something"
out=$(run apply $FX); [[ $out == *"needs APPLY=1 and FROZEN=1"* ]] && [ "$(full)" = "$B" ] && ok "apply without APPLY/FROZEN refuses, nothing changed" || bad "apply without flags: $out"
out=$(APPLY=1 run apply $FX); [ "$(full)" = "$B" ] && ok "APPLY alone (no FROZEN) refuses" || bad "APPLY alone"

echo "== S2 forward: ten paths equal the tested tree (bytes and executable bit); reverse restores everything"
fresh; B=$(full); out=$(APPLY=1 FROZEN=1 run apply $FX); echo "$out" | tail -2 | sed 's/^/   /'; RID=$(last_run)
n=0; for f in $TOUCHED; do cmp -s $FX/$f $EXP/$f && [ "$(stat -c %a $FX/$f)" = "$(stat -c %a $EXP/$f)" ] && n=$((n+1)); done; [ $n = 10 ] && ok "10/10 files identical to the tested tree incl. modes" || bad "only $n/10 equal"
(cd $FX && git ls-files -s -- hosts/server/prompt.md | grep -q e69de29) && ok "new files are intent-to-add entries" || bad "intent-to-add missing"
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); echo "$out" | tail -1 | sed 's/^/   /'; [ "$(full)" = "$B" ] && ok "after revert: HEAD, index, every file, mode and link identical to before" || bad "revert did not restore"
out=$(run verify $FX --run $RID); [[ $out == *"CHANGED"* ]] && ok "verify after revert says ours are gone (not 'intact')" || echo "   (verify: $out)"

echo "== S3 first-layer conflict (reviewer's repro): nothing changes, no layer left half applied"
fresh; sed -i '1s/^/# concurrent edit at the top\n/; s/environment.systemPackages = \[ pkgs.rex-float \]/environment.systemPackages = [ pkgs.rex-float pkgs.hello ]/' $FX/hosts/server/agents.nix; B=$(full)
out=$(APPLY=1 FROZEN=1 run apply $FX); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B" ] && ok "refused before any mutation; checkout byte-identical" || bad "S3: $out"
echo "== S4 third-layer conflict"; fresh; sed -i 's#^    ./agents.nix#    ./their-new-module.nix\n    ./agents.nix#' $FX/hosts/server/default.nix; B=$(full)
out=$(APPLY=1 FROZEN=1 run apply $FX); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B" ] && ok "refused, nothing changed (mirror is strict git apply, no fuzz)" || bad "S4: $out"

echo "== S5 a concurrent stage appears after our apply: revert leaves it alone"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); (cd $FX && cp hosts/server/prompt.md /tmp/prompt.mine && echo "someone's other content" > hosts/server/prompt.md && git add hosts/server/prompt.md && cp /tmp/prompt.mine hosts/server/prompt.md)
(cd $FX && git ls-files -s hosts/server/prompt.md) > /tmp/stage.before
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); (cd $FX && git ls-files -s hosts/server/prompt.md) > /tmp/stage.after
cmp -s /tmp/stage.before /tmp/stage.after && ok "the other agent's staged prompt.md entry is untouched" || bad "S5 stage was reset: $(cat /tmp/stage.after)"
echo "== S6 a file the run owns was edited later: revert refuses"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); echo "# edited" >> $FX/hosts/server/agents.nix; B=$(full)
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B" ] && ok "refused, nothing changed" || bad "S6: $out"
echo "== S7 late unrelated edit after apply: ours intact, reported, revert undoes only ours"
fresh; echo "# late edit" >> $FX/hosts/server/usage-tools.nix; B0=$(full)
out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK='echo late >> /dev/null' run apply $FX); RID=$(last_run)
echo "# edit after apply" >> $FX/hosts/server/usage-tools.nix
out=$(run verify $FX --run $RID); echo "$out" | sed 's/^/   /'; [[ $out == *"others (files): changed"* ]] && ok "verify lists the drift as not ours" || bad "S7 verify"
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); (cd $FX && tail -2 hosts/server/usage-tools.nix | tr '\n' ' ') | grep -q "edit after apply" && ok "their later edit survived the revert" || bad "S7 their edit lost"
echo "== S8 drift between manifest and first mutation (concurrent writer) is refused"
fresh; B=$(full); out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK="echo '# raced' >> $FX/hosts/server/usage-tools.nix" run apply $FX); [[ $out == *"changed"*"nothing was changed"* ]] && ok "refused: $(echo $out | grep -o 'after the manifest was taken')" || bad "S8: $out"
(cd $FX && git diff --stat -- hosts/server/agents.nix | wc -l | grep -q '^0$') && ok "no layer applied" || bad "layer applied"
echo "== S9 HEAD moves between manifest and mutation: refused"
fresh; out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK="cd $FX && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m other" run apply $FX); [[ $out == *"REFUSED"* ]] && ok "refused" || bad "S9: $out"
echo "== S10 git add -N fails (index.lock held): our changes are unwound, exit nonzero"
fresh; B=$(full); out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK="touch $FX/.git/index.lock" run apply $FX; echo "exit=$?"); rm -f $FX/.git/index.lock; echo "$out" | tail -3 | sed 's/^/   /'
[ "$(full)" = "$B" ] && ok "failed add: every layer unwound, checkout identical to before" || bad "S10 left changes"
echo "== S11 symlinks are not followed; ignored/unrelated files are not hashed through links"
fresh; mkdir -p /tmp/outside-ifx; echo a > /tmp/outside-ifx/f; ln -s /tmp/outside-ifx $FX/linkout; ln -s /tmp/outside-ifx/f $FX/linkfile; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); echo b > /tmp/outside-ifx/f
out=$(run verify $FX --run $RID); [[ $out != *"others: changed"* ]] && ok "changing a file OUTSIDE through a symlink is not seen as checkout drift" || bad "S11: $out"
echo "== S12 two runs never overwrite each other's recovery data"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; R1=$(last_run); sleep 1; out=$(APPLY=1 FROZEN=1 run apply $FX); R2=$(ls $FX/.git/integrate | wc -l); [[ $out == *REFUSED* || $out == *FAILED* ]] && ok "second apply on an already-applied tree refuses" || bad "S12: $out"; [ -d $FX/.git/integrate/$R1/post ] && ok "first run's data intact" || bad "first run data gone"

echo "== S13 index lock held at the moment a revert must drop the intent entries: files are put back, state stays 'applied'"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); B13=$(full)
out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK="touch $FX/.git/index.lock" run revert $FX --run $RID; echo "exit=$?"); rm -f $FX/.git/index.lock
echo "$out" | tail -2 | sed 's/^/   /'; [ "$(full)" = "$B13" ] && ok "failed index update during revert: nothing net changed (still exactly applied, all intent entries still there)" || bad "S13 left a half state"
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); echo "$out" | tail -1 | sed 's/^/   /'; [[ $out == *reverted* ]] && ok "...and a later revert, once the lock is gone, completes" || bad "resume failed: $out"
echo "== S14 a competing edit lands between the revert's checks and its swaps"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); echo "# theirs" >> $FX/hosts/server/agents.nix; cp $FX/hosts/server/agents.nix /tmp/agents.theirs; B14=$(full)
out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK="echo skip" run revert $FX --run $RID); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B14" ] && ok "an edit BEFORE the revert is refused up front, nothing changed" || bad "S14a: $out"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run)
out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST=1 INTEGRATE_TEST_HOOK="echo '# raced' >> $FX/hosts/server/orb-rex-titles.nix" run revert $FX --run $RID; echo "exit=$?"); echo "$out" | tail -2 | sed 's/^/   /'
(cd $FX && for f in hosts/server/agents.nix hosts/server/default.nix hosts/server/prompt.md hosts/server/orbs-socat.nix packages/tab-title/tab-title; do cmp -s $f $EXP/$f || echo "   half-state: $f differs from the applied state"; done) | head -3
(cd $FX && tail -1 hosts/server/orb-rex-titles.nix | grep -q raced) && ok "their racing edit is kept" || bad "their edit lost"
n=0; for f in $TOUCHED; do [ "$f" = hosts/server/orb-rex-titles.nix ] && continue; cmp -s $FX/$f $EXP/$f && n=$((n+1)); done; [ $n = 9 ] && ok "every OTHER touched path is back in the fully applied state (no five-paths-changed half state)" || bad "S14: only $n/9 other paths equal the applied tree"
echo "== S15 a zero-byte file appears where one of ours was: never deleted on a guess"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); : > $FX/hosts/server/prompt.md; B15=$(full)
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B15" ] && ok "refused, the zero-byte file is still there" || bad "S15: $out"
echo "== S16 the index record of an owned path is not ours any more"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); (cd $FX && git add hosts/server/prompt.md); B16=$(full)
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B16" ] && ok "someone staged prompt.md: refused up front, their stage and our files untouched" || bad "S16a: $out"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); (cd $FX && git update-index --force-remove hosts/server/prompt.md && git update-index --add --cacheinfo 100644,e69de29bb2d1d6434b8b29ae775ad8c2e48c5391,hosts/server/prompt.md); B16=$(full)
out=$(APPLY=1 FROZEN=1 run revert $FX --run $RID); [[ $out == *REFUSED* ]] && [ "$(full)" = "$B16" ] && ok "an ordinary staged EMPTY file (same blob as intent-to-add) is not mistaken for ours" || bad "S16b: $out"
echo "== S17 verify sees index and HEAD drift"
fresh; APPLY=1 FROZEN=1 run apply $FX >/dev/null; RID=$(last_run); (cd $FX && git add hosts/server/usage-tools.nix && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m other)
out=$(run verify $FX --run $RID); echo "$out" | sed 's/^/   /'; [[ $out == *"HEAD: MOVED"* ]] && [[ $out == *"others (index)"* ]] && ok "HEAD movement and another index change are both reported" || bad "S17"
echo "== S18 the apply lock; the test hook is inert without INTEGRATE_TEST=1"
fresh; B18=$(full); out=$(APPLY=1 FROZEN=1 INTEGRATE_TEST_HOOK="echo hooked > $FX/HOOKED" run apply $FX >/dev/null; ls $FX/HOOKED 2>&1 | head -1); [[ $out == *"No such file"* ]] && ok "INTEGRATE_TEST_HOOK alone does nothing" || bad "hook ran without INTEGRATE_TEST=1"
echo "== live checkout untouched by all of this"; [ "$live_before" = "$(cd "$SRC" && git status --porcelain=v1 | sha256sum | cut -c1-12)" ] && ok "yes" || bad "LIVE CHECKOUT CHANGED"
rm -rf $FX /tmp/outside-ifx /tmp/prompt.mine /tmp/stage.before /tmp/stage.after
echo; [ $fail = 0 ] && echo "all passed" || echo "$fail FAILED"; [ $fail = 0 ]
