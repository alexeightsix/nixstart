-- Integration tests: create real Orbs GC boards on a Rex server, with a fake `orbs`, and
-- check the screen, the methods, the keys and the events.
--   rex do -s SESSION widgets/orbsgc/tests/block_test.lua root="$PWD"
-- scripts/test.sh runs this against a throwaway server.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local FLAVOR = "com.agentwidgets.orbsgc.orbsgc"
local CREATOR = "com.agentwidgets.orbsgc"
local FAKE = rex.args.root .. "/widgets/orbsgc/tests/fixtures/fake-orbs"
local DIR = (os.getenv("TMPDIR") or "/tmp") .. "/orbsgc-fake"

local function write(path, text)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

local function setup(json)
  rex.exec({ "mkdir", "-p", DIR })
  os.remove(DIR .. "/fail")
  os.remove(DIR .. "/calls.log")
  write(DIR .. "/orbs.json", json)
end

local ORBS = [==[[
 {"name":"orb-b","state":"running","priority":"normal","gc_left":0},
 {"name":"orb-late","state":"running","priority":"normal","gc_left":3000},
 {"name":"orb-soon","state":"running","priority":"high","gc_left":45},
 {"name":"orb-a","state":"stopped","priority":"low","gc_left":0}
]]==]

local function new_board(options)
  options = options or {}
  options.orbs = FAKE
  options.poll = options.poll or 1
  local w, err = rex.session.new_window{
    focus = false,
    layout = rex.layout.block{ flavor = FLAVOR, options = options },
  }
  assert(w, err)
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = 60, rows = 12 }
  return b, w.window_id
end

local function screen_with(b, text, timeout)
  local deadline = os.time() + (timeout or 5)
  local content
  repeat
    content = b:format{}.content
    if content:find(text, 1, true) then return content end
    rex.sleep(0.05)
  until os.time() > deadline
  error("screen never showed " .. string.format("%q", text) .. ":\n" .. content, 2)
end

local function call(b, method, args)
  local r, err = b:call(method, args or {})
  if r == nil and err then error(err, 2) end
  return r
end

local function eventually(b, ok, timeout)
  local deadline = os.time() + (timeout or 5)
  local s
  repeat
    s = call(b, "get")
    if ok(s) then return s end
    rex.sleep(0.1)
  until os.time() > deadline
  return s
end

local function key(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

local function calls()
  local f = io.open(DIR .. "/calls.log", "r")
  if not f then return "" end
  local text = f:read("*a")
  f:close()
  return text
end

print("orbsgc block")

t.test("the creator is listed with a description that says when to use it", function()
  local found
  for _, c in ipairs(rex.call("block_creator.list", {}).creators or {}) do
    if c.name == CREATOR then found = c end
  end
  t.ok(found, "creator " .. CREATOR .. " is not listed")
  t.contains(found.description or found.flavors[1].description, "Use it to")
end)

t.test("it shows the orbs, marked ones first, with their countdown", function()
  setup(ORBS)
  local b, win = new_board()
  local screen = screen_with(b, "orb-soon")
  t.contains(screen, "Orbs GC")
  t.contains(screen, "4 orbs, 2 marked")
  t.ok(screen:find("orb-soon", 1, true) < screen:find("orb-late", 1, true), "nearest deadline first")
  t.ok(screen:find("orb-late", 1, true) < screen:find("orb-a", 1, true), "marked before kept")
  t.contains(screen, "kept")
  t.contains(screen, "keep")
  rex.session.close_window{ window_id = win }
end)

t.test("get returns counts, orbs and a counting-down gc_left", function()
  setup(ORBS)
  local b, win = new_board()
  local s = eventually(b, function(s) return #s.orbs == 4 end)
  t.eq(s.counts.total, 4)
  t.eq(s.counts.marked, 2)
  t.eq(s.orbs[1].name, "orb-soon")
  t.eq(s.orbs[1].urgency, "soon") -- 45 s is within the first minute
  rex.session.close_window{ window_id = win }
end)

t.test("it follows the daemon: a new orb and a changed mark show up", function()
  setup(ORBS)
  local b, win = new_board()
  screen_with(b, "orb-soon")
  setup([==[[{"name":"orb-fresh","state":"running","priority":"normal","gc_left":600}]]==])
  screen_with(b, "orb-fresh", 8)
  local s = call(b, "get")
  t.eq(s.counts.total, 1)
  rex.session.close_window{ window_id = win }
end)

t.test("keep takes the mark away through the orbs API", function()
  setup(ORBS)
  local b, win = new_board()
  screen_with(b, "orb-soon")
  local r = call(b, "keep", { name = "soon" })
  t.eq(r, { name = "orb-soon", marked = false })
  t.contains(calls(), "DELETE /v1/orbs/orb-soon/gc")
  rex.session.close_window{ window_id = win }
end)

t.test("mark sends the length, and checks it", function()
  setup(ORBS)
  local b, win = new_board()
  screen_with(b, "orb-soon")
  local r = call(b, "mark", { name = "orb-a", ["in"] = "30m" })
  t.eq(r.name, "orb-a")
  t.eq(r["in"], "30m")
  t.contains(calls(), 'POST /v1/orbs/orb-a/gc {"in":"30m"}')
  local ok, err = b:call("mark", { name = "orb-a", ["in"] = "later" })
  t.eq(ok, nil)
  t.contains(tostring(err), "not a duration")
  local ok2, err2 = b:call("keep", { name = "nope" })
  t.eq(ok2, nil)
  t.contains(tostring(err2), "no orb is called")
  rex.session.close_window{ window_id = win }
end)

t.test("keys: j moves, p keeps the selected orb", function()
  setup(ORBS)
  local b, win = new_board()
  screen_with(b, "orb-soon")
  key(b, "j") -- orb-late
  key(b, "p")
  local deadline = os.time() + 5
  while not calls():find("orb-late", 1, true) and os.time() < deadline do rex.sleep(0.05) end
  t.contains(calls(), "DELETE /v1/orbs/orb-late/gc")
  rex.session.close_window{ window_id = win }
end)

t.test("changed fires when the list changes", function()
  setup(ORBS)
  local b, win = new_board()
  screen_with(b, "orb-soon")
  -- Events are queued for the script: change the list, then wait.
  setup([==[[{"name":"orb-x","state":"running","priority":"normal","gc_left":0}]]==])
  local ev = rex.wait("block_event", function(e)
    return e.block_id == b.id and e.creator_name == CREATOR and e.name == "changed"
      and e.payload and e.payload.total == 1 -- earlier events are from the first look
  end, 8)
  t.ok(ev, "changed arrived")
  t.eq(ev.payload, { total = 1, marked = 0 })
  rex.session.close_window{ window_id = win }
end)

t.test("an unreachable daemon shows an error, and recovers", function()
  setup(ORBS)
  write(DIR .. "/fail", "")
  local b, win = new_board()
  local screen = screen_with(b, "the daemon is not running")
  t.contains(screen, "can't read the orbs")
  t.eq(call(b, "get").error ~= nil, true)
  os.remove(DIR .. "/fail")
  screen_with(b, "orb-soon", 8)
  t.eq(call(b, "get").error, nil)
  rex.session.close_window{ window_id = win }
end)

t.test("a missing orbs program is explained", function()
  setup(ORBS)
  local w = assert(rex.session.new_window{
    focus = false,
    layout = rex.layout.block{ flavor = FLAVOR, options = { orbs = "/no/such/orbs", poll = 1 } },
  })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = 60, rows = 12 }
  screen_with(b, "can't read the orbs")
  t.ok(call(b, "get").error, "get carries the error")
  rex.session.close_window{ window_id = w.window_id }
end)

t.test("an empty list says so", function()
  setup("[]")
  local b, win = new_board()
  screen_with(b, "No orbs.")
  t.contains(b:format{}.content, "0 orbs, 0 marked")
  rex.session.close_window{ window_id = win }
end)

return t.finish()
