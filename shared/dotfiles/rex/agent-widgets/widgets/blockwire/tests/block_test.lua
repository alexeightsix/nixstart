-- Integration tests: real blockwire workspace and tree blocks on a Rex server,
-- against a THROWAWAY `blockwire serve` on a temp copy of tests/fixtures/hello.json
-- (never the editor at :7070).
--   rex do -s SESSION widgets/blockwire/tests/block_test.lua root="$PWD" [blockwire=/path/to/blockwire]
-- scripts/test.sh runs this against a throwaway Rex server; set BLOCKWIRE to the
-- blockwire binary, or have it on PATH. Without one, the live tests are skipped
-- (and say so); the offline ones still run.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local WORKSPACE = "com.agentwidgets.blockwire.workspace"
local TREE = "com.agentwidgets.blockwire.tree"
local CREATOR = "com.agentwidgets.blockwire"
local HERE = rex.args.root .. "/widgets/blockwire"

local windows = {}

local function sh(argv) return rex.exec(argv) end

local function open(flavor, options, cols, rows)
  local w, err = rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = flavor, options = options } }
  assert(w, err)
  windows[#windows + 1] = w.window_id
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols or 90, rows = rows or 20 }
  return b, w.window_id
end

local function close(window_id)
  rex.session.close_window{ window_id = window_id }
  for i, w in ipairs(windows) do if w == window_id then table.remove(windows, i) break end end
end

local function screen_with(b, text, timeout)
  local deadline = rex.time.now() + (timeout or 5)
  local content
  repeat
    content = b:format{}.content
    if content:find(text, 1, true) then return content end
    rex.sleep(0.05)
  until rex.time.now() > deadline
  error("screen never showed " .. string.format("%q", text) .. ":\n" .. content, 2)
end

local function until_true(fn, timeout, what)
  local deadline = rex.time.now() + (timeout or 5)
  repeat
    local v = fn()
    if v then return v end
    rex.sleep(0.05)
  until rex.time.now() > deadline
  error("timed out waiting for " .. what, 2)
end

local function key(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
  rex.sleep(0.25)
end

local function call(b, method, args)
  local r, err = b:call(method, args or {})
  if r == nil and err then error(err, 2) end
  return r
end

local function call_err(b, method, args)
  local r, err = b:call(method, args or {})
  t.eq(r, nil, method .. " should fail")
  return tostring(err)
end

local function hub_stats(b, editor)
  for _, h in ipairs(call(b, "get").plugin.hubs) do if h.editor == editor then return h end end
end

-- A free-ish port: unlikely to collide, and checked below.
local function port()
  local p = 20000 + math.floor((rex.time.now() * 1000) % 20000)
  for _ = 1, 20 do
    local r = sh({ "curl", "-s", "-m", "1", "-o", "/dev/null", "http://127.0.0.1:" .. p .. "/" })
    if r and r.code == 7 then return p end -- connection refused: free
    p = p + 1
  end
  error("no free port near " .. p)
end

local function find_blockwire()
  local b = rex.args.blockwire
  if type(b) == "string" and b ~= "" then return b end
  local r = sh({ "sh", "-c", "command -v blockwire" })
  if r and r.ok and r.stdout:match("%S") then return (r.stdout:gsub("%s+$", "")) end
  return nil
end

print("blockwire workspace block")

local P_DOWN = port()
local DOWN = "http://127.0.0.1:" .. P_DOWN

---------------------------------------------------------------------------
-- Offline: no editor needed
---------------------------------------------------------------------------

t.test("both block types are registered with the stable methods and events", function()
  local types = assert(rex.call("block_creator.list", { session_id = rex.session_id }))
  local seen = {}
  for _, c in ipairs(types.creators or {}) do
    if c.name == CREATOR then
      for _, f in ipairs(c.flavors or {}) do seen[f.name or f.flavor or ""] = f end
    end
  end
  local text = rex.json.encode(types)
  t.contains(text, WORKSPACE)
  t.contains(text, TREE)
  for _, m in ipairs({ "get", "select", "place", "refresh", "open", "start_agent", "stop_agent",
                       "mark_reviewed", "set_review_status" }) do
    t.contains(text, "\"" .. m .. "\"")
  end
  for _, e in ipairs({ "changed", "selected", "diagnostics", "opened", "review_changed" }) do
    t.contains(text, "\"" .. e .. "\"")
  end
end)

t.test("a non-loopback editor option is refused and never polled", function()
  local b = open(WORKSPACE, { editor = "http://example.com:7070" })
  screen_with(b, "editor must be a loopback http URL")
  t.eq(call(b, "get").status, "invalid")
  t.contains(call_err(b, "refresh"), "loopback")
end)

t.test("editor down: a clear message, and the global keys are inert", function()
  local b = open(WORKSPACE, { editor = DOWN })
  screen_with(b, "not reachable at " .. DOWN)
  screen_with(b, "start it")
  key(b, "j", "enter", "ctrl+r", "escape", "k")
  local g = call(b, "get")
  t.eq(g.status, "down")
  t.eq(g.mode, "routes")
  t.eq(g.loads, 0)
  screen_with(b, "not reachable")
  -- No project option: `s` explains instead of guessing a path.
  key(b, "s")
  screen_with(b, "no project option")
  t.eq(call(b, "get").confirm, nil)
end)

t.test("editor down on a narrow pane: the URL keeps its port, and curl is found by path", function()
  for _, base in ipairs({ DOWN, "http://localhost:" .. P_DOWN, "http://[::1]:" .. P_DOWN }) do
    local b, w = open(WORKSPACE, { editor = base .. "/" }, 44, 12)
    screen_with(b, base) -- on its own line, never cut to "http://127.0.0."
    local g = until_true(function() local g = call(b, "get"); return g.status == "down" and g end, 5, "down")
    t.eq(g.editor, base)
    t.eq(g.reason, nil)
    t.eq(g.curl:sub(1, 1), "/") -- an absolute path: the service PATH may lack curl
    t.eq(g.curl:match("[^/]+$"), "curl")
    close(w)
  end
end)

t.test("s shows the full start command (argv, quoted) and waits; esc cancels", function()
  local project = "/tmp/a dir; rm -rf ~/project.json"
  local b = open(WORKSPACE, { editor = DOWN, project = project })
  screen_with(b, "start it")
  key(b, "s")
  local want = "blockwire serve -project '" .. project .. "' -addr 127.0.0.1:" .. P_DOWN
  t.eq(call(b, "get").confirm, want)
  screen_with(b, "Start the editor in a new tab")
  screen_with(b, "in /tmp/a dir; rm -rf ~")
  key(b, "escape")
  t.eq(call(b, "get").confirm, nil)
  screen_with(b, "start it")
end)

t.test("a serve option that isn't a list of strings is refused on screen", function()
  local b = open(WORKSPACE, { editor = DOWN, project = "/tmp/p.json", serve = { "blockwire", 7 } })
  screen_with(b, "start it")
  key(b, "s")
  screen_with(b, "serve argument 2 is not a string")
  t.eq(call(b, "get").confirm, nil)
end)

t.test("methods that come later fail with a clear message", function()
  local b = open(WORKSPACE, { editor = DOWN })
  t.contains(call_err(b, "open", { what = "code" }), "M2")
  t.contains(call_err(b, "start_agent", { role = "builder" }), "M4")
  t.contains(call_err(b, "mark_reviewed", { block = "x" }), "author header")
  t.contains(call_err(b, "select", { block = "x" }), "isn't loaded")
end)

t.test("the tree pane shows the down state and points at the canvas", function()
  local b = open(TREE, { editor = DOWN }, 44, 12)
  screen_with(b, "not reachable")
  screen_with(b, "bw:canvas")
end)

---------------------------------------------------------------------------
-- Live: a throwaway blockwire serve
---------------------------------------------------------------------------

local BIN = find_blockwire()
if not BIN then
  print("  SKIP  live tests: no blockwire binary (set BLOCKWIRE=/path/to/blockwire)")
else
  local dir = assert(sh({ "mktemp", "-d", (os.getenv("TMPDIR") or "/tmp") .. "/bw-m1.XXXXXX" })).stdout:gsub("%s+$", "")
  local project = dir .. "/project.json"
  assert(sh({ "cp", HERE .. "/tests/fixtures/hello.json", project }).ok)
  local P = port()
  local EDITOR = "http://127.0.0.1:" .. P
  local P_DEV = port() + 50
  local serve = { BIN, "serve", "-project", "{project}", "-addr", "{addr}", "-no-dev", "-meili", "off",
                  "-dev-addr", "127.0.0.1:" .. P_DEV }

  local function mcp(tool, args)
    local body = rex.json.encode({ jsonrpc = "2.0", id = 1, method = "tools/call", params = { name = tool, arguments = args } })
    local r = sh({ "curl", "-s", "-m", "10", EDITOR .. "/mcp", "-H", "Content-Type: application/json", "-d", body })
    assert(r and r.ok, "mcp call failed")
    local res = rex.json.decode(r.stdout)
    assert(res.result and not res.result.isError, "mcp " .. tool .. ": " .. r.stdout)
  end

  local canvas, canvas_win, tree, tree_win, observer

  t.test("s then enter starts the editor in a bw:server tab, and the canvas goes live", function()
    canvas, canvas_win = open(WORKSPACE, { editor = EDITOR, project = project, serve = serve }, 100, 22)
    screen_with(canvas, "start it")
    key(canvas, "s")
    t.contains(call(canvas, "get").confirm, "-project " .. project)
    key(canvas, "enter")
    -- The tab is in this session, labelled bw:server. Ask the CLI: a long
    -- `rex do` script doesn't see blocks another process (the plugin) made.
    local blk = until_true(function()
      local r = sh({ rex.args.rex, "-S", "unix://" .. rex.args.sock, "block", "list", "-s", rex.session_id, "--json" })
      if not (r and r.ok) then return nil end
      local ok, list = pcall(rex.json.decode, r.stdout)
      if not ok then return nil end
      for _, b in ipairs(list.blocks or list) do
        if type(b) == "table" and b.label == "bw:server" then return b end
      end
    end, 5, "a bw:server tab")
    windows[#windows + 1] = blk.window_id
    t.ok(blk.window_id)
    screen_with(canvas, "GET", 30)
    local g = call(canvas, "get")
    t.eq(g.status, "live")
    t.eq(g.project, "hello")
    t.eq(g.routes, 7)
  end)

  t.test("the live stream connects (cc/events) next to the poll loop", function()
    until_true(function() return call(canvas, "get").streaming end, 10, "streaming")
    screen_with(canvas, "● live")
  end)

  t.test("Routes → Enter → pipeline; Esc goes back", function()
    -- Rows sort by path: "/" (Home) first.
    screen_with(canvas, "Serves either the guest splash page")
    key(canvas, "enter")
    screen_with(canvas, "hello › GET /")
    screen_with(canvas, "┌─ route")
    t.eq(call(canvas, "get").place.route, "homeRoute")
    key(canvas, "j")
    t.ok(call(canvas, "get").place.block ~= "homeRoute")
    key(canvas, "escape")
    screen_with(canvas, "hello › Routes")
  end)

  t.test("the tree follows the canvas, and Enter in the tree moves the canvas", function()
    tree, tree_win = open(TREE, { editor = EDITOR }, 50, 24)
    screen_with(tree, "Tree")
    call(canvas, "place", { route = "loginForm" })
    screen_with(canvas, "hello › GET /login")
    until_true(function() return call(tree, "get").row_id == "loginForm" end, 3, "the tree to light up loginForm")
    key(tree, "down", "enter")
    local g = call(canvas, "get")
    t.eq(g.place.route, "loginForm")
    t.eq(g.place.block, call(tree, "get").row_id)
    t.eq(hub_stats(canvas, EDITOR).loads, call(tree, "get").loads) -- one shared hub
  end)

  t.test("select and place check their arguments", function()
    local r = call(canvas, "select", { block = "loginFormOutput" })
    t.eq(r.route, "loginForm")
    t.contains(call_err(canvas, "select", { block = "nope" }), "no route or schedule contains")
    t.contains(call_err(canvas, "place", { route = "loginFormOutput" }), "no route")
    t.eq(call(canvas, "place").route, "loginForm")
  end)

  t.test("an edit on the server reaches the screen through the stream within 1 s", function()
    local before = hub_stats(canvas, EDITOR)
    key(canvas, "escape")
    mcp("update_block", { id = "homeRoute", description = "Edited by the M1 block test." })
    local t0 = rex.time.now()
    screen_with(canvas, "Edited by the M1 block test.", 3)
    local took = rex.time.now() - t0
    local after = hub_stats(canvas, EDITOR)
    t.ok(took < 1.0, string.format("took %.2f s", took))
    t.ok(after.pushes > before.pushes, "the change came as a push")
    t.ok(after.streaming, "still streaming")
  end)

  t.test("closing one of two panes keeps the other live", function()
    close(tree_win)
    rex.sleep(0.5)
    local h = hub_stats(canvas, EDITOR)
    t.eq(h.panes, 1)
    t.ok(h.streaming)
    mcp("update_block", { id = "homeRoute", description = "Second edit, tree closed." })
    screen_with(canvas, "Second edit, tree closed.", 3)
  end)

  t.test("closing the last pane stops polling and the stream", function()
    observer = open(WORKSPACE, { editor = DOWN }) -- stays open to read the plugin's stats
    close(canvas_win)
    local h = until_true(function()
      local s = hub_stats(observer, EDITOR)
      return s and s.panes == 0 and not s.stream_running and s
    end, 3, "the hub to go idle")
    local polls = h.polls
    rex.sleep(2.5)
    t.eq(hub_stats(observer, EDITOR).polls, polls, "no polls after close")
    local r = sh({ "pgrep", "-u", os.getenv("USER") or "vm", "-f", "curl.*127.0.0.1:" .. P .. "/api/cc/events" })
    t.eq(r and r.stdout or "", "", "no curl left on the stream")
  end)

  -- Stop the throwaway editor: close its tab, then make sure nothing of ours is left.
  for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
  windows = {}
  rex.sleep(0.5)
  local left = sh({ "pgrep", "-u", os.getenv("USER") or "vm", "-f", "serve -project " .. project })
  for pid in ((left and left.stdout) or ""):gmatch("%d+") do sh({ "kill", pid }) end
  sh({ "rm", "-rf", dir })
end

for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
return t.finish()
