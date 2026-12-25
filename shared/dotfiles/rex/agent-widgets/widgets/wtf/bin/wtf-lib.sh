# Helpers for bin/wtf-gather, kept apart so tests/gather_test.lua can call them.
# Source it; it defines functions only.

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# write FILE: stdin to FILE, atomically. In a pipeline (`jq ... | write f`)
# the producer's exit status is lost, so a failed producer shows up as empty
# or invalid input: write keeps the old FILE then, says so in the log, and
# returns 1. A .json FILE must parse.
write() {
  t="$1.tmp.$$"
  cat >"$t"
  if [ ! -s "$t" ] || { case $1 in *.json) ! jq -e . "$t" >/dev/null 2>&1 ;; *) false ;; esac; }; then
    rm -f "$t"
    echo "wtf-gather: not writing $1: the new content was empty or invalid; kept the old file" >>"${log:-/dev/stderr}"
    return 1
  fi
  mv -f "$t" "$1"
}

# Remaining budget arithmetic: awk prints "a - b", floored at 0.
minus() { awk -v a="$1" -v b="$2" 'BEGIN { r = a - b; if (r < 0) r = 0; printf "%.4f", r }'; }
# The cost a run reported, or the whole remaining budget when it didn't say.
run_cost() {
  c=$(jq -r 'select(.type=="result") | .total_cost_usd // empty' "$1" 2>/dev/null | tail -1)
  echo "${c:-$2}"
}

