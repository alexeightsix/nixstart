#!/usr/bin/env bash
# Puts the three layers (0001 titles/prompt/tab-title, 0002 Resources, 0003 socat) into a nixstart CHECKOUT without
# touching anyone else's edits. All or nothing: the layers are first applied to a mirror of the worktree; only if
# that is clean are they applied for real, with the other files' checksums and index entries compared after.
#   integrate.sh [TARGET]             apply (APPLY=1; otherwise it only checks on the mirror)
#   integrate.sh [TARGET] --revert    take exactly these layers out again
set -u
TARGET=${1:-$HOME/dev/nixstart}; MODE=${2:-apply}; PD=${PATCHDIR:-$(cd "$(dirname "$0")" && pwd)}
LAYERS=("$PD/0001-server-tab-titles.patch" "$PD/0002-resources-dashboard.patch" "$PD/0003-orbs-socat.patch")
cd "$TARGET" || exit 2; git rev-parse --git-dir >/dev/null 2>&1 || { echo "not a git checkout"; exit 2; }
touched() { for l in "${LAYERS[@]}"; do grep -h "^+++ b/" "$l" | sed -e "s#^+++ b/##" -e "s#[[:space:]].*##"; done | sort -u; }
newfiles() { for l in "${LAYERS[@]}"; do awk "/^\\+\\+\\+ b\\//{p=\$2; sub(\"^b/\",\"\",p)} /^@@ -0,0 /{print p}" "$l"; done | sort -u; }
others() { git ls-files -c -o --exclude-standard -z | sort -z | while IFS= read -r -d "" f; do [ -f "$f" ] && sha256sum -- "$f"; done | grep -vF -f <(touched | sed "s/^/  /"); }
index_others() { git ls-files -s | grep -vF -f <(touched | sed 's/^/\t/') ; }
SNAP=$(git rev-parse --git-dir)/integrate-snapshot
if [ "$MODE" = --revert ]; then
  for ((i=${#LAYERS[@]}-1;i>=0;i--)); do git apply --whitespace=nowarn -R "${LAYERS[$i]}" || { echo "revert of ${LAYERS[$i]##*/} failed: stop, nothing more was changed"; exit 1; }; done
  for f in $(newfiles); do [ -e "$f" ] && [ ! -s "$f" ] && rm -f -- "$f"; git reset -q -- "$f" 2>/dev/null; done
  echo "reverted"; [ -f "$SNAP/others.sha" ] && { diff -q <(others) "$SNAP/others.sha" >/dev/null && echo "everyone else's files: identical to before the integration" || echo "NOTE: others' files changed since (their own edits)"; }; exit 0
fi
# 1. mirror check
M=$(mktemp -d); trap 'rm -rf $M' EXIT
git ls-files -c -o --exclude-standard -z | xargs -0 tar -cf - 2>/dev/null | tar -C $M -xf -
(cd $M && for l in "${LAYERS[@]}"; do patch -p1 -s --no-backup-if-mismatch < "$l" || { echo "REFUSED: ${l##*/} does not apply to this checkout as it is now (a concurrent edit?). Nothing was changed."; exit 1; }; done) || exit 1
echo "mirror check: all three layers apply cleanly to the checkout as it is now"
[ "${APPLY:-}" = 1 ] || { echo "(check only: APPLY=1 to apply)"; exit 0; }
# 2. snapshot, apply, verify
mkdir -p "$SNAP"; others > "$SNAP/others.sha"; index_others > "$SNAP/index.txt"; git rev-parse HEAD > "$SNAP/head"; for f in $(touched); do [ -e "$f" ] && sha256sum "$f"; done > "$SNAP/touched-before.sha"
applied=()
for l in "${LAYERS[@]}"; do
  if git apply --whitespace=nowarn --check "$l" 2>/dev/null && git apply --whitespace=nowarn "$l"; then applied+=("$l"); else
    echo "REFUSED at ${l##*/} (changed under us): undoing the layers already applied"; for ((i=${#applied[@]}-1;i>=0;i--)); do git apply --whitespace=nowarn -R "${applied[$i]}"; done; exit 1; fi
done
for f in $(newfiles); do git add -N -- "$f"; done
bad=0; diff -q <(others) "$SNAP/others.sha" >/dev/null && echo "verify: every file that is not one of ours is byte-identical" || { echo "VERIFY FAILED: another file changed"; bad=1; }
diff -q <(index_others) "$SNAP/index.txt" >/dev/null && echo "verify: index entries of other files unchanged" || { echo "VERIFY FAILED: index"; bad=1; }
[ "$(git rev-parse HEAD)" = "$(cat $SNAP/head)" ] && echo "verify: HEAD unchanged (no commit)"
exit $bad
