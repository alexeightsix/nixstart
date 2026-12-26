-- Integration tests: create real WTF blocks on a Rex server, with a copy of
-- the made-up fixture cache and tests/fake-gather.sh in place of the real
-- gatherer, so nothing touches Linear, GitHub or Fathom.
--   rex do -s SESSION widgets/wtf/tests/block_test.lua root="$PWD"
-- scripts/test.sh runs this against a throwaway server.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local FLAVOR = "com.agentwidgets.wtf.wtf"
local CREATOR = "com.agentwidgets.wtf"
local WDIR = rex.args.root .. "/widgets/wtf"
local FAKE = WDIR .. "/tests/fake-gather.sh"

local function sh(cmd)
  local r = rex.exec({ "sh", "-c", cmd })
  assert(r and r.code == 0, "command failed: " .. cmd .. "\n" .. tostring(r and r.stderr))
  return (r.stdout or ""):gsub("%s+$", "")
end

local TMP = sh("mktemp -d")
local function fresh_cache(name, with_fixture)
  local dir = TMP .. "/" .. name
  if with_fixture then sh("cp -r '" .. WDIR .. "/fixtures/cache' '" .. dir .. "'")
  else sh("mkdir -p '" .. dir .. "'") end
  return dir
end

local windows = {}
local function new_wtf(options, cols, rows)
  local w, err = rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } }
  assert(w, err)
  windows[#windows + 1] = w.window_id
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols or 120, rows = rows or 30 }
  return b
end

local function screen_with(b, text, timeout)
  local deadline = os.time() + (timeout or 4)
  local content
  repeat
    content = b:format{}.content
    if content:find(text, 1, true) then return content end
    rex.sleep(0.05)
  until os.time() > deadline
  error("screen never showed " .. string.format("%q", text) .. ":\n" .. content, 2)
end

local function screen_without(b, text, timeout)
  local deadline = os.time() + (timeout or 4)
  local content
  repeat
    content = b:format{}.content
    if not content:find(text, 1, true) then return content end
    rex.sleep(0.05)
  until os.time() > deadline
  error("screen kept showing " .. string.format("%q", text) .. ":\n" .. content, 2)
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

-- Wait for this block's event `name`; with ticket, only one about that ticket.
local function wait_event(b, name, ticket, timeout)
  local seen = {}
  local ev = rex.wait("block_event", function(e)
    if e.block_id ~= b.id or e.creator_name ~= CREATOR then return false end
    seen[#seen + 1] = e.name .. " " .. rex.json.encode(e.payload or {})
    return e.name == name and (ticket == nil or (e.payload and e.payload.ticket == ticket))
  end, timeout or 8)
  if not ev then
    print("        (events seen: " .. table.concat(seen, "; ") .. ")")
    if DUMP then print(sh("cd '" .. DUMP .. "' && ls -la status ACME-151 2>&1; cat status/* logs/* 2>&1 | head -c 1500")) end
  end
  return ev
end

print("wtf block")

t.test("block type is registered with its methods and events", function()
  local types = assert(rex.call("block_creator.list", { session_id = rex.session_id }))
  local found
  for _, c in ipairs(types.creators or {}) do
    if c.name == CREATOR then found = c end
  end
  t.ok(found, "creator " .. CREATOR .. " is listed")
  for _, m in ipairs({ "get", "select", "context", "refresh", "set_filter", "show" }) do
    t.ok(found.api.methods[m], "method " .. m)
  end
  for _, e in ipairs({ "selected", "gathered", "listed" }) do
    t.ok(found.api.events[e], "event " .. e)
  end
end)

local dir = fresh_cache("main", true)
DUMP = dir
local b = new_wtf{ cache = dir, gatherer = FAKE, autostart = false }

t.test("opens on the cached ticket list and the overview", function()
  local s = screen_with(b, "Tickets 9/12 · open")
  t.contains(s, "ACME-142")
  t.contains(s, "Recent Linear activity")
  t.contains(s, "Rate limiter middleware")
  t.contains(s, "enter open")
end)

t.test("get reports the list, scope, cache folder and connectors", function()
  local g = call(b, "get")
  t.eq({ g.total, g.visible, g.scope, g.dir, g.tab }, { 12, 9, "open", dir, "overview" })
  t.eq(g.tickets[1].identifier, "ACME-142")
  t.eq(g.tickets[1].cached, true)
  t.eq(g.tickets[2].cached, false)
  t.eq(g.connectors.Linear.status, "connected")
  t.eq(#g.problems, 0, "setsid and sh are installed, and a custom gatherer needs nothing else")
end)

-- With AGENTWIDGETS_BARE_PATH=1 the server's PATH has none of these: the tool
-- check must still find them by absolute path (a `command -v` in sh found
-- nothing there, and reported nothing missing because sh itself was missing).
t.test("the tool check finds setsid, sh, claude, jq and gh by absolute path", function()
  local g = call(b, "get")
  for _, name in ipairs({ "setsid", "sh", "claude", "jq", "gh" }) do
    local p = g.programs[name]
    if p or name == "setsid" or name == "sh" then
      t.eq(type(p), "string", name .. " found")
      t.eq(p:sub(1, 1), "/", name .. " by absolute path")
      t.eq(p:match("[^/]+$"), name)
    else
      print("        (" .. name .. " isn't installed here)")
    end
  end
end)

t.test("set_filter changes the scope and search", function()
  t.eq(call(b, "set_filter", { scope = "all" }).visible, 12)
  t.eq(call(b, "set_filter", { query = "checkout" }).visible, 5)
  screen_with(b, "/checkout")
  t.eq(call(b, "set_filter", { scope = "mine", query = "" }).visible, 2)
  local ok, err = b:call("set_filter", { scope = "theirs" })
  t.ok(not ok and tostring(err):find("open, mine or all"), "bad scope is refused")
  call(b, "set_filter", { scope = "open" })
end)

t.test("f cycles the scope and / searches", function()
  key(b, "f")
  screen_with(b, "· mine")
  key(b, "f")
  screen_with(b, "12/12 · all")
  b:input{ parts = { { key = "/" }, { text = "retry" }, { key = "enter" } } }
  screen_with(b, "1/12 · all /retry")
  key(b, "escape")
  screen_with(b, "12/12 · all")
  key(b, "f")
  screen_with(b, "9/12 · open")
end)

t.test("selecting a cached ticket shows its brief at once", function()
  local r = call(b, "select", { ticket = "acme-142" })
  t.eq({ r.ticket, r.cached, r.gathering }, { "ACME-142", true, false })
  local s = screen_with(b, "What it is")
  t.contains(s, "In Review")
  t.contains(s, "cached")
  t.contains(s, "▸")
end)

t.test("number keys and tab switch the detail tabs", function()
  key(b, "2")
  screen_with(b, "Status: In Review (started)")
  key(b, "3")
  screen_with(b, "#88 OPEN")
  key(b, "4")
  screen_with(b, "04:12 Jordan Lee")
  key(b, "tab")
  screen_with(b, "Recent pull requests")
  key(b, "tab")
  screen_with(b, "What it is")
end)

t.test("J and K scroll the detail", function()
  call(b, "show", { tab = "ticket" })
  screen_with(b, "Status: In Review")
  key(b, "shift+j", "shift+j", "shift+j", "shift+j")
  screen_without(b, "Status: In Review")
  key(b, "shift+k", "shift+k", "shift+k", "shift+k")
  screen_with(b, "Status: In Review")
end)

t.test("an uncached ticket is gathered in the background", function()
  local t0 = os.time()
  local r = call(b, "select", { ticket = "ACME-151" })
  t.eq({ r.ticket, r.cached, r.gathering }, { "ACME-151", false, true })
  t.ok(os.time() - t0 <= 1, "select returns without waiting for the gatherer")
  screen_with(b, "gathering")
  screen_with(b, "linear…")
  t.eq(call(b, "get").jobs[1].job, "ticket-ACME-151", "the job shows in get")
  local ev = wait_event(b, "gathered", "ACME-151")
  t.ok(ev and ev.payload.ok == true and ev.payload.ticket == "ACME-151", "gathered arrived with ok")
  screen_with(b, "What it is")
  screen_with(b, "cached ")
end)

t.test("re-selecting reuses the cache instead of gathering again", function()
  call(b, "select", { ticket = "ACME-142" })
  local r = call(b, "select", { ticket = "ACME-151" })
  t.eq({ r.cached, r.gathering }, { true, false })
  t.eq(#call(b, "get").jobs, 0)
end)

t.test("context returns the cached brief and links", function()
  local c = call(b, "context", { ticket = "ACME-151" })
  t.eq(c.cached, true)
  t.contains(c.brief, "## What it is")
  t.eq(c.links.prs[1].url, "https://github.com/acme/shop/pull/88")
  t.eq(#c.links.meetings, 2)
  t.eq(c.dir, dir .. "/ACME-151")
  t.eq(call(b, "context", {}).ticket, "ACME-151", "defaults to the selected ticket")
  local none = call(b, "context", { ticket = "ACME-7" })
  t.eq({ none.cached, none.brief }, { false, nil })
end)

t.test("a failed gather shows the error and reports ok = false", function()
  call(b, "select", { ticket = "ACME-999" })
  local ev = wait_event(b, "gathered", "ACME-999")
  t.ok(ev and ev.payload.ok == false, "gathered with ok = false")
  screen_with(b, "Linear didn't return ACME-999")
end)

t.test("refresh re-gathers a ticket, or the list", function()
  call(b, "select", { ticket = "ACME-142" })
  local r = call(b, "refresh", { ticket = "ACME-142" })
  t.eq(r.gathering, true)
  local ok, err = b:call("refresh", { ticket = "ACME-142" })
  t.ok(not ok and tostring(err):find("already running"), "a second refresh is refused while one runs")
  t.ok(wait_event(b, "gathered", "ACME-142"), "gathered")
  call(b, "refresh", {})
  local ev = wait_event(b, "listed")
  t.ok(ev and ev.payload.count == 12, "listed with the count")
end)

t.test("r refreshes the selected ticket from the keyboard", function()
  call(b, "select", { ticket = "ACME-142" })
  screen_with(b, "cached")
  key(b, "r")
  screen_with(b, "gathering")
  screen_with(b, "linear…")
  t.ok(wait_event(b, "gathered", "ACME-142"), "gathered")
end)

local function spawns(name)
  local n = 0
  local f = io.open(dir .. "/spawns.log")
  if not f then return 0 end
  for line in f:lines() do if line == name then n = n + 1 end end
  f:close()
  return n
end

local function wait_idle(b, secs)
  for _ = 1, (secs or 10) * 10 do
    if #call(b, "get").jobs == 0 then return true end
    rex.sleep(0.1)
  end
  return false
end

t.test("a list refresh with a ticket running finishes both, then the overview", function()
  -- finished() starts the overview job and runs commands while the poll walks
  -- the jobs; that used to break the walk ("invalid key to 'next'").
  local overviews = spawns("overview")
  call(b, "refresh", { ticket = "ACME-151" })
  call(b, "refresh", {})
  -- Both end about the same time, in either order: collect until both came.
  local got = {}
  rex.wait("block_event", function(e)
    if e.block_id ~= b.id then return false end
    if e.name == "gathered" and e.payload.ticket == "ACME-151" then got.gathered = e.payload end
    if e.name == "listed" then got.listed = e.payload end
    return got.gathered ~= nil and got.listed ~= nil
  end, 10)
  t.ok(got.gathered and got.gathered.ok, "the ticket finished")
  t.ok(got.listed and got.listed.ok, "the list finished")
  t.ok(wait_idle(b, 10), "every job ended, the overview too")
  t.eq(spawns("overview"), overviews + 1, "the overview ran once after the list")
  call(b, "refresh", {})
  t.ok(wait_event(b, "listed"), "a second list refresh works too")
  t.ok(wait_idle(b, 10), "and ends")
end)

t.test("a refresh ignores the last run's finished status", function()
  call(b, "select", { ticket = "ACME-133" })            -- takes 3 seconds
  t.ok(wait_event(b, "gathered", "ACME-133", 10), "the first gather")
  call(b, "refresh", { ticket = "ACME-133" })
  rex.sleep(1.6)
  local jobs = call(b, "get").jobs
  t.eq(#jobs, 1, "still running: the old \"done\" status wasn't taken for this run")
  t.eq(jobs[1] and jobs[1].job, "ticket-ACME-133")
  t.ok(wait_event(b, "gathered", "ACME-133", 10), "the second gather")
end)

t.test("r pressed twice starts one gather", function()
  call(b, "select", { ticket = "ACME-142" })
  wait_idle(b)
  local before = spawns("ticket-ACME-142")
  key(b, "r", "r")
  t.ok(wait_event(b, "gathered", "ACME-142"), "gathered")
  rex.sleep(1.5)
  t.eq(spawns("ticket-ACME-142"), before + 1, "one spawn for two presses")
end)

t.test("an unreadable status file ends the job with an error", function()
  -- ACME-555: a valid "running" status, then a cut-short one, then it exits.
  call(b, "select", { ticket = "ACME-555" })
  local ev = wait_event(b, "gathered", "ACME-555", 8)
  t.ok(ev and ev.payload.ok == false, "gathered with ok = false")
  t.contains(ev and ev.payload.message or "", "status file can't be read")
  -- ACME-556: only ever an empty status: ends after start_timeout.
  local q = new_wtf{ cache = fresh_cache("timeout", true), gatherer = FAKE, autostart = false, start_timeout = 2 }
  call(q, "select", { ticket = "ACME-556" })
  ev = wait_event(q, "gathered", "ACME-556", 8)
  t.ok(ev and ev.payload.ok == false, "the empty status ended it")
  t.contains(ev and ev.payload.message or "", "status file can't be read")
  screen_with(q, "the gatherer's status")
end)

t.test("bad arguments fail clearly", function()
  local ok, err = b:call("select", { ticket = "nope" })
  t.ok(not ok and tostring(err):find("isn't a ticket ID"), "bad ID: " .. tostring(err))
  ok, err = b:call("show", { tab = "nope" })
  t.ok(not ok and tostring(err):find("tab must be"), "bad tab: " .. tostring(err))
end)

t.test("narrow blocks show the list and the detail in turn", function()
  local n = new_wtf({ cache = fresh_cache("narrow", true), gatherer = FAKE, autostart = false }, 70, 20)
  screen_with(n, "Tickets 9/12")
  local s = screen_with(n, "h/l")
  t.ok(not s:find("Recent Linear activity", 1, true), "the detail is hidden")
  key(n, "enter")
  screen_with(n, "What it is")
  key(n, "h")
  screen_with(n, "Tickets 9/12")
end)

t.test("an empty cache starts empty, and lists when autostart is on", function()
  local e = new_wtf({ cache = fresh_cache("empty", false), gatherer = FAKE, autostart = false })
  screen_with(e, "No tickets. Press R")
  screen_with(e, "No tickets yet.")
  local a = new_wtf({ cache = fresh_cache("auto", false), gatherer = FAKE })
  screen_with(a, "Fetching tickets from Linear")
  local ev = wait_event(a, "listed")
  t.ok(ev and ev.payload.count == 12, "the list arrived")
  screen_with(a, "Tickets 9/12")
  screen_with(a, "Rate limiter middleware", 6)
end)

t.test("the cache folder ignores itself in git and gets the config", function()
  local f = assert(io.open(dir .. "/.gitignore"))
  t.eq(f:read("*a"), "*\n")
  f:close()
  local r = new_wtf({ cache = fresh_cache("cfg", false), gatherer = FAKE, autostart = false,
    github = { repos = { "acme/shop" } }, models = { brief = "opus" }, fathom = false })
  -- create yields while it runs commands, so the screen can draw before the
  -- config is written: wait for the file.
  local cf
  for _ = 1, 100 do
    cf = io.open(TMP .. "/cfg/config.json")
    if cf then break end
    rex.sleep(0.05)
  end
  t.ok(cf, "config.json was written")
  local cfg = rex.json.decode(cf:read("*a"))
  cf:close()
  t.eq(cfg.github.repos, { "acme/shop" })
  t.eq(cfg.models.brief, "opus")
  t.eq(cfg.fathom, false)
end)

for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
sh("rm -rf '" .. TMP .. "'")
return t.finish()
