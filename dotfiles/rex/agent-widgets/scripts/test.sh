#!/bin/sh
# Run every widget's tests against a throwaway Rex server.
#
#   scripts/test.sh              # all widgets
#   scripts/test.sh checklist    # one widget
#   AGENTWIDGETS_BARE_PATH=1 scripts/test.sh   # the server gets the bare PATH of a
#                                              # Rex systemd service (see lib.sh)
#
# Each widgets/NAME/tests/*_test.lua runs with `rex do`, in a fresh session.
set -eu
. "$(dirname "$0")/lib.sh"
need_rex
start_server

failed=0
for dir in "$ROOT"/widgets/*/ "$ROOT"/; do
  name=$(basename "$dir"); [ "$dir" = "$ROOT/" ] && name=common
  [ $# -gt 0 ] && [ "$name" != "$1" ] && continue
  for test in "$dir"tests/*_test.lua; do
    [ -e "$test" ] || continue
    session=$(trex new "test-$name" --json | sed -n 's/.*"session_id": *"\([^"]*\)".*/\1/p' | head -1)
    echo "== ${test#$ROOT/}"
    # rex= and sock= let a test run this repo's scripts against the throwaway server;
    # blockwire= (from $BLOCKWIRE) is the binary the blockwire widget's live tests serve with.
    if trex do -s "$session" "$test" root="$ROOT" rex="$(command -v "$REX")" sock="$SOCK" blockwire="${BLOCKWIRE:-}" >"$SERVER_DIR/out" 2>&1; then :; else failed=1; fi
    # rex do prints the script's output, then its return value as JSON.
    grep -v '^{' "$SERVER_DIR/out" || true
  done
done

if [ $failed -ne 0 ]; then
  echo "FAILED" >&2
  exit 1
fi
echo "all tests passed"
