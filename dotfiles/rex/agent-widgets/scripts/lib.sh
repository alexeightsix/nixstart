# Shared helpers for scripts/*.sh. Source it; don't run it.
#
# REX     the rex binary to use (default: rex on PATH). Needs Rex 1.1.0-preview.2+,
#         the first version with Lua block types.

ROOT=$(cd "$(dirname "$0")/.." && pwd)
REX=${REX:-rex}

need_rex() {
  if ! command -v "$REX" >/dev/null 2>&1; then
    echo "error: $REX not found; set REX=/path/to/rex" >&2
    exit 1
  fi
  version=$("$REX" version 2>/dev/null | awk 'NR==1 {print $2}')
  case "$version" in
    1.0.*|0.*|"")
      echo "error: $REX is version ${version:-unknown}; Lua block types need 1.1.0-preview.2 or newer" >&2
      echo "       (Nix: https://pkgs.superlogical.com/rex/nix/preview.tar.gz)" >&2
      exit 1 ;;
  esac
}

# Start a private Rex server that loads this repo's init.lua, and stop it on exit.
# Sets SOCK and runs `trex` as rex against it.
start_server() {
  run_dir=${XDG_RUNTIME_DIR:-/tmp}
  SERVER_DIR=$(mktemp -d "${TMPDIR:-/tmp}/agentwidgets.XXXXXX")
  # Widgets that keep state in the home folder (the orchestrator's approvals)
  # use this throwaway one in tests, never the real ~/.local/state.
  export XDG_STATE_HOME="$SERVER_DIR/state-home"
  mkdir -p "$XDG_STATE_HOME"
  SOCK="$run_dir/agentwidgets-$$.sock"   # unix sockets need a short path
  # Widgets that keep files in the home folder use these instead, so tests never touch the real ones.
  export AGENTWIDGETS_BOOKMARKS="$SERVER_DIR/bookmarks.jsonl"
  export AGENTWIDGETS_SELECTIONS="$SERVER_DIR/selections.json"
  # Port 9 (discard) has nothing listening: tests never reach a real agentsview
  # or open a browser.
  export AGENTWIDGETS_AGENTSVIEW_URL="http://127.0.0.1:9"
  unset AGENTWIDGETS_AGENTSVIEW_TOKEN
  "$REX" server run --listen "unix://$SOCK" --state-dir "$SERVER_DIR/state" \
    --config "$ROOT/init.lua" --restore=false >"$SERVER_DIR/server.log" 2>&1 &
  SERVER_PID=$!
  trap stop_server EXIT INT TERM
  tries=0
  until trex server status 2>/dev/null | grep -q 'agentwidgets.*running'; do
    tries=$((tries + 1))
    if [ $tries -gt 300 ] || ! kill -0 $SERVER_PID 2>/dev/null; then
      echo "error: the test server or its plugins did not start; log:" >&2
      grep -E 'WARN|ERROR|stderr' "$SERVER_DIR/server.log" >&2 || tail -20 "$SERVER_DIR/server.log" >&2
      exit 1
    fi
    sleep 0.1
  done
}

stop_server() {
  [ -n "${SERVER_PID:-}" ] && trex server stop >/dev/null 2>&1
  [ -n "${SERVER_PID:-}" ] && wait $SERVER_PID 2>/dev/null
  rm -rf "${SERVER_DIR:-/nonexistent}" "${SOCK:-/nonexistent}"
  SERVER_PID=
}

trex() { "$REX" -S "unix://$SOCK" --autostart=false "$@"; }
