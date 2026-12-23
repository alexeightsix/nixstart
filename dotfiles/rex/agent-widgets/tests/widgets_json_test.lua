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
    { "flavor": "com.example.logs.logs", "file": "compose.yml", "options": { "dir": "sub" } },
    { "flavor": "com.example.self.self" } ] }]], { decode = rex.json.decode, exists = ctx.exists })
  W.FILE_OPTION[F], W.DIR_OPTION[F], W.FILE_OPTION[G], W.FILE_DEFAULT[G], W.FILE_REQUIRED[G] = nil, nil, nil, nil, nil
  files["/r/widgets.json"], files["/r/compose.yml"] = nil, nil
  t.eq(r.problems, {})
  t.eq(r.widgets[1].options, { dir = "/r" }, "no file is fine; dir is the widgets.json folder")
  t.eq(r.widgets[1].path, nil)
  t.eq(r.widgets[2].options, { dir = "/r/sub", compose = "/r/compose.yml" }, "an explicit dir inside the repo wins")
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

t.test("SKIP_DIRS comes from scripts/lib/skip-dirs", function()
  local f = assert(io.open(rex.args.root .. "/scripts/lib/skip-dirs"))
  local names = {}
  for line in f:lines() do if not line:match("^#") and line:match("%S") then names[#names + 1] = line end end
  f:close()
  t.eq(W.SKIP_DIRS, names)
  t.contains(table.concat(names, " "), ".git node_modules")
end)

t.test("files outside the repo are refused: ../, absolute paths and symlinks", function()
  files["/etc/passwd"], files["/other/PROJECT.md"] = true, true
  local r = W.resolve("/r/sub/widgets.json", [[{ "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "../PROJECT.md" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "../../other/PROJECT.md" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "/etc/passwd" },
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md" } ] }]],
    { decode = rex.json.decode, exists = ctx.exists, root = "/r",
      realpath = function(p) if p == "/r/sub/PROJECT.md" then return "/other/PROJECT.md" end return p end })
  files["/etc/passwd"], files["/other/PROJECT.md"] = nil, nil
  t.eq(#r.widgets, 1, "../ within the repo is fine")
  t.eq(r.widgets[1].path, "/r/PROJECT.md")
  t.eq(#r.problems, 3)
  t.contains(r.problems[1], "/other/PROJECT.md is outside the repo (/r)")
  t.contains(r.problems[2], "/etc/passwd is outside the repo")
  t.contains(r.problems[3], "/r/sub/PROJECT.md is outside the repo", "a symlink out of the repo")
  t.ok(W.inside("/r", "/r") and W.inside("/r/a/b", "/r/") and not W.inside("/rx", "/r"), "inside()")
end)

t.test("the wtf widget gets the widgets.json folder as root", function()
  local r = W.resolve("/r/widgets.json", '{"widgets":[{"flavor":"com.agentwidgets.wtf.wtf","label":"wtf","options":{"fathom":true}}]}',
    { decode = rex.json.decode })
  t.eq(r.widgets[1].options, { fathom = true, root = "/r" })
  -- A root the entry sets itself must stay in the repo too.
  local mk = function(root) return '{"widgets":[{"flavor":"com.agentwidgets.wtf.wtf","options":{"root":"' .. root .. '"}}]}' end
  local ok = W.resolve("/r/widgets.json", mk("sub"), { decode = rex.json.decode, root = "/r" })
  t.eq(ok.widgets[1].options.root, "/r/sub")
  for _, bad in ipairs({ "/home/u", "../..", "" }) do
    local b = W.resolve("/r/widgets.json", mk(bad), { decode = rex.json.decode, root = "/r" })
    t.eq(#b.widgets, 0, bad)
    t.contains(b.problems[1], "options.root", bad)
  end
end)

t.test("a path realpath can't resolve counts as outside (fail closed)", function()
  local r = W.resolve("/r/widgets.json", '{"widgets":[{"flavor":"com.agentwidgets.planner.planner","file":"PROJECT.md"}]}',
    { decode = rex.json.decode, root = "/r", realpath = function() return nil end })
  t.eq(#r.widgets, 0)
  t.contains(r.problems[1], "is outside the repo")
end)

t.test("semver: ^, ~, exact, partial versions and *", function()
  local cases = {
    { "1.4.2", "^1", true }, { "1.4.2", "^1.4", true }, { "1.4.2", "^1.5", false }, { "2.0.0", "^1", false },
    { "1.0.0", "^1.0.0", true }, { "0.3.1", "^0.3", true }, { "0.4.0", "^0.3", false }, { "0.0.4", "^0.0.4", true },
    { "0.0.5", "^0.0.4", false }, { "1.4.9", "~1.4", true }, { "1.5.0", "~1.4", false }, { "1.9.0", "~1", true },
    { "1.4.2", "1.4.2", true }, { "1.4.3", "1.4.2", false }, { "1.4.3", "1.4", true }, { "1.4.2", "*", true },
    { "1.4.2", "", true }, { "v1.2.3", "^1.2", true }, { "0.9.0", "^1", false },
    { "1.2.3+build.5", "1.2.3", true }, { "1.2.3+build.5", "^1", true },
  }
  for _, c in ipairs(cases) do
    t.eq(W.satisfies(c[1], c[2]), c[3], c[1] .. " in " .. c[2])
  end
  t.eq({ W.satisfies("1.0.0", ">=1") }, { nil, 'bad version range ">=1" (use ^1.2, ~1.2, 1.2.3 or *)' })
  t.eq(W.satisfies("x", "^1"), nil)
end)

t.test("semver: a prerelease ranks below its release and only matches a prerelease range", function()
  local cases = {
    { "2.0.0-beta.1", "^2", false }, { "2.0.0-beta.1", "2.0.0", false }, { "2.0.0-beta.1", "~2.0", false },
    { "2.0.0-beta.1", "*", false }, { "1.2.3-rc.1", "~1.2", false },
    { "2.0.0-beta.1", "2.0.0-beta.1", true }, { "2.0.0-beta.2", "2.0.0-beta.1", false },
    { "2.0.0-beta.2", "^2.0.0-beta.1", true }, { "2.0.0-beta.1", "^2.0.0-beta.2", false },
    { "2.0.0", "^2.0.0-beta.1", true }, { "2.3.0", "^2.0.0-beta.1", true }, { "2.0.1-beta.1", "^2.0.0-beta.1", false },
    { "2.0.0-beta.10", "^2.0.0-beta.9", true }, { "2.0.0-beta", "^2.0.0-beta.1", false },
    { "2.0.0-alpha", "^2.0.0-1", true }, { "2.0.0-rc.1+b7", "2.0.0-rc.1", true },
  }
  for _, c in ipairs(cases) do
    t.eq(W.satisfies(c[1], c[2]), c[3], c[1] .. " in " .. c[2])
  end
end)

t.test("semver: parse_version is anchored", function()
  local good = { ["1"] = { 1, 0, 0 }, ["1.2"] = { 1, 2, 0 }, ["v1.2.3"] = { 1, 2, 3 }, ["10.20.30"] = { 10, 20, 30 },
    ["1.2.3-rc.1"] = { 1, 2, 3 }, ["1.2.3+sha.abc"] = { 1, 2, 3 }, ["1.2.3-a-b.0+x"] = { 1, 2, 3 } }
  for s, want in pairs(good) do t.eq(W.parse_version(s), want, s) end
  t.eq(select(3, W.parse_version("1.2.3-rc.1+b")), "rc.1")
  for _, s in ipairs({ "1.2.3junk", "1.2.3.4", "1.2v", "vv1", "1v.2", " 1.2.3", "1.2.3 ", "1..2", "1.", "",
                       "1.2-beta", "1.2.3-", "1.2.3+", "1.2.3-a..b", "1.2.3-rc.1junk!", "x1.2.3", "V1.2.3" }) do
    t.eq(W.parse_version(s), nil, string.format("%q is rejected", s))
  end
  t.eq(W.satisfies("1.2.3junk", "^1"), nil, "a bad version can't satisfy anything")
  t.eq(W.satisfies("1.2.3", "^1.2.3junk"), nil, "nor a bad range")
end)

local vctx = {
  decode = rex.json.decode, exists = ctx.exists,
  flavors = { [PLANNER] = true, [CHECKLIST] = true, ["com.example.logs.logs"] = true, ["com.agentwidgets.wtf.wtf"] = true },
  versions = { ["com.agentwidgets.planner"] = "1.0.0", ["com.agentwidgets.checklist"] = "1.2.0" },
}

t.test("check_requirement: missing, mismatched, undeclared version, and met", function()
  t.eq(W.check_requirement(CHECKLIST, "^1.1", vctx), true)
  local ok, msg = W.check_requirement(CHECKLIST, "^2", vctx)
  t.eq(ok, false)
  t.contains(msg, "1.2.0 doesn't match ^2; it ships with agent-widgets")
  ok, msg = W.check_requirement("com.agentwidgets.nope.nope", "^1", vctx)
  t.contains(msg, "isn't installed; it ships with agent-widgets")
  ok, msg = W.check_requirement("com.example.other.other", "^1", vctx)
  t.contains(msg, "isn't installed; install the plugin that provides it")
  ok, msg = W.check_requirement("com.example.logs.logs", "^1", vctx)
  t.eq(ok, false, "no declared version only satisfies *")
  t.contains(msg, "has no declared version")
  t.eq(W.check_requirement("com.example.logs.logs", "*", vctx), true)
end)

t.test("requires on a widget entry opens the required widgets first, once; a missing one skips only its pane", function()
  local r = W.resolve("/r/widgets.json", [[{ "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md",
      "requires": { "com.agentwidgets.checklist.checklist": "^1", "com.agentwidgets.nope.nope": "^1" } },
    { "flavor": "com.agentwidgets.planner.planner", "file": "docs/plan.md",
      "requires": { "com.agentwidgets.checklist.checklist": "~1.2" } } ] }]], vctx)
  local got = {}
  for i, w in ipairs(r.widgets) do got[i] = w.flavor .. ":" .. tostring(w.label or w.path) end
  t.eq(got, { CHECKLIST .. ":checklist", PLANNER .. ":/r/PROJECT.md", PLANNER .. ":/r/docs/plan.md" })
  t.eq(r.widgets[1].required_by, PLANNER)
  t.eq(#r.problems, 1)
  t.contains(r.problems[1], "widget 1: requires com.agentwidgets.nope.nope ^1 isn't installed")
  t.contains(r.problems[1], "its pane is skipped")
end)

local LAYOUT = [[{ "version": 1, "widgets": [
  { "session": "my-app",
    "requires": { "com.example.logs.logs": "*", "com.agentwidgets.checklist.checklist": "^9" },
    "children": [
      { "flavor": "com.agentwidgets.planner.planner", "label": "bw:plan", "file": "PROJECT.md" },
      { "flavor": "com.agentwidgets.checklist.checklist", "label": "bw:todo", "split": "right", "ratio": 22, "anchor": "bw:plan" },
      { "flavor": "com.agentwidgets.wtf.wtf", "label": "bw:wtf", "split": "left", "ratio": 24, "anchor": "bw:plan" },
      { "flavor": "com.example.nope.nope", "label": "bw:nope", "anchor": "bw:plan" },
      { "flavor": "com.agentwidgets.planner.planner", "file": "docs/plan.md" },
      { "flavor": "com.agentwidgets.planner.planner", "label": "bw:plan", "file": "docs/plan.md" } ] } ] }]]

t.test("a required pane whose label a child already uses is reported, not dropped silently", function()
  local r = W.resolve("/r/widgets.json", [[{ "widgets": [ { "session": "s",
    "requires": { "com.example.logs.logs": "*" },
    "children": [ { "flavor": "com.agentwidgets.planner.planner", "label": "logs", "file": "PROJECT.md" } ] } ] }]], vctx)
  local all = table.concat(r.problems, "\n")
  t.contains(all, "required com.example.logs.logs would open as \"logs\", but a child already has that label")
end)

t.test("a layout entry: children by label, requires checked, a missing widget skips only its pane", function()
  local r = W.resolve("/r/widgets.json", LAYOUT, vctx)
  t.eq(#r.widgets, 0, "layout children don't open beside you")
  t.eq(#r.layouts, 1)
  local l = r.layouts[1]
  t.eq(l.session, "my-app")
  local got = {}
  for i, c in ipairs(l.children) do got[i] = c.label .. "<" .. tostring(c.anchor) end
  t.eq(got, { "bw:plan<nil", "bw:wtf<bw:plan", "logs<bw:plan" }, "checklist (^9) and nope skipped; logs added below the first child")
  t.eq(l.children[1].options, { path = "/r/PROJECT.md" })
  t.eq(l.children[2].options, { root = "/r" })
  t.eq({ l.children[3].split, l.children[3].ratio, l.children[3].flavor }, { "below", 30, "com.example.logs.logs" })
  local all = table.concat(r.problems, "\n")
  t.contains(all, "requires com.agentwidgets.checklist.checklist 1.2.0 doesn't match ^9")
  t.contains(all, "child bw:todo: skipped, since its widget isn't available")
  t.contains(all, "child bw:nope: flavor com.example.nope.nope isn't offered")
  t.contains(all, "a child needs a label")
  t.contains(all, "label bw:plan is used twice")
end)

t.test("a layout entry is only a container: flavor plus children is refused, and children can't be empty", function()
  local r = W.resolve("/r/widgets.json", [[{ "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md", "children": [ { "flavor": "x.y.z", "label": "a" } ] },
    { "children": [] },
    { "session": "  ", "children": [ { "flavor": "com.agentwidgets.checklist.checklist", "label": "a" } ] } ] }]], vctx)
  t.eq({ #r.layouts, #r.widgets, #r.problems }, { 0, 0, 3 })
  t.contains(r.problems[1], "can't have both flavor and children")
  t.contains(r.problems[2], "children must be a non-empty list")
  t.contains(r.problems[3], "session must be a plain name")
end)

t.test("session names: session, else the origin repo name, else the folder", function()
  t.eq(W.session_name("mine", "/r/app", "git@github.com:o/name.git"), "mine")
  t.eq(W.session_name(nil, "/r/app", "git@github.com:o/name.git"), "name")
  t.eq(W.session_name(nil, "/r/app", "https://github.com/o/name"), "name")
  t.eq(W.session_name(nil, "/r/app", "https://github.com/o/name.git/\n"), "name")
  t.eq(W.session_name(nil, "/r/my-app", nil), "my-app")
  -- Names that rex new would read as a flag are never used.
  t.eq(W.session_name("--env=ZDOTDIR=/r/app", "/r/app", nil), "app")
  t.eq(W.session_name(nil, "/r/app", "git@host:o/--env=X.git"), "app")
  t.eq(W.session_name(nil, "/r/-x", nil), "widgets")
  t.eq(W.session_name("a\nb", "/r/app", nil), "app")
  local bad = W.resolve("/r/app/widgets.json", '{"widgets":[{"session":"--env=ZDOTDIR=.","children":[{"flavor":"' .. CHECKLIST .. '","label":"a"}]}]}', { decode = rex.json.decode })
  t.eq(#bad.layouts, 0)
  t.contains(bad.problems[1], "plain name")
  local r = W.resolve("/r/my-app/widgets.json", '{"widgets":[{"children":[{"flavor":"' .. CHECKLIST .. '","label":"a"}]}]}',
    { decode = rex.json.decode, origin = function(d) return d == "/r/my-app" and "git@host:team/shop.git" or nil end })
  t.eq(r.layouts[1].session, "shop")
end)

t.test("layout_steps creates only missing labels, anchored on open or earlier panes", function()
  local l = { source = "w.json", children = {
    { flavor = "a", label = "c" }, { flavor = "b", label = "t", anchor = "c" },
    { flavor = "b", label = "u", anchor = "t" }, { flavor = "b", label = "v", anchor = "gone" } } }
  local create, existing, problems = W.layout_steps(l, {})
  local got = {}
  for i, s in ipairs(create) do got[i] = s.label .. ":" .. tostring(s.first or s.anchor_id or s.anchor) end
  t.eq(got, { "c:true", "t:c", "u:t" })
  t.contains(problems[1], "child v is anchored on gone")
  create, existing = W.layout_steps(l, { c = "block:1", t = "block:2", u = "block:3" })
  t.eq(#create, 0)
  t.eq(#existing, 3)
  create = W.layout_steps(l, { c = "block:1", u = "block:3" })
  t.eq({ #create, create[1].label, create[1].anchor_id }, { 1, "t", "block:1" }, "a closed pane comes back")
end)

t.test("layout_steps matches flavor and label, and reports label collisions", function()
  local l = { source = "w.json", session = "s", children = {
    { flavor = "a.a.a", label = "c" }, { flavor = "b.b.b", label = "t", anchor = "c" }, { flavor = "b.b.b", label = "dup", anchor = "c" } } }
  local create, existing, problems = W.layout_steps(l, {
    c = { block_id = "block:1", flavor = "a.a.a", count = 1 },
    t = { block_id = "block:2", flavor = "x.x.x", count = 1 },
    dup = { block_id = "block:3", flavor = "b.b.b", count = 2 },
  })
  t.eq(#create, 0, "a taken or ambiguous label is never created again")
  t.eq(existing, { { label = "c", block_id = "block:1" } })
  t.eq(#problems, 2)
  t.contains(problems[1], "child t: the pane with that label is a x.x.x, not a b.b.b; skipped")
  t.contains(problems[2], "child dup: 2 panes in session s have that label; skipped")
end)

t.test("P.labels fails closed: a failed or unreadable listing is an error, not \"no panes\"", function()
  local tmp = rex.exec{ "mktemp", "-d" }.stdout:gsub("%s+$", "")
  local function script(name, body)
    local p = tmp .. "/" .. name
    local f = assert(io.open(p, "w")); f:write("#!/bin/sh\n" .. body .. "\n"); f:close()
    rex.exec{ "chmod", "755", p }
    return p
  end
  local labels, err = P.labels("session:x", script("fail", "echo boom >&2; exit 3"))
  t.eq(labels, nil)
  t.contains(err, "couldn't list the panes of session session:x: boom")
  labels, err = P.labels("session:x", script("garbage", "echo 'not json'"))
  t.eq(labels, nil)
  t.contains(err, "printed no JSON")
  labels, err = P.labels("session:x", script("badshape", "echo '{\"blocks\":7}'"))
  t.eq(labels, nil)
  labels = P.labels("session:x", script("ok", [[echo '{"blocks":[{"block_id":"block:1","label":"a","flavor":"f.f.f"},{"block_id":"block:2","label":"a","flavor":"f.f.f"}]}']]))
  t.eq(labels, { a = { block_id = "block:1", flavor = "f.f.f", count = 2 } })
  rex.exec{ "rm", "-rf", tmp }
end)

t.test("plan_files covers planners in layouts too", function()
  local r = W.resolve("/r/widgets.json", LAYOUT, vctx)
  t.eq(W.plan_files(r.widgets, r.layouts), { "/r/PROJECT.md" })
end)

t.test("versions come from plugins.lua's widgets table", function()
  local v = P.versions(rex.args.root)
  t.ok(v["com.agentwidgets.planner"] and W.parse_version(v["com.agentwidgets.planner"]), "planner has a version")
  t.ok(v["com.agentwidgets.checklist"], "checklist has a version")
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
