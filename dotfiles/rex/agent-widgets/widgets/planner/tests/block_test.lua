-- Integration tests: create real planner blocks on a Rex server, drive them
-- through methods and keys, and check the file, the screen and events.
--   rex do -s SESSION widgets/planner/tests/block_test.lua root="$PWD"
-- scripts/test.sh runs this against a throwaway server.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local FLAVOR = "com.agentwidgets.planner.planner"
local CREATOR = "com.agentwidgets.planner"

local dir = rex.exec{ "mktemp", "-d" }.stdout:gsub("%s+$", "")
local PLAN = dir .. "/PROJECT.md"
local LOG = dir .. "/.project-log.jsonl"

local function write(path, s) local f = assert(io.open(path, "w")); f:write(s); f:close() end
local function read(path) local f = assert(io.open(path, "r")); local s = f:read("*a"); f:close(); return s end

write(PLAN, table.concat({
  "# Ship v1", "", "Notes that must survive.", "",
  "## Build", "- [x] Write the parser", "- [ ] Write tests", "",
  "## Release", "- [ ] Tag it", "",
}, "\n"))

local windows = {}
local function new_planner(options, cols)
  local w, err = rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } }
  assert(w, err)
  windows[#windows + 1] = w.window_id
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols or 96, rows = 16 }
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

local function file_has(text)
  local deadline = os.time() + 3
  repeat
    if read(PLAN):find(text, 1, true) then return end
    rex.sleep(0.05)
  until os.time() > deadline
  error("PROJECT.md never had " .. string.format("%q", text) .. ":\n" .. read(PLAN), 2)
end

print("planner block")

t.test("block type is registered with its methods and events", function()
  local types = assert(rex.call("block_creator.list", { session_id = rex.session_id }))
  local found
  for _, c in ipairs(types.creators or {}) do if c.name == CREATOR then found = c end end
  t.ok(found, "creator " .. CREATOR .. " is listed")
  for _, m in ipairs({ "get", "add", "check", "uncheck", "toggle", "set_status", "edit", "remove", "set_filter", "reload", "get_log", "resume" }) do
    t.ok(found.api.methods[m], "method " .. m)
  end
  t.ok(found.api.events.changed and found.api.events.completed and found.api.events.resumed, "events")
end)

local b = new_planner{ path = PLAN }

t.test("get reads the file: title, sections, items", function()
  local s = call(b, "get")
  t.eq({ s.path, s.title, s.done, s.total }, { PLAN, "Ship v1", 1, 3 })
  t.eq(s.sections, { "Build", "Release" })
  t.eq({ s.items[2].text, s.items[2].section, s.items[2].status, s.items[2].line }, { "Write tests", "Build", "todo", 7 })
end)

t.test("screen shows the title, sections, items, sessions panel and hints", function()
  local screen = screen_with(b, "Ship v1")
  t.contains(screen, "1/3")
  t.contains(screen, "Build")
  t.contains(screen, "[✓] done    Write the parser")
  t.contains(screen, "[ ] todo    Write tests")
  t.contains(screen, "SESSIONS")
  t.contains(screen, "No agent sessions yet.")
  t.contains(screen, "space done")
end)

t.test("methods write PROJECT.md and touch nothing else", function()
  local before = read(PLAN)
  call(b, "set_status", { text = "write tests", status = "doing" })
  file_has("- [~] Write tests")
  call(b, "check", { text = "tag" })
  file_has("- [x] Tag it")
  local after = read(PLAN)
  t.eq(after:gsub("%[~%] Write tests", "[ ] Write tests"):gsub("%[x%] Tag it", "[ ] Tag it"), before)
  screen_with(b, "[~] doing   Write tests")
end)

t.test("add, edit and remove write lines in the right section", function()
  local added = call(b, "add", { text = "Screenshots", section = "Build" })
  t.eq({ added[1].section, added[1].status }, { "Build", "todo" })
  file_has("- [~] Write tests\n- [ ] Screenshots\n")
  call(b, "add", { items = { "Announce", { text = "Blog post", status = "blocked" } }, section = "Later" })
  file_has("## Later\n\n- [ ] Announce\n- [!] Blog post\n")
  call(b, "edit", { text = "Screenshots", new_text = "PNG screenshots" })
  file_has("- [ ] PNG screenshots")
  call(b, "remove", { text = "Announce" })
  t.not_contains(read(PLAN), "Announce")
  t.contains(read(PLAN), "Notes that must survive.")
end)

t.test("bad references and statuses raise clear errors", function()
  t.raises(function() call(b, "check", { text = "nothing like this" }) end, "no item matches")
  t.raises(function() call(b, "set_status", { text = "tag", status = "later" }) end, "use one of")
  t.raises(function() call(b, "add", {}) end, "needs text or items")
end)

t.test("edits made on disk show up in the pane, with ids kept", function()
  local id = call(b, "get").items[1].id
  write(PLAN, read(PLAN):gsub("%- %[x%] Write the parser", "- [!] Write the parser (again)"))
  screen_with(b, "[!] blocked Write the parser (again)")
  local s = call(b, "get")
  t.eq({ s.items[1].id, s.items[1].status }, { id, "blocked" })
end)

t.test("the changed event reports file edits", function()
  write(PLAN, read(PLAN):gsub("%- %[!%] Write the parser %(again%)", "- [x] Write the parser"))
  local ev = rex.wait("block_event", function(e)
    return e.block_id == b.id and e.name == "changed" and e.payload.source == "file"
  end, 5)
  t.ok(ev, "changed with source=file arrived")
end)

t.test("keys: space checks, s cycles status, both written to the file", function()
  key(b, "g", "j", "space")   -- item 2: Write tests (doing) -> done
  file_has("- [x] Write tests")
  key(b, "s")                 -- done -> todo
  file_has("- [ ] Write tests")
  key(b, "s", "s")            -- todo -> doing -> blocked
  file_has("- [!] Write tests")
end)

t.test("a asks for text and inserts below the selected item", function()
  key(b, "g", "a")
  screen_with(b, "New task")
  b:input{ parts = { { text = "Fix the CI" }, { key = "enter" } } }
  file_has("- [x] Write the parser\n- [ ] Fix the CI\n")
end)

t.test("d deletes the selected task's line", function()
  key(b, "g", "j", "d")
  local deadline = os.time() + 3
  while read(PLAN):find("Fix the CI", 1, true) and os.time() <= deadline do rex.sleep(0.05) end
  t.not_contains(read(PLAN), "Fix the CI")
end)

t.test("checking the last open task emits completed", function()
  for _, it in ipairs(call(b, "get").items) do
    if not it.done and it.text ~= "PNG screenshots" then call(b, "check", { id = it.id }) end
  end
  call(b, "check", { text = "PNG" })
  local ev = rex.wait("block_event", function(e) return e.block_id == b.id and e.name == "completed" end, 5)
  t.ok(ev, "completed arrived")
  screen_with(b, "all done")
end)

local transcript = dir .. "/11111111-aaaa.jsonl" -- named like a real transcript: <session id>.jsonl
write(transcript, "{}\n")

t.test("the session log shows in the sidebar, newest first, and get_log returns it", function()
  local now = os.time()
  write(LOG,
    string.format('{"time":"x","ts":%d,"agent":"claude","session_id":"11111111-aaaa","session_name":"planner-a","parent":"user","cwd":"%s","event":"started","transcript":"%s"}\n', now - 600, dir, transcript)
    .. string.format('{"time":"y","ts":%d,"agent":"codex","session_id":"22222222-bbbb","session_name":"","parent":"planner-a","cwd":"%s","event":"resumed"}\n', now - 30, dir))
  local screen = screen_with(b, "Codex")
  t.contains(screen, "SESSIONS  2")
  t.contains(screen, "Claude Code  planner-a")
  t.contains(screen, "resumed · 22222222 · by planner")
  local ci, ki = screen:find("Codex", 1, true), screen:find("Claude Code", 1, true)
  t.ok(ci < ki, "newest first")
  local log = call(b, "get_log")
  t.eq(log.path, LOG)
  t.eq({ #log.entries, log.entries[1].agent, log.entries[2].session_name }, { 2, "codex", "planner-a" })
  t.eq(#call(b, "get_log", { limit = 1 }).entries, 1)
end)

t.test("resuming a session that is gone shows a clear message", function()
  t.raises(function() call(b, "resume", { session_id = "2222" }) end, "no longer exists on disk")
  t.raises(function() call(b, "resume", { session_id = "nope" }) end, "no logged session")
  key(b, "tab", "g", "enter")
  screen_with(b, "Codex session 22222222 no longer exists on disk")
  screen_with(b, "enter resume session")
end)

t.test("resuming a session that exists opens a new tab in its directory", function()
  local before = #rex.call("session.list_blocks", { session_id = rex.session_id }).blocks
  local r = call(b, "resume", { session_id = "11111111" })
  t.eq({ r.command, r.cwd }, { "claude --resume 11111111-aaaa", dir })
  t.ok(r.window_id and r.block_id, "a window and block came back")
  local after = #rex.call("session.list_blocks", { session_id = rex.session_id }).blocks
  t.eq(after, before + 1)
  windows[#windows + 1] = r.window_id
  -- From the keyboard too: the Claude entry is second.
  key(b, "j", "enter")
  screen_with(b, "Resuming Claude Code 11111111 in a new tab")
  local blocks = rex.call("session.list_blocks", { session_id = rex.session_id }).blocks
  t.eq(#blocks, before + 2)
  for _, bl in ipairs(blocks) do
    if bl.flavor == "com.superlogical.terminal.shell" and bl.window_id ~= r.window_id then windows[#windows + 1] = bl.window_id end
  end
  key(b, "tab")
end)

t.test("a narrow pane puts the sessions below the plan", function()
  local n = new_planner({ path = PLAN }, 60)
  local screen = screen_with(n, "SESSIONS")
  local p, s = screen:find("PLAN", 1, true), screen:find("SESSIONS", 1, true)
  t.ok(p < s, "plan first")
  t.not_contains(screen, "│")
end)

t.test("a missing file shows an error, and an empty one a hint", function()
  local m = new_planner{ path = dir .. "/nope/PROJECT.md" }
  screen_with(m, "Can't read the plan")
  write(dir .. "/EMPTY.md", "# Empty\n")
  local e = new_planner{ path = dir .. "/EMPTY.md" }
  screen_with(e, "No tasks yet")
  local s = call(e, "get")
  t.eq({ s.title, s.total }, { "Empty", 0 })
  call(e, "add", { text = "First task" })
  t.eq(read(dir .. "/EMPTY.md"), "# Empty\n\n- [ ] First task\n")
end)

t.test("a method that picks up an outside edit announces it: changed, then completed", function()
  local path = dir .. "/EVENTS.md"
  write(path, "# Events\n- [x] one\n- [ ] two\n")
  local e = new_planner{ path = path }
  t.eq(call(e, "get").done, 1)
  -- Finish the last task on disk and ask right away, before the 1 s poll:
  -- get reads the file itself, and must report the change it found.
  write(path, "# Events\n- [x] one\n- [x] two\n")
  local s = call(e, "get")
  t.eq({ s.done, s.total }, { 2, 2 }, "get saw the edit")
  local seen = {}
  local ev = rex.wait("block_event", function(x)
    if x.block_id == e.id and (x.name == "changed" or x.name == "completed") then seen[#seen + 1] = x.name .. ":" .. tostring(x.payload and x.payload.source) end
    return x.block_id == e.id and x.name == "completed"
  end, 5)
  t.ok(ev, "completed arrived: " .. table.concat(seen, ","))
  t.eq(ev.payload, { total = 2 })
  t.eq(seen[1], "changed:file", "changed (source file) came first")
  -- Picked up once: the poll that follows sees nothing new.
  rex.sleep(1.5)
  t.eq(call(e, "get").done, 2)
end)

t.test("a plan that later becomes a symlink out of its repo is never written through", function()
  local repo, outside = dir .. "/toctou", dir .. "/elsewhere"
  rex.exec{ "mkdir", "-p", repo, outside }
  rex.exec{ "git", "init", "-q", repo }
  local plan = repo .. "/PROJECT.md"
  write(plan, "# Safe\n- [ ] one\n")
  local p = new_planner{ path = plan }
  call(p, "check", { text = "one" })
  t.eq(read(plan), "# Safe\n- [x] one\n", "a normal write works")
  -- Now the file is swapped for a symlink to a file outside the repo (as a
  -- git pull could do).
  local target = outside .. "/victim.md"
  write(target, "# Victim\n- [ ] keep me\n")
  rex.exec{ "rm", plan }
  rex.exec{ "ln", "-s", target, plan }
  t.raises(function() call(p, "check", { text = "keep" }) end, "now points outside its repo")
  t.raises(function() call(p, "add", { text = "injected" }) end, "now points outside its repo")
  key(p, "g", "space")
  screen_with(p, "points outside its repo")
  t.eq(read(target), "# Victim\n- [ ] keep me\n", "the outside file is untouched")
  -- A symlink that stays inside the repo is fine.
  write(repo .. "/real.md", "# Inside\n- [ ] two\n")
  rex.exec{ "rm", plan }
  rex.exec{ "ln", "-s", repo .. "/real.md", plan }
  call(p, "check", { text = "two" })
  t.eq(read(repo .. "/real.md"), "# Inside\n- [x] two\n")
end)

t.test("a relative path is refused", function()
  local w = rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = { path = "PROJECT.md" } } }
  if w then
    windows[#windows + 1] = w.window_id
    local blk = rex.block(w.block_ids[1])
    blk:resize{ columns = 60, rows = 8 }
    screen_with(blk, "absolute path")
  end
end)

for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
rex.exec{ "rm", "-rf", dir }
return t.finish()
