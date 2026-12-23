-- Tests for widgets.json: parsing and validation (scripts/lib/widgets_json.lua)
-- and planning against a live server without duplicate panes
-- (scripts/lib/widgets_plan.lua).
--   rex do -s SESSION tests/widgets_json_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local W = require("scripts.lib.widgets_json")
local P = require("scripts.lib.widgets_plan")

local PLANNER = W.PLANNER
local CHECKLIST = "com.agentwidgets.checklist.checklist"

print("widgets.json")

local files = { ["/r/PROJECT.md"] = true, ["/r/sub/PROJECT.md"] = true, ["/r/docs/plan.md"] = true }
local ctx = {
  decode = rex.json.decode,
  flavors = { [PLANNER] = true, [CHECKLIST] = true },
  exists = function(p) return files[p] == true end,
}

t.test("a planner entry resolves its file against the widgets.json folder", function()
  local r = W.resolve("/r/widgets.json", [[{ "version": 1, "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md", "label": "plan", "split": "right", "ratio": 35 },
    { "flavor": "com.agentwidgets.planner.planner", "file": "./docs/../docs/plan.md" } ] }]], ctx)
  t.eq(r.problems, {})
  t.eq(#r.widgets, 2)
  local w = r.widgets[1]
  t.eq({ w.flavor, w.path, w.label, w.split, w.ratio, w.options.path }, { PLANNER, "/r/PROJECT.md", "plan", "right", 35, "/r/PROJECT.md" })
  t.eq(r.widgets[2].path, "/r/docs/plan.md")
  t.eq(W.plan_files(r.widgets), { "/r/PROJECT.md", "/r/docs/plan.md" })
end)

t.test("version may be omitted; extra options and other top-level keys are kept or ignored", function()
  local r = W.resolve("/r/sub/widgets.json", [[{ "agents": [], "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md", "options": { "title": "Sub" } },
    { "flavor": "com.agentwidgets.checklist.checklist", "label": "todo", "options": { "items": ["a"] } } ] }]], ctx)
  t.eq(r.problems, {})
  t.eq(r.widgets[1].options, { title = "Sub", path = "/r/sub/PROJECT.md" })
  t.eq({ r.widgets[2].path, r.widgets[2].label, r.widgets[2].options.items }, { nil, "todo", { "a" } })
end)

t.test("bad JSON, a wrong version and a missing widgets list are reported", function()
  local r = W.resolve("/r/widgets.json", "{ not json", ctx)
  t.eq(#r.widgets, 0)
  t.contains(r.problems[1], "/r/widgets.json: isn't valid JSON")
  r = W.resolve("/r/widgets.json", '{"version": 2, "widgets": []}', ctx)
  t.contains(r.problems[1], "version 2 isn't supported")
  r = W.resolve("/r/widgets.json", '{"version": 1}', ctx)
  t.contains(r.problems[1], "has no \"widgets\" list")
  r = W.resolve("/r/widgets.json", '[1, 2]', ctx)
  t.contains(r.problems[1], "has no \"widgets\" list")
end)

t.test("unknown flavors and missing files are skipped with a message; the rest still open", function()
  local r = W.resolve("/r/widgets.json", [[{ "widgets": [
    { "flavor": "com.example.nope.nope", "file": "PROJECT.md" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "MISSING.md" },
    { "flavor": "com.agentwidgets.planner.planner" },
    { "file": "PROJECT.md" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md", "split": "diagonal" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md", "options": "x" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md" } ] }]], ctx)
  t.eq(#r.widgets, 1)
  t.eq(r.widgets[1].path, "/r/PROJECT.md")
  t.eq(#r.problems, 6)
  t.contains(r.problems[1], "widget 1: flavor com.example.nope.nope isn't offered by this Rex server")
  t.contains(r.problems[2], "widget 2: /r/MISSING.md doesn't exist; skipped")
  t.contains(r.problems[3], "needs a file")
  t.contains(r.problems[4], "widget 4 has no flavor")
  t.contains(r.problems[5], "split must be right, left, above or below")
  t.contains(r.problems[6], "options must be an object")
end)

t.test("FILE_DEFAULT, DIR_OPTION and an optional FILE_OPTION let other widgets plug in", function()
  local F = "com.example.logs.logs"
  W.FILE_OPTION[F], W.DIR_OPTION[F] = "compose", "dir"
  local G = "com.example.self.self"
  W.FILE_OPTION[G], W.FILE_DEFAULT[G], W.FILE_REQUIRED[G] = "path", "widgets.json", true
  files["/r/widgets.json"], files["/r/compose.yml"] = true, true
  local r = W.resolve("/r/widgets.json", [[{ "widgets": [
    { "flavor": "com.example.logs.logs", "label": "logs" },
    { "flavor": "com.example.logs.logs", "file": "compose.yml", "options": { "dir": "/elsewhere" } },
    { "flavor": "com.example.self.self" } ] }]], { decode = rex.json.decode, exists = ctx.exists })
  W.FILE_OPTION[F], W.DIR_OPTION[F], W.FILE_OPTION[G], W.FILE_DEFAULT[G], W.FILE_REQUIRED[G] = nil, nil, nil, nil, nil
  files["/r/widgets.json"], files["/r/compose.yml"] = nil, nil
  t.eq(r.problems, {})
  t.eq(r.widgets[1].options, { dir = "/r" }, "no file is fine; dir is the widgets.json folder")
  t.eq(r.widgets[1].path, nil)
  t.eq(r.widgets[2].options, { dir = "/elsewhere", compose = "/r/compose.yml" }, "an explicit dir wins")
  t.eq(r.widgets[3].options, { path = "/r/widgets.json" }, "file defaults to widgets.json")
end)

t.test("without a flavor set, flavors aren't checked", function()
  local r = W.resolve("/r/widgets.json", '{"widgets":[{"flavor":"com.example.x.x","label":"x"}]}', { decode = rex.json.decode })
  t.eq({ #r.widgets, #r.problems }, { 1, 0 })
end)

t.test("dedupe skips widgets already open: planners by path, others by flavor and label", function()
  local widgets = {
    { flavor = PLANNER, path = "/r/PROJECT.md" },
    { flavor = PLANNER, path = "/r/sub/PROJECT.md" },
    { flavor = CHECKLIST, label = "todo" },
    { flavor = CHECKLIST, label = "other" },
    { flavor = PLANNER, path = "/r/sub/PROJECT.md" },   -- named twice
  }
  local open = {
    { block_id = "block:1", flavor = PLANNER, label = "plan", path = "/r/PROJECT.md" },
    { block_id = "block:2", flavor = CHECKLIST, label = "todo" },
    { block_id = "block:3", flavor = PLANNER, label = "plan", path = "/elsewhere/PROJECT.md" },
  }
  local to_open, skipped = W.dedupe(widgets, open)
  t.eq(#to_open, 2)
  t.eq({ to_open[1].path, to_open[2].label }, { "/r/sub/PROJECT.md", "other" })
  t.eq(#skipped, 3)
  t.eq({ skipped[1].block_id, skipped[2].block_id, skipped[3].block_id }, { "block:1", "block:2", nil })
end)

t.test("normalize, join and find_argv", function()
  t.eq(W.normalize("/a/./b//c/../d"), "/a/b/d")
  t.eq(W.normalize("a/../../b"), "../b")
  t.eq(W.join("/r/sub", "../PROJECT.md"), "/r/PROJECT.md")
  t.eq(W.join("/r", "/abs/x.md"), "/abs/x.md")
  local argv = table.concat(W.find_argv("/r"), " ")
  t.contains(argv, "find /r ( -name .git -o -name node_modules")
  t.contains(argv, ") -prune -o -type f -name widgets.json -print")
end)

-- Against this server: a scratch repo with two widgets.json files.
local dir = rex.exec{ "mktemp", "-d" }.stdout:gsub("%s+$", "")
local function write(path, s)
  rex.exec{ "mkdir", "-p", W.dirname(path) }
  local f = assert(io.open(path, "w")); f:write(s); f:close()
end
write(dir .. "/PROJECT.md", "# Root\n- [ ] a\n")
write(dir .. "/sub/PROJECT.md", "# Sub\n- [ ] b\n")
write(dir .. "/bare/PROJECT.md", "# Bare, no widgets.json\n")
write(dir .. "/node_modules/pkg/widgets.json", '{"widgets":[{"flavor":"' .. PLANNER .. '","file":"x.md"}]}')
write(dir .. "/widgets.json", '{"version":1,"widgets":[{"flavor":"' .. PLANNER .. '","file":"PROJECT.md","label":"plan"},'
  .. '{"flavor":"com.example.nope.nope","label":"nope"}]}')
write(dir .. "/sub/widgets.json", '{"version":1,"widgets":[{"flavor":"' .. PLANNER .. '","file":"PROJECT.md"}]}')

local windows = {}

t.test("plan finds widgets.json files, skips node_modules, and ignores a bare PROJECT.md", function()
  local p = P.plan{ dir = dir }
  t.eq(#p.open, 2)
  t.eq({ p.open[1].path, p.open[2].path }, { dir .. "/PROJECT.md", dir .. "/sub/PROJECT.md" })
  t.eq(p.plan_files, { dir .. "/PROJECT.md", dir .. "/sub/PROJECT.md" })
  t.eq(#p.problems, 1)
  t.contains(p.problems[1], "com.example.nope.nope isn't offered")
end)

t.test("plan doesn't reopen a planner already showing the file", function()
  local w = assert(rex.session.new_window{ focus = false,
    layout = rex.layout.block{ flavor = PLANNER, options = { path = dir .. "/sub/PROJECT.md" } } })
  windows[#windows + 1] = w.window_id
  local p = P.plan{ dir = dir }
  t.eq(#p.open, 1)
  t.eq(p.open[1].path, dir .. "/PROJECT.md")
  t.eq(#p.skipped, 1)
  t.eq({ p.skipped[1].path, p.skipped[1].block_id }, { dir .. "/sub/PROJECT.md", w.block_ids[1] })
end)

t.test("plan with file= opens a bare PROJECT.md explicitly", function()
  local p = P.plan{ file = dir .. "/bare/PROJECT.md" }
  t.eq(#p.open, 1)
  t.eq(p.open[1].options, { path = dir .. "/bare/PROJECT.md" })
  p = P.plan{ file = dir .. "/missing.md" }
  t.eq(#p.open, 0)
  t.contains(p.problems[1], "doesn't exist")
end)

t.test("compose logs entries get dir, and compose when file is given", function()
  files["/r/widgets.json"], files["/r/docker-compose.yml"] = true, true
  local r = W.resolve("/r/widgets.json", [[{ "version": 1, "widgets": [
    { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs" },
    { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "api", "file": "docker-compose.yml",
      "options": { "services": ["api"] } },
    { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "other", "options": { "project": "shop" } } ] }]],
    { decode = rex.json.decode, exists = ctx.exists })
  files["/r/widgets.json"], files["/r/docker-compose.yml"] = nil, nil
  t.eq(r.problems, {})
  t.eq(r.widgets[1].options, { dir = "/r" })
  t.eq(r.widgets[2].options, { dir = "/r", compose = "/r/docker-compose.yml", services = { "api" } })
  t.eq(r.widgets[2].path, "/r/docker-compose.yml")
  t.eq(r.widgets[3].options, { dir = "/r", project = "shop" })
end)

for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
rex.exec{ "rm", "-rf", dir }
return t.finish()
