-- Integration tests: create real checklist blocks on a Rex server, drive
-- them through methods and keys, and check the screen and events.
--   rex do -s SESSION widgets/checklist/tests/block_test.lua root="$PWD"
-- scripts/test.sh runs this against a throwaway server.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local FLAVOR = "com.agentwidgets.checklist.checklist"
local CREATOR = "com.agentwidgets.checklist"

local function new_checklist(options)
  local w, err = rex.session.new_window{
    focus = false,
    layout = rex.layout.block{ flavor = FLAVOR, options = options },
  }
  assert(w, err)
  local b = assert(rex.block(w.block_ids[1]))
  -- A block draws when it has a size; give it a fixed one for stable screens.
  b:resize{ columns = 60, rows = 12 }
  return b, w.window_id
end

-- The screen redraws shortly after a change, so poll for the expected text.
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

-- Keys return once they are queued, before the block has handled them, so a
-- get right after a key can overtake it. Poll get until ok(state) holds.
local function eventually(b, ok, timeout)
  local deadline = os.time() + (timeout or 3)
  local s
  repeat
    s = call(b, "get")
    if ok(s) then return s end
    rex.sleep(0.05)
  until os.time() > deadline
  return s
end

print("checklist block")

local windows = {}
local function cleanup()
  for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
end

t.test("block type is registered with its methods and events", function()
  local types = assert(rex.call("block_creator.list", { session_id = rex.session_id }))
  local found
  for _, c in ipairs(types.creators or {}) do
    if c.name == CREATOR then found = c end
  end
  t.ok(found, "creator " .. CREATOR .. " is listed")
  for _, m in ipairs({ "get", "add", "check", "uncheck", "toggle", "set_status", "edit", "remove", "move", "set_title", "set_items", "set_statuses", "set_filter", "clear_done" }) do
    t.ok(found.api.methods[m], "method " .. m)
  end
  t.ok(found.api.events.changed and found.api.events.completed, "events changed and completed")
end)

local b, w = new_checklist{ title = "Ship v1", items = { "Write tests", { text = "Draft README", done = true }, "Take screenshots" } }
windows[#windows + 1] = w

t.test("options set the title and items", function()
  local s = call(b, "get")
  t.eq(s.title, "Ship v1")
  t.eq({ s.done, s.total }, { 1, 3 })
  t.eq(s.items[2], { id = 2, index = 2, text = "Draft README", status = "done", done = true })
end)

t.test("screen shows title, progress, items and key hints", function()
  local screen = screen_with(b, "Ship v1")
  t.contains(screen, "1/3")
  t.contains(screen, "[ ] 1 todo    Write tests")
  t.contains(screen, "[✓] 2 done    Draft README")
  t.contains(screen, "space done")
  t.contains(screen, "f filter")
  t.contains(screen, "[all 3]  todo 2   doing 0   blocked 0   done 1")
end)

t.test("methods add, check and edit items and the screen follows", function()
  local added = call(b, "add", { text = "Publish" })
  t.eq(added[1].id, 4)
  call(b, "check", { text = "write" })
  call(b, "edit", { id = 3, new_text = "Take PNG screenshots" })
  local screen = screen_with(b, "Take PNG screenshots")
  t.contains(screen, "[✓] 1 done    Write tests")
  t.contains(screen, "2/4")
end)

t.test("set_status shows the status and rejects unknown ones", function()
  call(b, "set_status", { text = "Take PNG", status = "blocked" })
  screen_with(b, "blocked Take PNG screenshots")
  t.raises(function() call(b, "set_status", { text = "Take PNG", status = "later" }) end, "use one of")
  call(b, "set_status", { text = "Take PNG", status = "doing" })
  screen_with(b, "doing   Take PNG screenshots")
end)

t.test("the filter shows only matching items, and keys act on what is shown", function()
  t.eq(call(b, "set_filter", { status = "doing" }), { filter = "doing" })
  local screen = screen_with(b, "[doing 1]")
  t.contains(screen, "Take PNG screenshots")
  t.ok(not screen:find("Write tests", 1, true), "done items are hidden")
  key(b, "s")  -- the only visible item: doing -> blocked
  screen = screen_with(b, "No items are doing")
  t.eq(call(b, "get").items[3].status, "blocked")
  key(b, "f")  -- doing -> blocked
  screen_with(b, "[blocked 1]")
  key(b, "f", "f")  -- -> done -> all
  screen = screen_with(b, "Write tests")
  t.ok(not screen:find("[done", 1, true), "no filter label when showing all")
  t.eq(call(b, "get").filter, "all")
end)

t.test("bad references raise clear errors", function()
  t.raises(function() call(b, "check", { text = "nothing like this" }) end, "no item matches")
  t.raises(function() call(b, "check", {}) end, "id, index or text")
  t.raises(function() call(b, "add", {}) end, "needs text or items")
end)

t.test("keys move the cursor and toggle the selected item", function()
  -- cursor starts on item 1; go to item 3 and toggle it
  key(b, "j", "j", "space")
  t.eq(eventually(b, function(s) return s.items[3].done end).items[3].done, true)
  key(b, "k", "x")
  t.eq(eventually(b, function(s) return not s.items[2].done end).items[2].done, false, "x toggles too")
end)

t.test("shift+j / shift+k reorder the selected item", function()
  key(b, "g", "shift+j")
  local s = eventually(b, function(st) return st.items[2].text == "Write tests" end)
  t.eq(s.items[2].text, "Write tests")
  key(b, "shift+k")
  t.eq(eventually(b, function(st) return st.items[1].text == "Write tests" end).items[1].text, "Write tests")
end)

t.test("a asks for text in the block and inserts below the cursor", function()
  key(b, "g", "a")
  screen_with(b, "New item")
  b:input{ parts = { { text = "Celebrate" }, { key = "enter" } } }
  local s = eventually(b, function(st) return st.items[2] and st.items[2].text == "Celebrate" end)
  t.eq(s.items[2].text, "Celebrate")
  screen_with(b, "Celebrate")
end)

t.test("dd deletes the selected item", function()
  local before = call(b, "get").total
  key(b, "d", "d")
  local s = eventually(b, function(st) return st.total == before - 1 end)
  t.eq(s.total, before - 1)
  for _, it in ipairs(s.items) do t.ok(it.text ~= "Celebrate", "Celebrate removed") end
end)

t.test("checking the last item emits changed then completed", function()
  local s = call(b, "get")
  for _, it in ipairs(s.items) do
    if not it.done and it.index < s.total then call(b, "check", { id = it.id }) end
  end
  local last = call(b, "get").items
  local open
  for _, it in ipairs(last) do if not it.done then open = it end end
  t.ok(open, "one item left open")
  -- Events are queued for the script, so call first and then wait.
  call(b, "check", { id = open.id })
  local seen = {}
  local ev = rex.wait("block_event", function(e)
    if e.block_id == b.id and e.creator_name == CREATOR then seen[#seen + 1] = e.name end
    return e.name == "completed" and e.block_id == b.id
  end, 5)
  t.ok(ev, "completed arrived")
  t.eq(ev.payload, { total = #last })
  t.eq(seen[#seen - 1], "changed", "changed comes just before completed")
  screen_with(b, "all done")
end)

t.test("c clears done items and clear_done all=true empties the list", function()
  call(b, "uncheck", { index = 1 })
  key(b, "c")
  t.eq(eventually(b, function(s) return s.total == 1 end).total, 1)
  t.eq(call(b, "clear_done", { all = true }), { removed = 1 })
  screen_with(b, "Nothing here yet")
end)

t.test("set_title and set_items replace content", function()
  call(b, "set_title", { title = "Groceries" })
  local s = call(b, "set_items", { items = { "milk", { text = "eggs", done = true } } })
  t.eq({ s.title, s.total, s.done }, { "Groceries", 2, 1 })
  t.eq(s.items[1].id, 1, "ids restart")
  screen_with(b, "Groceries")
end)

t.test("a while filtered gives the new item the filter's status", function()
  local before = call(b, "get").counts.blocked
  call(b, "set_filter", { status = "blocked" })
  key(b, "a")
  screen_with(b, "New item")
  b:input{ parts = { { text = "Ask for review" }, { key = "enter" } } }
  screen_with(b, "[blocked " .. (before + 1) .. "]")
  local s = call(b, "get")
  for _, it in ipairs(s.items) do
    if it.text == "Ask for review" then t.eq(it.status, "blocked") end
  end
  call(b, "set_filter", {})
end)

-- What a terminal sends for the mouse: button 0 is left, 32 more is a move with it down.
local function mouse(b, ...)
  for _, e in ipairs({ ... }) do
    b:input{ parts = { { text = string.format("\27[<%d;%d;%d%s", e[1], e[2], e[3], e[4] or "M") } } }
  end
end

local function order(s)
  local texts = {}
  for i, it in ipairs(s.items) do texts[i] = it.text .. (it.done and "+" or "") end
  return table.concat(texts, " ")
end

t.test("dragging gives an item another place, and a click on a box checks it", function()
  local c, cw = new_checklist{ items = { "a", "b", "c", "d" } }
  windows[#windows + 1] = cw
  screen_with(c, "4 todo    d")
  mouse(c, { 0, 20, 7 }, { 32, 20, 6 }, { 32, 20, 4 }, { 0, 20, 4, "m" }) -- d to the top
  t.eq(order(eventually(c, function(s) return order(s) == "d a b c" end)), "d a b c")
  screen_with(c, "1 todo    d")
  mouse(c, { 0, 20, 4 }, { 32, 20, 12 }, { 0, 20, 12, "m" }) -- below the last: to the end
  t.eq(order(eventually(c, function(s) return order(s) == "a b c d" end)), "a b c d")
  mouse(c, { 0, 20, 5 }, { 0, 20, 5, "m" }, { 0, 2, 6 }, { 0, 2, 6, "m" }) -- a click on b, then on c's box
  t.eq(order(eventually(c, function(s) return s.done == 1 end)), "a b c+ d")
  key(c, "t") -- c is selected: to the top
  t.eq(order(eventually(c, function(s) return s.items[1].text == "c" end)), "c+ a b d")
end)

t.test("dd, delete and backspace delete the selected item, one d does not", function()
  local c, cw = new_checklist{ items = { "a", "b", "c", "d" } }
  windows[#windows + 1] = cw
  screen_with(c, "4 todo    d")
  key(c, "delete")
  t.eq(order(eventually(c, function(s) return order(s) == "b c d" end)), "b c d")
  key(c, "backspace")
  t.eq(order(eventually(c, function(s) return order(s) == "c d" end)), "c d")
  key(c, "d", "g") -- another key ends it
  key(c, "d")
  rex.sleep(0.3)
  t.eq(order(call(c, "get")), "c d")
  key(c, "d")
  t.eq(order(eventually(c, function(s) return order(s) == "d" end)), "d")
end)

t.test("u undoes and ctrl+r redoes, also what a method did", function()
  local c, cw = new_checklist{ items = { "a", "b", "c" } }
  windows[#windows + 1] = cw
  screen_with(c, "a")
  local function is(want) t.eq(order(eventually(c, function(s) return order(s) == want end)), want) end
  key(c, "u")
  is("a b c")
  key(c, "d", "d")
  is("b c")
  call(c, "add", { text = "n" })
  key(c, "shift+j")
  is("c b n")
  key(c, "u") is("b c n")
  key(c, "u") is("b c")
  key(c, "u") is("a b c")
  key(c, "u") is("a b c")
  key(c, "ctrl+r") is("b c")
  key(c, "ctrl+r") is("b c n")
  -- A new change ends the redo.
  key(c, "u") is("b c")
  call(c, "check", { text = "c" })
  key(c, "ctrl+r")
  local s = eventually(c, function(s) return s.done == 1 end)
  t.eq({ order(s), s.done }, { "b c+", 1 })
  key(c, "u")
  t.eq(eventually(c, function(s) return s.done == 0 end).done, 0)
  -- An item added after an undo gets an id of its own.
  local ids = {}
  call(c, "add", { text = "z" })
  for _, it in ipairs(call(c, "get").items) do t.ok(not ids[it.id], "id once") ids[it.id] = true end
end)

t.test("a drag past the edge scrolls a long list", function()
  local items = {}
  for i = 1, 30 do items[i] = "n" .. i end
  local c, cw = new_checklist{ items = items }
  windows[#windows + 1] = cw
  screen_with(c, "n1")
  mouse(c, { 0, 20, 4 })
  for x = 20, 40 do mouse(c, { 32, x, 12 }) rex.sleep(0.05) end
  mouse(c, { 0, 40, 12, "m" })
  local s = eventually(c, function(s) return s.items[1].text == "n2" end)
  local at
  for i, it in ipairs(s.items) do if it.text == "n1" then at = i end end
  t.ok(at > 15, "n1 went past the first screen, to " .. at)
end)

t.test("custom statuses from options, and set_statuses", function()
  local c, cw = new_checklist{ title = "Triage", statuses = { "x", "y", "z" }, items = { "one", { text = "two", status = "y" } } }
  windows[#windows + 1] = cw
  local st = call(c, "get")
  t.eq(st.statuses, { "x", "y", "z" })
  t.eq({ st.items[1].status, st.items[2].status }, { "x", "y" })
  screen_with(c, "y two")
  call(c, "set_status", { text = "two", status = "z" })
  t.eq(call(c, "get").done, 1, "the last status counts as done when there is no \"done\"")
  call(c, "set_statuses", { statuses = { "new", "done" } })
  st = call(c, "get")
  t.eq({ st.items[1].status, st.items[2].status, st.done }, { "new", "new", 0 })
end)

t.test("a block with no options starts empty with the default title", function()
  local e, ew = new_checklist(nil)
  windows[#windows + 1] = ew
  local s = call(e, "get")
  t.eq({ s.title, s.done, s.total, #s.items, s.filter }, { "Checklist", 0, 0, 0, "all" })
  t.eq(s.statuses, { "todo", "doing", "blocked", "done" })
  screen_with(e, "Nothing here yet")
end)

cleanup()
return t.finish()
