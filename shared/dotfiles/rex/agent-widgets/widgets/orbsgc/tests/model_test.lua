-- Unit tests for the Orbs GC board model. No server state is touched.
--   rex do widgets/orbsgc/tests/model_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local m = require("widgets.orbsgc.model")

local function api()
  return {
    { name = "orb-b", state = "running", priority = "normal", gc_left = 0, uptime = 50 },
    { name = "orb-late", state = "running", priority = "normal", gc_left = 3000 },
    { name = "orb-a", state = "stopped", priority = "low", gc_left = 0 },
    { name = "orb-soon", state = "running", priority = "high", gc_left = 30 },
  }
end

local function fresh()
  local s = m.init({}, {})
  m.set_orbs(s, api(), 1000)
  return s
end

print("orbsgc model")

t.test("init defaults the title and the poll", function()
  local s = m.init({}, {})
  t.eq(s.title, "Orbs GC")
  t.eq(s.poll, 5)
  t.eq(s.orbs, {})
  local s2 = m.init({}, { title = "  Board ", poll = 0.2 })
  t.eq(s2.title, "Board")
  t.eq(s2.poll, 1, "the poll is at least a second")
end)

t.test("set_orbs sorts marked orbs first, the nearest deadline on top", function()
  local s = fresh()
  local names = {}
  for i, o in ipairs(s.orbs) do names[i] = o.name end
  t.eq(names, { "orb-soon", "orb-late", "orb-a", "orb-b" })
end)

t.test("set_orbs rejects what is not a list and skips entries without a name", function()
  local s = m.init({}, {})
  local r, err = m.set_orbs(s, "no", 1)
  t.eq(r, nil)
  t.contains(err, "list")
  m.set_orbs(s, { { state = "x" }, { name = "orb-x" } }, 1)
  t.eq(#s.orbs, 1)
end)

t.test("set_orbs keeps the cursor on the same orb and clamps it", function()
  local s = fresh()
  s.cursor = 3 -- orb-a
  m.set_orbs(s, { { name = "orb-new", gc_left = 10 }, { name = "orb-a" } }, 2000)
  t.eq(s.orbs[s.cursor].name, "orb-a")
  s.cursor = 9
  m.set_orbs(s, {}, 3000)
  t.eq(s.cursor, 1)
end)

t.test("set_orbs says whether anything changed", function()
  local s = fresh()
  t.eq(m.set_orbs(s, api(), 1010), false, "same orbs, same marks")
  local changed = api()
  changed[1].gc_left = 99 -- orb-b is now marked
  t.eq(m.set_orbs(s, changed, 1020), true)
  t.eq(m.set_orbs(s, changed, 1030), false)
end)

t.test("set_orbs clears an earlier error", function()
  local s = fresh()
  m.set_error(s, "  boom ")
  t.eq(s.error, "boom")
  m.set_orbs(s, api(), 1)
  t.eq(s.error, nil)
  m.set_error(s, "")
  t.eq(s.error, "unknown error")
end)

t.test("left counts down from the last look and urgency follows it", function()
  local s = fresh()
  local soon = s.orbs[1]
  t.eq(m.left(s, soon, 1000), 30)
  t.eq(m.left(s, soon, 1010), 20)
  t.eq(m.left(s, soon, 1100), 0, "never below zero")
  t.eq(m.left(s, s.orbs[3], 1000), nil, "unmarked has no countdown")
  t.eq(m.urgency(s, soon, 1000), "soon")
  t.eq(m.urgency(s, { gc_left = 500 }, 1000), "close")
  t.eq(m.urgency(s, s.orbs[2], 1000), "later")
  t.eq(m.urgency(s, s.orbs[3], 1000), "kept")
end)

t.test("format_left", function()
  t.eq(m.format_left(nil), "-")
  t.eq(m.format_left(0), "now")
  t.eq(m.format_left(45), "45s")
  t.eq(m.format_left(120), "2m")
  t.eq(m.format_left(3900), "1h05m")
end)

t.test("counts", function()
  local c = m.counts(fresh())
  t.eq(c.total, 4)
  t.eq(c.marked, 2)
  t.eq(c.kept, 2)
  t.eq(c.running, 3)
  t.eq(c.stopped, 1)
  t.eq(c.other, 0)
end)

t.test("find by name, short name, prefix and index", function()
  local s = fresh()
  t.eq(select(1, m.find(s, { name = "orb-soon" })).name, "orb-soon")
  t.eq(select(1, m.find(s, { name = "soon" })).name, "orb-soon")
  t.eq(select(1, m.find(s, { name = "la" })).name, "orb-late")
  t.eq(select(1, m.find(s, { index = 3 })).name, "orb-a")
end)

t.test("find explains its failures", function()
  local s = fresh()
  local o, err = m.find(s, { name = "nope" })
  t.eq(o, nil)
  t.contains(err, "no orb is called")
  o, err = m.find(s, { name = "orb-" })
  t.contains(err, "more than one")
  o, err = m.find(s, { index = 9 })
  t.contains(err, "no orb at index")
  o, err = m.find(s, {})
  t.contains(err, "say which orb")
end)

t.test("snapshot", function()
  local snap = m.snapshot(fresh(), 1010)
  t.eq(snap.counts.marked, 2)
  t.eq(snap.orbs[1].name, "orb-soon")
  t.eq(snap.orbs[1].gc_left, 20)
  t.eq(snap.orbs[1].marked, true)
  t.eq(snap.orbs[3].marked, false)
  t.eq(snap.orbs[3].urgency, "kept")
end)

t.test("the actions' arguments", function()
  t.eq(m.keep_argv("orb-x"), { "api", "DELETE", "/v1/orbs/orb-x/gc" })
  t.eq(m.mark_argv("orb-x", "30m"), { "api", "POST", "/v1/orbs/orb-x/gc", '{"in":"30m"}' })
  t.eq(m.mark_argv("orb-x", ""), { "api", "POST", "/v1/orbs/orb-x/gc", "{}" })
  t.eq(m.mark_argv("orb-x"), { "api", "POST", "/v1/orbs/orb-x/gc", "{}" })
end)

t.test("valid_duration", function()
  t.ok(m.valid_duration("30m"))
  t.ok(m.valid_duration("1h30m"))
  t.ok(m.valid_duration(""))
  t.ok(m.valid_duration(nil))
  t.eq(m.valid_duration("soon"), false)
  t.eq(m.valid_duration("10"), false)
  t.eq(m.valid_duration("m"), false)
end)

return t.finish()
