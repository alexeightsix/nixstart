-- Integration tests: create real bookmarks blocks and terminals on a Rex
-- server, bookmark the terminals, and drive the pane through methods and keys.
--   rex do -s SESSION widgets/bookmarks/tests/block_test.lua root="$PWD"
-- scripts/test.sh runs this against a throwaway server, with
-- AGENTWIDGETS_BOOKMARKS pointing at a scratch file.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local S = require("widgets.bookmarks.store")

local FLAVOR = "com.agentwidgets.bookmarks.bookmarks"
local CREATOR = "com.agentwidgets.bookmarks"
local F = rex.args.root .. "/widgets/bookmarks/tests/fixtures"
local CLAUDE_ID = "0b7c1d2e-1111-4a2b-9c3d-5e6f7a8b9c0d"

assert(os.getenv("AGENTWIDGETS_BOOKMARKS"), "run through scripts/test.sh, which points AGENTWIDGETS_BOOKMARKS at a scratch file")
os.remove(S.path())

local windows = {}
local function new_window(layout)
  local w, err = rex.session.new_window{ focus = false, layout = layout }
  assert(w, err)
  windows[#windows + 1] = w.window_id
  return w
end

local function new_bookmarks(options, cols, rows)
  local w = new_window(rex.layout.block{ flavor = FLAVOR, options = options })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols or 72, rows = rows or 20 }
  return b, w.block_ids[1]
end

-- sh by absolute path: with shell = "none" the server looks the command up on
-- its own PATH, which AGENTWIDGETS_BARE_PATH=1 makes bare.
local SH = require("scripts.lib.find_program").find("sh")
local function new_terminal(script)
  local w = new_window(rex.layout.block{ flavor = "com.superlogical.terminal.shell",
    options = { shell = "none", command = { SH, "-c", script .. "; exec sleep 600" }, cwd = rex.args.root } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = 60, rows = 10 }
  return b, w.block_ids[1]
end

local function screen_with(b, text, timeout)
  local deadline = os.time() + (timeout or 3)
  local content
  repeat
    content = b:format{}.content
    if content:find(text, 1, true) then return content end
    rex.sleep(0.05)
  until os.time() > deadline
  error("screen never showed " .. string.format("%q", text) .. ":\n" .. content, 2)
end

local function key(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

local function call(b, method, args)
  local r, err = b:call(method, args or {})
  if r == nil and err then error(err, 2) end
  return r
end

print("bookmarks block")

t.test("block type is registered with its methods and events", function()
  local types = assert(rex.call("block_creator.list", { session_id = rex.session_id }))
  local found
  for _, c in ipairs(types.creators or {}) do
    if c.name == CREATOR then found = c end
  end
  t.ok(found, "creator " .. CREATOR .. " is listed")
  for _, name in ipairs({ "add", "list", "get", "jump", "remove", "edit", "set_filter", "show", "open_agentsview" }) do
    t.ok(found.api.methods[name], "method " .. name)
  end
  t.ok(found.api.events.changed and found.api.events.jumped, "events changed and jumped")
end)

local b, bid = new_bookmarks()

t.test("an empty list says how to add bookmarks", function()
  local screen = screen_with(b, "No bookmarks yet.")
  t.contains(screen, "ctrl+shift+b")
  t.contains(screen, "enter jump")
end)

local term, tid = new_terminal('for i in $(seq 1 30); do echo "line $i"; done; echo "DEPLOY: the key lives in vault/prod"; echo "line 31"; echo "line 32"')
screen_with(term, "line 32")

local first
t.test("add bookmarks text in a terminal with its line, context and place", function()
  first = call(b, "add", { block_id = tid, text = "DEPLOY: the key lives in vault/prod", note = "key", tags = "ops prod" })
  t.ok(first.id, "has an id")
  t.eq(first.line, 30)
  t.eq(first.context.before, { "line 28", "line 29", "line 30" })
  t.eq(first.context.after, { "line 31", "line 32" })
  t.eq(first.tags, { "ops", "prod" })
  t.eq(first.block_id, tid)
  t.ok(first.session_id and first.window_id, "session and window recorded")
  t.eq(first.source, "agent")
  t.eq(first.cwd, rex.args.root)
  t.eq(first.agent, nil, "a plain shell has no agent")
  local screen = screen_with(b, "DEPLOY: the key lives in vault/prod")
  t.contains(screen, "#ops #prod key")
  t.contains(screen, "● terminal")
end)

local second
t.test("add without text bookmarks the bottom of the screen", function()
  second = call(b, "add", { block_id = tid, lines = 2 })
  t.eq(second.text, "line 31\nline 32")
  t.eq(second.source, "screen")
  t.eq(second.line, 31)
  screen_with(b, "line 31")
end)

t.test("add refuses a block that is not a terminal, and an unknown block", function()
  t.raises(function() call(b, "add", { block_id = bid }) end, "is not a terminal")
  t.raises(function() call(b, "add", { block_id = "block:01a2a0fe-0000-7000-8000-000000000000" }) end, "in any session")
end)

t.test("the file holds both bookmarks, one JSON line each", function()
  local list = S.load()
  t.eq(#list, 2)
  t.eq(list[1].id, first.id)
end)

t.test("list filters by words and tags; set_filter filters the screen", function()
  t.eq(call(b, "list").count, 2)
  local r = call(b, "list", { query = "tag:ops" })
  t.eq({ r.count, r.bookmarks[1].id }, { 1, first.id })
  t.eq(call(b, "list", { query = "nothing-matches" }).count, 0)
  t.eq(call(b, "set_filter", { query = "vault" }), { query = "vault", count = 1 })
  local screen = screen_with(b, "1 of 2")
  t.contains(screen, "/vault")
  t.not_contains(screen, "line 31")
  key(b, "escape")
  screen_with(b, "line 31")
end)

t.test("keys move the cursor and open the saved text with its context", function()
  key(b, "g", "j")
  screen_with(b, "#" .. first.id)
  key(b, "space")
  local screen = screen_with(b, "saved text")
  t.contains(screen, "Bookmark  #" .. first.id)
  t.contains(screen, "line 30")
  t.contains(screen, "DEPLOY: the key lives in vault/prod")
  t.contains(screen, "esc back")
  key(b, "escape")
  screen_with(b, "enter jump")
end)

t.test("edit changes the note and tags; e and t prompt for them", function()
  local r = call(b, "edit", { id = first.id, note = "where the key is", tags = { "secrets" } })
  t.eq({ r.note, r.tags }, { "where the key is", { "secrets" } })
  screen_with(b, "#secrets where the key is")
  key(b, "e")
  screen_with(b, "Note")
  b:input{ parts = { { key = "ctrl+u" }, { text = "rotate yearly" }, { key = "enter" } } }
  screen_with(b, "rotate yearly")
  key(b, "t")
  screen_with(b, "Tags")
  b:input{ parts = { { key = "ctrl+u" }, { text = "ops vault" }, { key = "enter" } } }
  screen_with(b, "#ops #vault")
  t.eq(call(b, "get", { id = first.id }).tags, { "ops", "vault" })
end)

t.test("jump to an open pane focuses it and sends jumped", function()
  local r = call(b, "jump", { id = first.id })
  t.eq(r.mode, "pane")
  t.eq(r.block_id, tid)
  t.eq(r.line, 30)
  local ev = rex.wait(CREATOR .. ".jumped", { block_id = bid }, 5)
  t.ok(ev, "jumped event")
  t.eq(ev.payload, { id = first.id, mode = "pane" })
  screen_with(b, "Jumped to the pane")
end)

-- A Claude bookmark whose pane is gone, with its transcript on disk. The
-- resume command is a harmless stand-in for claude --resume.
local gone = {
  id = "c1aude0001", created_at = os.time() - 3600,
  text = "Found it. The session cookie is checked before it is refreshed, so an",
  agent = "claude", agent_session = CLAUDE_ID,
  resume = { "sh", "-c", "echo RESUMED " .. CLAUDE_ID .. "; exec sleep 600" },
  transcript = F .. "/claude/projects/-work-app/" .. CLAUDE_ID .. ".jsonl", message_id = "a-3",
  block_id = "block:01a2a0fe-0000-7000-8000-000000000001", session_id = rex.session_id,
  session_label = "work", cwd = "/tmp", repo = "/work/app", tags = { "auth" },
}
local lost = {
  id = "105t000001", created_at = os.time() - 7200, text = "output nobody kept",
  block_id = "block:01a2a0fe-0000-7000-8000-000000000002", session_id = "session:01a2a0fe-0000-7000-8000-000000000003", tags = {},
}

t.test("another writer's bookmarks show up without a reload", function()
  S.append(gone)
  S.append(lost)
  screen_with(b, "output nobody kept", 5)
  t.eq(call(b, "list").count, 4)
end)

t.test("get returns the transcript context of an agent bookmark", function()
  local r = call(b, "get", { id = gone.id })
  t.eq(#r.transcript_context, 5)
  t.ok(r.transcript_context[3].current, "the bookmarked message is in the middle")
end)

t.test("jump to a closed pane resumes the agent beside its transcript context", function()
  local r = call(b, "jump", { id = "c1aude" })
  t.eq(r.mode, "resumed")
  t.eq(r.session_id, rex.session_id)
  windows[#windows + 1] = r.window_id
  local resumed = rex.block(r.block_id)
  resumed:resize{ columns = 60, rows = 6 }
  screen_with(resumed, "RESUMED " .. CLAUDE_ID)
  t.ok(r.context_block_id, "a bookmarks pane opens beside it")
  local ctxb = rex.block(r.context_block_id)
  ctxb:resize{ columns = 70, rows = 20 }
  local screen = screen_with(ctxb, "from the transcript")
  t.contains(screen, "▶ claude")
  t.contains(screen, "Let me look at the auth middleware first.")
  screen = screen_with(b, "resumed in a new tab")
  t.contains(screen, "from the transcript")
  key(b, "escape")
  -- Keys arrive on their own; wait for the list, so the escape can't land
  -- after the next test's jump.
  screen_with(b, "space view")
end)

t.test("jump to a bookmark whose session is gone shows the saved text", function()
  local r = call(b, "jump", { id = lost.id })
  t.eq(r.mode, "gone")
  local screen = screen_with(b, "The session is gone")
  t.contains(screen, "output nobody kept")
  key(b, "escape")
end)

t.test("remove deletes by id; d deletes after a y", function()
  t.eq(call(b, "remove", { id = lost.id }).id, lost.id)
  t.raises(function() call(b, "remove", { id = lost.id }) end, "no bookmark has id")
  t.eq(call(b, "list").count, 3)
  key(b, "g")
  key(b, "d")
  screen_with(b, "Type y")
  b:input{ parts = { { text = "y" }, { key = "enter" } } }
  screen_with(b, "Deleted #")
  t.eq(call(b, "list").count, 2)
  t.eq(#S.load(), 2, "the file was rewritten")
end)

t.test("a mouse selection is remembered, and the bookmark action saves it", function()
  -- Select "DEPLOY: ..." with the mouse, as a person would (shift+drag works
  -- the same in programs that take the mouse).
  local rows = require("widgets.bookmarks.model").lines(term:format{ area = { from = { tag = "active", x = 0, y = 0 } } }.content)
  local row
  for i, l in ipairs(rows) do if l:find("DEPLOY:", 1, true) then row = i - 1 end end
  t.ok(row, "the text is on the live screen")
  local function mouse(payload)
    assert(rex.call("block.event", { session_id = rex.session_id, block_id = tid, event = { type = "mouse", payload = payload } }))
  end
  mouse{ action = "press", button = "left", x = 0, y = row, mods = "shift", buttons = { left = true } }
  mouse{ action = "motion", x = 34, y = row, mods = "shift", buttons = { left = true } }
  mouse{ action = "release", button = "left", x = 34, y = row, mods = "shift" }
  local text
  for _ = 1, 40 do
    text = S.last_selection(tid, os.time(), 600)
    if text then break end
    rex.sleep(0.05)
  end
  t.eq(text, "DEPLOY: the key lives in vault/prod")
  -- The action asks for a note; passing note skips the question.
  local before = call(b, "list").count
  local r = assert(rex.call("client.action", { session_id = rex.session_id, block_id = tid, action = "bookmark", args = { note = "from the key" } }))
  t.eq(call(b, "list").count, before + 1)
  local bm = call(b, "list", { query = "from the key" }).bookmarks[1]
  t.eq({ bm.text, bm.source, bm.line }, { "DEPLOY: the key lives in vault/prod", "selection", 30 })
  t.eq(S.last_selection(tid, os.time(), 600), nil, "the selection is used once")
  t.ok(r, "the action answered")
end)

t.test("remove keeps a bookmark another writer added since the pane loaded", function()
  -- The pane has the list cached; a writer appends behind its back, then the
  -- pane removes something. The append must survive.
  local base = call(b, "list").count
  local victim = call(b, "add", { block_id = tid, text = "line 5" })
  local other = { id = "0the7w71te7", created_at = os.time(), text = "added by another writer", tags = {} }
  S.append(other)
  call(b, "remove", { id = victim.id })
  local ids = {}
  for _, x in ipairs(S.load()) do ids[x.id] = true end
  t.ok(ids[other.id], "the concurrent append is still in the file")
  t.ok(not ids[victim.id], "the removed bookmark is gone")
  t.eq(call(b, "list").count, base + 1)
  call(b, "remove", { id = other.id })
end)

t.test("a write waits for another writer's lock", function()
  local lock = S.path() .. ".lock"
  assert(rex.exec{ "mkdir", lock }.code == 0)
  local f = assert(io.open(lock .. "/at", "w")) f:write(tostring(os.time())) f:close()
  -- Release it a moment from now, from another process.
  local h = rex.exec.start{ "sh", "-c", 'sleep 0.6; rm -rf "$1"', "sh", lock }
  local bm = call(b, "add", { block_id = tid, text = "line 6", note = "after the lock" })
  h:wait()
  t.eq(io.open(lock .. "/at", "r"), nil, "the lock is released")
  t.eq(call(b, "get", { id = bm.id }).note, "after the lock")
  call(b, "remove", { id = bm.id })
end)

t.test("a lock left without its time (a writer died after mkdir) goes stale too", function()
  local lock = S.path() .. ".lock"
  assert(rex.exec{ "mkdir", lock }.code == 0)
  assert(rex.exec{ "touch", "-d", "@" .. tostring(os.time() - 60), lock }.code == 0)
  local bm = call(b, "add", { block_id = tid, text = "line 6", note = "after a dead lock" })
  t.eq(call(b, "get", { id = bm.id }).note, "after a dead lock")
  call(b, "remove", { id = bm.id })
end)

t.test("the pane notices an edit that keeps the file's size", function()
  local bm = call(b, "add", { block_id = tid, text = "line 7", note = "aaaa" })
  screen_with(b, "aaaa")
  local before = S.signature()
  local r, err = S.update(function(list)
    for _, x in ipairs(list) do if x.id == bm.id then x.note = "bbbb" return x end end
  end)
  t.eq({ r and r.note, err }, { "bbbb", nil })
  t.ok(S.signature() ~= before, "the signature changed")
  screen_with(b, "bbbb", 5)
  call(b, "remove", { id = bm.id })
end)

t.test("#N names the Nth bookmark of the last list; numbers are ids", function()
  local r = call(b, "list", { query = "tag:auth" })
  t.eq(r.count, 1)
  t.eq(call(b, "get", { id = "#1" }).id, gone.id, "#1 is the first of the filtered list")
  t.raises(function() call(b, "get", { id = "#2" }) end, "the last list has 1 bookmarks")
  call(b, "list")
  t.eq(call(b, "get", { id = "#1" }).id, call(b, "list").bookmarks[1].id)
  t.raises(function() call(b, "get", { id = "1" }) end, "no bookmark has id \"1\"")
end)

t.test("a blank screen with nothing selected is refused", function()
  local _, blank = new_terminal("printf '\\033[H\\033[2J'")
  rex.sleep(0.3)
  t.raises(function() call(b, "add", { block_id = blank }) end, "nothing to bookmark")
end)

t.test("a session ID without a transcript resumes without the context pane", function()
  S.append{ id = "n0tran5c71pt", created_at = os.time(), text = "no transcript", agent = "claude",
    agent_session = CLAUDE_ID, resume = { "sh", "-c", "echo RESUMED-BARE; exec sleep 600" },
    block_id = "block:01a2a0fe-0000-7000-8000-000000000009", session_id = rex.session_id, cwd = "/tmp", tags = {} }
  local r = call(b, "jump", { id = "n0tran5c71pt" })
  t.eq(r.mode, "resumed")
  windows[#windows + 1] = r.window_id
  t.eq(r.context_block_id, nil, "no context pane")
  local resumed = rex.block(r.block_id)
  resumed:resize{ columns = 60, rows = 6 }
  screen_with(resumed, "RESUMED-BARE")
  key(b, "escape")
  call(b, "remove", { id = "n0tran5c71pt" })
end)

t.test("a pane opened in context view shows one bookmark", function()
  local c = new_bookmarks({ view = "context", id = gone.id }, 70, 20)
  local screen = screen_with(c, "from the transcript")
  t.contains(screen, "Bookmark  #" .. gone.id)
end)

t.test("show opens a bookmark and goes back to the list", function()
  t.eq(call(b, "show", { id = gone.id }), { view = "detail", id = gone.id })
  screen_with(b, "Bookmark  #" .. gone.id)
  t.eq(call(b, "show"), { view = "list" })
  screen_with(b, "enter jump")
end)

-- scripts/test.sh points AGENTWIDGETS_AGENTSVIEW_URL at a closed port, so no
-- agentsview answers and nothing is opened.
t.test("without agentsview, o says it isn't running and has no hint", function()
  local url = os.getenv("AGENTWIDGETS_AGENTSVIEW_URL")
  t.eq(url, "http://127.0.0.1:9", "run through scripts/test.sh")
  t.raises(function() call(b, "open_agentsview", { id = gone.id }) end, "agentsview isn't running at " .. url)
  t.eq(call(b, "show", { id = gone.id }).view, "detail")
  local screen = screen_with(b, "Bookmark  #" .. gone.id)
  t.not_contains(screen, "agentsview", "no o hint while agentsview is down")
  key(b, "o")
  screen_with(b, "agentsview isn't running at " .. url)
  call(b, "show")
end)

-- AGENTWIDGETS_BARE_PATH=1 scripts/test.sh gives the server the bare PATH of
-- a Rex systemd service (no curl, setsid, sh or git on it): the plugin must
-- still find them, by absolute path, for open_agentsview's argv.
t.test("open_agentsview's programs are found by absolute path, and none is reported missing", function()
  local r = call(b, "list")
  for _, name in ipairs({ "curl", "setsid" }) do
    t.eq(type(r.programs[name]), "string", name .. " found")
    t.eq(r.programs[name]:sub(1, 1), "/", name .. " by absolute path")
    t.eq(r.programs[name]:match("[^/]+$"), name)
  end
  -- xdg-open is only a problem while agentsview answers (it never does here).
  t.eq(r.problems, {})
  t.not_contains(b:format{}.content, "isn't on the Rex server's PATH")
end)

t.test("open_agentsview refuses a bookmark that isn't from Claude Code", function()
  S.append{ id = "c0dex0000", created_at = os.time(), text = "codex said", agent = "codex",
    agent_session = "019a2f7e-5b1c-7d3e-9f40-6a8b2c1d0e57", tags = {} }
  t.raises(function() call(b, "open_agentsview", { id = "c0dex0000" }) end, "Claude Code bookmarks only")
  S.append{ id = "badc1a0de", created_at = os.time(), text = "bad id", agent = "claude",
    agent_session = "../../api/v1/config", tags = {} }
  t.raises(function() call(b, "open_agentsview", { id = "badc1a0de" }) end, "refusing the session id")
  call(b, "remove", { id = "c0dex0000" })
  call(b, "remove", { id = "badc1a0de" })
end)

for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end

t.test("every window the test opened is closed", function()
  local view = assert(rex.call("session.view", { session_id = rex.session_id }))
  local left = {}
  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, blk in ipairs(layer.blocks or {}) do
        if blk.flavor == FLAVOR then left[#left + 1] = blk.block_id end
      end
    end
  end
  t.eq(left, {})
end)

return t.finish()
