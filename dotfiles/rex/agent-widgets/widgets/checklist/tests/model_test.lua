-- Unit tests for the checklist model. No server state is touched.
--   rex do widgets/checklist/tests/model_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local m = require("widgets.checklist.model")

local function fresh(items, title)
  return m.init({}, { title = title, items = items or { "one", "two", "three" } })
end

print("checklist model")

t.test("init takes strings and {text, done} tables", function()
  local s = fresh({ "a", { text = "b", done = true }, "  c  " }, "T")
  t.eq(s.title, "T")
  t.eq(#s.items, 3)
  t.eq(s.items[2], { id = 2, text = "b", status = "done", done = true })
  t.eq(s.items[3].text, "c", "text is trimmed")
  t.eq(s.next_id, 4)
end)

t.test("init defaults the title and skips empty items", function()
  local s = fresh({ "", "  ", "x" })
  t.eq(s.title, "Checklist")
  t.eq(#s.items, 1)
end)

t.test("counts done and total", function()
  local s = fresh({ "a", { text = "b", done = true } })
  local done, total = m.counts(s)
  t.eq({ done, total }, { 1, 2 })
end)

t.test("find by id, index, exact text and unique prefix", function()
  local s = fresh({ "Write tests", "Write docs", "Ship" })
  t.eq(select(1, m.find(s, { id = 3 })), 3)
  t.eq(select(1, m.find(s, { index = 2 })), 2)
  t.eq(select(1, m.find(s, { text = "Ship" })), 3)
  t.eq(select(1, m.find(s, { text = "write d" })), 2, "case-insensitive prefix")
end)

t.test("find reports ambiguous and missing items", function()
  local s = fresh({ "Write tests", "Write docs" })
  t.contains(select(2, m.find(s, { text = "write" })), "more than one")
  t.contains(select(2, m.find(s, { text = "nope" })), "no item matches")
  t.contains(select(2, m.find(s, { id = 99 })), "no item with id")
  t.contains(select(2, m.find(s, { index = 0 })), "no item at index")
  t.contains(select(2, m.find(s, {})), "id, index or text")
end)

t.test("add appends one item and returns it with a new id", function()
  local s = fresh()
  local added = m.add(s, { text = "four" })
  t.eq(added, { { id = 4, text = "four", status = "todo", done = false } })
  t.eq(s.items[4].text, "four")
end)

t.test("add inserts several items at an index", function()
  local s = fresh()
  m.add(s, { items = { "x", { text = "y", done = true } }, index = 2 })
  local texts = {}
  for i, it in ipairs(s.items) do texts[i] = it.text end
  t.eq(texts, { "one", "x", "y", "two", "three" })
  t.eq(s.items[3].done, true)
end)

t.test("add rejects empty input", function()
  local s = fresh()
  t.contains(select(2, m.add(s, {})), "needs text or items")
  t.contains(select(2, m.add(s, { text = "  " })), "non-empty")
end)

t.test("set_done checks, unchecks and toggles", function()
  local s = fresh()
  m.set_done(s, { index = 1 }, true);  t.eq(s.items[1].done, true)
  m.set_done(s, { index = 1 }, false); t.eq(s.items[1].done, false)
  m.set_done(s, { index = 1 });        t.eq(s.items[1].done, true)
  m.set_done(s, { index = 1 });        t.eq(s.items[1].done, false)
end)

t.test("ids stay stable when items move or are removed", function()
  local s = fresh()
  m.remove(s, { index = 1 })
  t.eq(s.items[1].id, 2)
  m.add(s, { text = "new" })
  t.eq(s.items[3].id, 4, "ids are never reused")
end)

t.test("edit changes text and needs new_text", function()
  local s = fresh()
  m.edit(s, { id = 2, new_text = " TWO " })
  t.eq(s.items[2].text, "TWO")
  t.contains(select(2, m.edit(s, { id = 2 })), "needs new_text")
end)

t.test("move clamps the destination", function()
  local s = fresh()
  local _, to = m.move(s, { index = 1, to = 99 })
  t.eq(to, 3)
  t.eq(s.items[3].text, "one")
  _, to = m.move(s, { text = "one", to = -5 })
  t.eq(to, 1)
end)

t.test("remove keeps the cursor on the list", function()
  local s = fresh()
  s.cursor = 3
  m.remove(s, { index = 3 })
  t.eq(s.cursor, 2)
  m.remove(s, { index = 1 }); m.remove(s, { index = 1 })
  t.eq(s.cursor, 1)
end)

t.test("clear removes done items, or all with all = true", function()
  local s = fresh({ "a", { text = "b", done = true }, { text = "c", done = true } })
  t.eq(m.clear(s), 2)
  t.eq(#s.items, 1)
  t.eq(m.clear(s, { all = true }), 1)
  t.eq(#s.items, 0)
end)

t.test("snapshot lists items with 1-based indexes", function()
  local s = fresh({ "a", { text = "b", done = true } }, "T")
  t.eq(m.snapshot(s), {
    title = "T", done = 1, total = 2,
    items = {
      { id = 1, index = 1, text = "a", status = "todo", done = false },
      { id = 2, index = 2, text = "b", status = "done", done = true },
    },
    statuses = { "todo", "doing", "blocked", "done" },
    counts = { todo = 1, doing = 0, blocked = 0, done = 1 },
    filter = "all",
  })
end)

t.test("items get the open status by default, and a status when given", function()
  local s = fresh({ "a", { text = "b", status = "doing" }, { text = "c", done = true } })
  t.eq({ s.items[1].status, s.items[2].status, s.items[3].status }, { "todo", "doing", "done" })
  t.eq({ s.items[2].done, s.items[3].done }, { false, true })
  t.raises(function() assert(m.add(s, { text = "d", status = "nope" })) end, "unknown status")
end)

t.test("set_status changes status and keeps done in sync", function()
  local s = fresh()
  t.eq(m.set_status(s, { index = 1, status = "blocked" }).status, "blocked")
  t.eq(m.set_status(s, { index = 1, status = "done" }).done, true)
  t.eq(m.set_status(s, { index = 1, status = "doing" }).done, false)
  local _, err = m.set_status(s, { index = 1, status = "later" })
  t.contains(err, "use one of: todo, doing, blocked, done")
  _, err = m.set_status(s, { index = 1 })
  t.contains(err, "needs status")
end)

t.test("check, uncheck and toggle use the done and open statuses", function()
  local s = fresh()
  m.set_status(s, { index = 1, status = "doing" })
  t.eq(m.set_done(s, { index = 1 }, true).status, "done")
  t.eq(m.set_done(s, { index = 1 }, false).status, "todo")
  t.eq(m.set_done(s, { index = 1 }).status, "done")
end)

t.test("cycle_status steps through the statuses and wraps", function()
  local s = fresh()
  t.eq(m.cycle_status(s, { index = 1 }, 1).status, "doing")
  t.eq(m.cycle_status(s, { index = 1 }, -1).status, "todo")
  t.eq(m.cycle_status(s, { index = 1 }, -1).status, "done")
  t.eq(m.cycle_status(s, { index = 1 }, 1).status, "todo")
end)

t.test("custom statuses: done is \"done\" if present, else the last", function()
  local s = m.init({}, { statuses = { "x", "y", "z" }, items = { "a", { text = "b", done = true } } })
  t.eq(s.items[1].status, "x")
  t.eq(s.items[2].status, "z")
  t.eq(m.set_status(s, { index = 1, status = "y" }).done, false)
  local r = m.set_statuses(s, { statuses = { "new", "done", "archived" } })
  t.eq(r, { "new", "done", "archived" })
  t.eq({ s.items[1].status, s.items[2].status }, { "new", "new" }, "gone statuses fall back to the first")
  t.eq(m.set_status(s, { index = 1, status = "done" }).done, true)
  t.eq(m.set_status(s, { index = 1, status = "archived" }).done, false)
  local _, err = m.set_statuses(s, { statuses = { "only" } })
  t.contains(err, "at least two")
  _, err = m.set_statuses(s, { statuses = { "a", "a" } })
  t.contains(err, "listed twice")
end)

t.test("the filter limits the visible items and the cursor", function()
  local s = fresh({ "a", { text = "b", status = "doing" }, "c", { text = "d", status = "doing" } })
  t.eq(m.visible(s), { 1, 2, 3, 4 })
  t.eq(m.set_filter(s, { status = "doing" }), { filter = "doing" })
  t.eq(m.visible(s), { 2, 4 })
  s.cursor = 2
  t.eq(select(2, m.at_cursor(s)).text, "d")
  s.cursor = 9; m.clamp_cursor(s); t.eq(s.cursor, 2)
  t.eq(m.set_filter(s, { status = "all" }), { filter = "all" })
  t.eq(#m.visible(s), 4)
  local _, err = m.set_filter(s, { status = "nope" })
  t.contains(err, "unknown status")
end)

t.test("cycle_filter goes all, then each status, then all", function()
  local s = m.init({}, { statuses = { "x", "y" } })
  t.eq(m.cycle_filter(s), "x")
  t.eq(m.cycle_filter(s), "y")
  t.eq(m.cycle_filter(s), nil)
end)

t.test("upgrade gives old saved items a status from done", function()
  local s = { title = "Old", items = { { id = 1, text = "a", done = false }, { id = 2, text = "b", done = true } }, cursor = 1, next_id = 3 }
  m.upgrade(s)
  t.eq(s.statuses, { "todo", "doing", "blocked", "done" })
  t.eq({ s.items[1].status, s.items[2].status }, { "todo", "done" })
end)

return t.finish()
