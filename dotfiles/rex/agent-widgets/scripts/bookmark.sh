#!/bin/sh
# Bookmark a terminal, or list, jump to and remove bookmarks, without a
# bookmarks pane open. Agents use it to bookmark their own pane.
#
#   scripts/bookmark.sh [add] [-b BLOCK] [-t TEXT] [-n NOTE] [-g "TAG ..."]
#       Bookmark BLOCK (default $REX_BLOCK): TEXT, or else the bottom of its screen.
#   scripts/bookmark.sh list [QUERY]      Print bookmarks as JSON lines, newest first.
#   scripts/bookmark.sh jump REF          Focus the pane, or resume the agent session.
#   scripts/bookmark.sh remove REF        Delete a bookmark.
#       REF is an id (or a unique id prefix), or #N for the Nth line of the last list.
#
# Bookmarks live in ~/.local/state/agentwidgets/bookmarks.jsonl
# (or $AGENTWIDGETS_BOOKMARKS); every bookmarks pane shows them.
# REX is the rex binary (default rex), REX_FLAGS extra flags such as -S SOCKET.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
REX=${REX:-rex}

cmd=add
case "${1:-}" in add|list|jump|remove) cmd=$1; shift ;; esac

block=${REX_BLOCK:-} text= note= tags= query= id=
case $cmd in
  add)
    while [ $# -gt 0 ]; do
      case $1 in
        -b) block=$2; shift 2 ;;
        -t) text=$2; shift 2 ;;
        -n) note=$2; shift 2 ;;
        -g) tags=$2; shift 2 ;;
        -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
        *) echo "bookmark.sh: unknown argument $1" >&2; exit 2 ;;
      esac
    done
    [ -n "$block" ] || { echo "bookmark.sh: give -b BLOCK or run inside Rex" >&2; exit 2; } ;;
  list) query=${1:-} ;;
  jump|remove) id=${1:?give a bookmark id}; ;;
esac

script=$(mktemp "${TMPDIR:-/tmp}/bookmark.XXXXXX.lua")
trap 'rm -f "$script" "$script.out"' EXIT
cat >"$script" <<'EOF'
package.path = rex.args.root .. "/?.lua;" .. package.path
local a = rex.args
local M = require("widgets.bookmarks.model")
local S = require("widgets.bookmarks.store")
local C = require("widgets.bookmarks.capture")
local J = require("widgets.bookmarks.jump")
local function arg(v) if v ~= nil and v ~= "" then return v end end
math.randomseed(os.time())
if a.cmd == "add" then
  local bm = C.add{ block_id = a.block, text = arg(a.text), note = arg(a.note), tags = arg(a.tags),
    source = arg(a.text) and "agent" or nil }
  print(rex.json.encode(bm))
  return
end
local list = M.sort((S.load()))
if a.cmd == "list" then
  local ids = {}
  for i, bm in ipairs(M.filter(list, a.query or "")) do
    print(rex.json.encode(M.public(bm, i)))
    ids[i] = bm.id
  end
  S.save_last_list(ids)  -- so #N means the Nth line printed here
elseif a.cmd == "jump" then
  local bm, err = M.find(list, a.id, S.last_list())
  if not bm then error(err, 0) end
  print(rex.json.encode(J.jump(bm, {})))
elseif a.cmd == "remove" then
  local bm, err = M.find(list, a.id, S.last_list())
  if not bm then error(err, 0) end
  -- Under the lock, from the file as it is now, by id.
  local removed, rerr = S.update(function(l) return M.remove(l, bm.id) end)
  if not removed then error(rerr, 0) end
  print(rex.json.encode(removed))
end
EOF

# shellcheck disable=SC2086
"$REX" ${REX_FLAGS:-} do "$script" root="$here" cmd="$cmd" block="$block" text="$text" note="$note" \
  tags="$tags" query="$query" id="$id" >"$script.out" || status=$?
grep -v '^null$' "$script.out" || true
rm -f "$script.out"
exit "${status:-0}"
