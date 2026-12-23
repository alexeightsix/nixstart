-- Unit tests for widgets/orchestrator/model.lua (no Rex calls).
--   rex do -s SESSION widgets/orchestrator/tests/model_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local M = require("widgets.orchestrator.model")

print("orchestrator model")

local function state()
  return M.init({ snap = {
    roles = {
      { role = "orchestrator", title = "Project orchestrator", max = 1, running = 1,
        instances = { { n = 1, name = "orchestrator", state = "idle", running = true } } },
      { role = "reviewer", title = "Code reviewer", max = 3, running = 1, instances = {
        { n = 1, name = "reviewer", state = "busy", running = true },
        { n = 2, name = "reviewer-2", state = "stopped", running = false },
        { n = 3, name = "reviewer-3", state = "none", running = false } } },
      { role = "integrator", max = 1, running = 0, instances = { { n = 1, name = "integrator", state = "exited", running = false } } },
    },
    reports = {
      { time = "2026-12-23T10:00:00Z", role = "reviewer", kind = "status", text = "a" },
      { time = "2026-12-23T10:01:00Z", role = "reviewer", kind = "done", text = "b" },
    },
  } })
end

t.test("init fills the view defaults and keeps existing state", function()
  local s = M.init({})
  t.eq({ s.cursor, s.view, s.scroll, #s.snap.roles }, { 1, "roles", 0, 0 })
  t.eq(M.init({ view = "prompts", cursor = 2 }).view, "prompts")
end)

t.test("filter matches role, title or instance name, case-insensitively", function()
  local s = state()
  t.eq(M.visible(s), { 1, 2, 3 })
  s.filter = "CODE"
  t.eq(M.visible(s), { 2 })
  s.filter = "reviewer-3"
  t.eq(M.visible(s), { 2 })
  s.filter = "zzz"
  t.eq(M.visible(s), {})
  t.eq(M.selected(s), nil)
end)

t.test("move clamps the cursor; selected follows the filter", function()
  local s = state()
  M.move(s, 5)
  t.eq(s.cursor, 3)
  M.move(s, -9)
  t.eq(s.cursor, 1)
  s.filter = "integr"
  t.eq(M.selected(s).role, "integrator")
end)

t.test("target picks the first running or first stopped instance", function()
  local row = state().snap.roles[2]
  t.eq(M.target(row, true).name, "reviewer")
  t.eq(M.target(row, false).name, "reviewer-2")
  t.eq(M.target(state().snap.roles[1], false), nil)
  t.eq(M.target(nil, true), nil)
end)

t.test("role_state is the busiest instance; counts add up running", function()
  local s = state()
  t.eq(M.role_state(s.snap.roles[2]), "busy")
  t.eq(M.role_state(s.snap.roles[3]), "exited")
  t.eq(M.role_state({ instances = {} }), "none")
  t.eq({ M.counts(s) }, { 2, 3 })
end)

t.test("cycle_view walks every view and wraps", function()
  local s = state()
  local seen = {}
  for i = 1, #M.VIEWS do seen[i] = M.cycle_view(s) end
  t.eq(seen, { "reports", "sessions", "prompts", "roles" })
  s.view = "bogus"
  t.eq(M.cycle_view(s), "roles")
end)

t.test("last_reports keeps the newest per role", function()
  t.eq(M.last_reports(state()).reviewer.text, "b")
end)

t.test("short_time shows HH:MM today, MM-DD HH:MM otherwise", function()
  t.eq(M.short_time("2026-12-23T14:05:09Z", "2026-12-23"), "14:05")
  t.eq(M.short_time("2026-12-22T14:05:09Z", "2026-12-23"), "12-22 14:05")
  t.eq(M.short_time(nil), "")
  t.eq(M.short_time("yesterday"), "yesterday")
end)

t.test("cap_reports keeps the newest; new_reports finds what arrived", function()
  local list = {}
  for i = 1, M.REPORTS_KEPT + 5 do list[i] = { text = tostring(i) } end
  local capped = M.cap_reports(list)
  t.eq(#capped, M.REPORTS_KEPT)
  t.eq(capped[#capped].text, tostring(M.REPORTS_KEPT + 5))
  local small = { { text = "a" }, { text = "b" }, { text = "c" } }
  t.eq(M.new_reports(1, small, 3), { { text = "b" }, { text = "c" } })
  t.eq(M.new_reports(3, small, 3), {})
  t.eq(M.new_reports(nil, small, 3), {})
end)


t.test("docs don't drift: every method and event is in AGENTS.md, every method in the README", function()
  local function slurp(p) local f = assert(io.open(rex.args.root .. "/" .. p)); local s = f:read("*a"); f:close(); return s end
  local src = slurp("widgets/orchestrator/orchestrator.lua")
  local agents, readme = slurp("widgets/orchestrator/AGENTS.md"), slurp("widgets/orchestrator/README.md")
  local n = 0
  for name in src:gmatch("\n    ([%w_]+) = method%(") do
    n = n + 1
    t.contains(agents, "| `" .. name .. "` |", "AGENTS.md methods table")
    t.contains(readme, "`" .. name .. "`", "README")
  end
  t.ok(n >= 8, "found the methods")
  local events = src:match("\n  events = (%b{})")
  for name in events:gmatch("\n    ([%w_]+) = {") do t.contains(agents, "| `" .. name .. "` |", "AGENTS.md events table") end
end)
return t.finish()
