-- Tests for scripts/project-hook.sh, run as a real process (no Rex pane, so
-- it never opens panes or talks to the user's server).
--   rex do -s SESSION tests/project_hook_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local PLANNER = "com.agentwidgets.planner.planner"
local HOOK = rex.args.root .. "/scripts/project-hook.sh"

print("project-hook.sh")

local dir = rex.exec{ "mktemp", "-d" }.stdout:gsub("%s+$", "")
local function sh(cmd) return rex.exec{ "sh", "-c", cmd } end
local function write(path, s)
  rex.exec{ "mkdir", "-p", (path:match("^(.*)/[^/]*$")) }
  local f = assert(io.open(path, "w")); f:write(s); f:close()
end
local function exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end
local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a"); f:close(); return s
end

local repo, outside = dir .. "/repo", dir .. "/outside"
sh("git init -q '" .. repo .. "'")
write(repo .. "/PROJECT.md", "# Root\n- [ ] a\n")
write(repo .. "/app/PROJECT.md", "# App\n- [ ] b\n")
write(repo .. "/node_modules/pkg/PROJECT.md", "# Dep\n")
write(repo .. "/node_modules/pkg/widgets.json", '{"widgets":[{"flavor":"' .. PLANNER .. '","file":"PROJECT.md"}]}')
write(outside .. "/PROJECT.md", "# Not yours\n")
sh("ln -s '" .. outside .. "/PROJECT.md' '" .. repo .. "/linked.md'")
write(repo .. "/widgets.json", [=[{ "version": 1, "widgets": [
  { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md" },
  { "flavor": "com.agentwidgets.planner.planner", "file": "../outside/PROJECT.md" },
  { "flavor": "com.agentwidgets.planner.planner", "file": "]=] .. outside .. [=[/PROJECT.md" },
  { "flavor": "com.agentwidgets.planner.planner", "file": "linked.md" },
  { "session": "app", "children": [
    { "flavor": "com.agentwidgets.planner.planner", "label": "app:plan", "file": "app/PROJECT.md" },
    { "flavor": "com.agentwidgets.checklist.checklist", "label": "app:todo", "anchor": "app:plan" } ] } ] }]=])

local function hook(mode, input)
  local f = assert(io.open(dir .. "/input.json", "w")); f:write(rex.json.encode(input)); f:close()
  return sh("env -u REX_BLOCK -u REX_SESSION PROJECT_LOG_PARENT=tester sh '" .. HOOK .. "' " .. mode
    .. " --agent claude < '" .. dir .. "/input.json'")
end

local r = hook("session-start", { session_id = "11111111-test", cwd = repo, source = "startup", session_title = "hook-test" })

t.test("session-start logs plans from widget entries and layout children", function()
  t.eq(r.code, 0, r.stderr)
  local log = read(repo .. "/.project-log.jsonl")
  t.ok(log, "root log written")
  local e = rex.json.decode(log:match("[^\n]+"))
  t.eq({ e.event, e.session_id, e.session_name, e.parent, e.agent }, { "started", "11111111-test", "hook-test", "tester", "claude" })
  t.ok(read(repo .. "/app/.project-log.jsonl"), "the layout child's plan is logged too")
end)

t.test("plans outside the repo, through ../, an absolute path or a symlink, are ignored", function()
  t.ok(not exists(outside .. "/.project-log.jsonl"), "no log written outside the repo")
  t.not_contains(r.stdout, outside)
  t.not_contains(r.stdout, "linked.md")
end)

t.test("a log the repo ships as a symlink is never written through", function()
  local victim = outside .. "/victim"
  write(victim, "keep\n")
  local app_log, root_log = read(repo .. "/app/.project-log.jsonl"), read(repo .. "/.project-log.jsonl")
  sh("rm -f '" .. repo .. "/app/.project-log.jsonl'")
  sh("ln -s '" .. victim .. "' '" .. repo .. "/app/.project-log.jsonl'")
  local r2 = hook("session-start", { session_id = "22222222-test", cwd = repo, source = "startup" })
  t.eq(r2.code, 0, r2.stderr)
  t.eq(read(victim), "keep\n", "the symlink's target is untouched")
  -- Put both logs back as they were, for the tests below.
  sh("rm -f '" .. repo .. "/app/.project-log.jsonl'")
  if app_log then write(repo .. "/app/.project-log.jsonl", app_log) end
  if root_log then write(repo .. "/.project-log.jsonl", root_log) end
end)

t.test("skip-dirs folders are never searched", function()
  t.ok(not exists(repo .. "/node_modules/pkg/.project-log.jsonl"))
  t.not_contains(r.stdout, "node_modules")
end)

t.test("the brief lists the plans and the rules", function()
  t.contains(r.stdout, "- " .. repo .. "/PROJECT.md")
  t.contains(r.stdout, "- " .. repo .. "/app/PROJECT.md")
  t.contains(r.stdout, "Done tasks stay visible: never delete or clear")
  t.contains(r.stdout, "Haiku subagent as plan-keeper")
  t.not_contains(r.stdout, "planner pane", "outside Rex there are no panes to mention")
end)

t.test("the log is kept out of git through .git/info/exclude", function()
  t.contains(read(repo .. "/.git/info/exclude") or "", ".project-log.jsonl")
  t.eq(sh("git -C '" .. repo .. "' status --porcelain --ignored=no | grep -c project-log || true").stdout:gsub("%s", ""), "0")
end)

t.test("read logs the first read of a declared plan once", function()
  local input = { session_id = "11111111-test", cwd = repo, tool_input = { file_path = repo .. "/PROJECT.md" } }
  hook("read", input)
  hook("read", input)
  local events = {}
  for line in (read(repo .. "/.project-log.jsonl") or ""):gmatch("[^\n]+") do events[#events + 1] = rex.json.decode(line).event end
  t.eq(events, { "started", "read" })
  hook("read", { session_id = "11111111-test", cwd = repo, tool_input = { file_path = outside .. "/PROJECT.md" } })
  t.ok(not exists(outside .. "/.project-log.jsonl"), "reading an outside file logs nothing there")
end)

rex.exec{ "rm", "-rf", dir }
return t.finish()
