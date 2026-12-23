-- Tests for scripts/widgets-open.sh, run as a real process against the
-- throwaway server (scripts/test.sh passes rex= and sock=).
--   rex do -s SESSION tests/widgets_open_test.lua root="$PWD" rex=/path/to/rex sock=/path/to.sock
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local PLANNER = "com.agentwidgets.planner.planner"

print("widgets-open.sh")

if not (rex.args.rex and rex.args.sock) then
  print("  skip  needs rex= and sock= (run it through scripts/test.sh)")
  return t.finish()
end

local dir = rex.exec{ "mktemp", "-d" }.stdout:gsub("%s+$", "")
local function write(path, s, mode)
  local f = assert(io.open(path, "w")); f:write(s); f:close()
  if mode then rex.exec{ "chmod", mode, path } end
end
rex.exec{ "mkdir", "-p", dir .. "/repo/sub" }
write(dir .. "/repo/PROJECT.md", "# Root\n- [ ] a\n")
write(dir .. "/repo/sub/PROJECT.md", "# Sub\n- [ ] b\n")
write(dir .. "/repo/widgets.json", '{"version":1,"widgets":['
  .. '{"flavor":"' .. PLANNER .. '","file":"PROJECT.md","label":"plan"},'
  .. '{"flavor":"' .. PLANNER .. '","file":"sub/PROJECT.md","label":"plan-sub"}]}')
-- REX for the script: this test's server, never the user's.
local wrapper = dir .. "/rex"
write(wrapper, "#!/bin/sh\nexec '" .. rex.args.rex .. "' -S 'unix://" .. rex.args.sock .. "' --autostart=false \"$@\"\n", "755")

-- Run the opener with a clean Rex environment: the server was started from
-- a shell that may itself be inside Rex.
local function open(extra_env, target)
  local argv = { "env", "-u", "REX_BLOCK", "-u", "REX_SESSION", "REX=" .. wrapper }
  for _, e in ipairs(extra_env or {}) do argv[#argv + 1] = e end
  for _, a in ipairs({ "sh", rex.args.root .. "/scripts/widgets-open.sh", target or (dir .. "/repo") }) do argv[#argv + 1] = a end
  return rex.exec(argv)
end

-- Planner blocks showing a file under dir, across every session. Asked
-- through the CLI: inside this long-running script, session.list_blocks
-- didn't show blocks that another process had just created (seen with Rex
-- 1.1.0-preview.2), and rex.block() reaches only this script's session.
local function cli(...)
  local argv = { wrapper }
  for _, a in ipairs({ ... }) do argv[#argv + 1] = a end
  local r = rex.exec(argv)
  if not r or r.code ~= 0 then return nil end
  return rex.json.decode(r.stdout)
end

local function planners()
  local out = {}
  for _, s in ipairs((cli("ls", "--json") or {}).sessions or {}) do
    for _, b in ipairs((cli("block", "ls", "-s", s.session_id, "--json") or {}).blocks or {}) do
      if b.flavor == PLANNER then
        local got = cli("block", "call", "-s", s.session_id, "-b", b.block_id, "get")
        if type(got) == "table" and type(got.path) == "string" and got.path:sub(1, #dir) == dir then
          out[#out + 1] = { block_id = b.block_id, path = got.path, session_id = s.session_id, window_id = b.window_id }
        end
      end
    end
  end
  return out
end

t.test("without REX_BLOCK, a second run opens nothing new", function()
  local r1 = open()
  t.eq(r1.code, 0, "first run: " .. r1.stdout .. r1.stderr)
  t.eq(#planners(), 2, "first run opened both plans")
  local r2 = open()
  t.eq(r2.code, 0, "second run: " .. r2.stdout .. r2.stderr)
  t.contains(r2.stdout, "already in block:")
  t.not_contains(r2.stdout, "opened")
  t.eq(#planners(), 2, "still two panes")
end)

t.test("both runs plan and open in the same session", function()
  local ps = planners()
  t.eq(ps[1].session_id, ps[2].session_id)
end)

-- The server already had this test's own session (listed first) when the
-- opener ran: it must not take that one, but the session named after the repo.
t.test("without REX_BLOCK or REX_SESSION, it uses the repo's session, not the first listed", function()
  local ps = planners()
  local label
  for _, s in ipairs((cli("ls", "--json") or {}).sessions or {}) do
    if s.session_id == ps[1].session_id then label = s.label end
  end
  t.eq(label, "repo")
  t.ok(ps[1].session_id ~= rex.session_id, "not the test's own session")
end)

t.test("a repo folder name that isn't a plain name never reaches rex new: it uses \"widgets\"", function()
  local function labels()
    local out = {}
    for _, s in ipairs((cli("ls", "--json") or {}).sessions or {}) do out[#out + 1] = s.label end
    return out
  end
  for _, bad in ipairs({ "--keep-open", "-s", "my repo", ".hidden", string.rep("a", 65) }) do
    local d = dir .. "/bad/" .. bad
    rex.exec{ "mkdir", "-p", "--", d }
    write(d .. "/PROJECT.md", "# Bad\n- [ ] x\n")
    write(d .. "/widgets.json", '{"widgets":[{"flavor":"' .. PLANNER .. '","file":"PROJECT.md"}]}')
    local r = open(nil, d)
    t.eq(r.code, 0, bad .. ": " .. r.stdout .. r.stderr)
    for _, l in ipairs(labels()) do
      t.ok(l ~= bad and l:sub(1, 1) ~= "-", "no session named " .. string.format("%q", l))
    end
  end
  local found = false
  for _, l in ipairs(labels()) do if l == "widgets" then found = true end end
  t.ok(found, "they opened in the session \"widgets\"")
  local ok64 = string.rep("b", 64)
  local d = dir .. "/bad/" .. ok64
  rex.exec{ "mkdir", "-p", d }
  write(d .. "/PROJECT.md", "# Ok\n- [ ] x\n")
  write(d .. "/widgets.json", '{"widgets":[{"flavor":"' .. PLANNER .. '","file":"PROJECT.md"}]}')
  t.eq(open(nil, d).code, 0)
  found = false
  for _, l in ipairs(labels()) do if l == ok64 then found = true end end
  t.ok(found, "a plain 64-character name is used as it is")
end)

t.test("REX_SESSION picks the session", function()
  local s = assert(cli("new", "widgets-open-target", "--json"))
  local sid = s.session_id
  t.ok(sid, "a session id came back")
  local r = open({ "REX_SESSION=" .. sid })
  t.eq(r.code, 0, r.stdout .. r.stderr)
  local here = 0
  for _, p in ipairs(planners()) do if p.session_id == sid then here = here + 1 end end
  t.eq(here, 2, "both plans opened in REX_SESSION: " .. r.stdout .. r.stderr)
  r = open({ "REX_SESSION=" .. sid })
  t.not_contains(r.stdout, "opened")
end)

t.test("--which prints the planner showing a file, and fails when none does", function()
  local want
  for _, p in ipairs(planners()) do if p.path == dir .. "/repo/PROJECT.md" then want = p end end
  t.ok(want, "the root plan is open")
  local argv = { "env", "-u", "REX_BLOCK", "REX=" .. wrapper, "REX_SESSION=" .. want.session_id,
    "sh", rex.args.root .. "/scripts/widgets-open.sh", "--which", dir .. "/repo/PROJECT.md" }
  local r = rex.exec(argv)
  t.eq({ r.code, (r.stdout:gsub("%s+$", "")) }, { 0, want.block_id })
  write(dir .. "/repo/OTHER.md", "# Other\n")
  argv[#argv] = dir .. "/repo/OTHER.md"
  r = rex.exec(argv)
  t.eq({ r.code, r.stdout }, { 1, "" })
end)

-- Layout entries: their own session, panes by label.
rex.exec{ "mkdir", "-p", dir .. "/layout" }
write(dir .. "/layout/PROJECT.md", "# Layout\n- [ ] c\n")
write(dir .. "/layout/widgets.json", [[{ "version": 1, "widgets": [
  { "session": "wl-layout",
    "requires": { "com.agentwidgets.nope.nope": "^1" },
    "children": [
      { "flavor": "com.agentwidgets.planner.planner", "label": "lt:plan", "file": "PROJECT.md" },
      { "flavor": "com.agentwidgets.checklist.checklist", "label": "lt:todo", "split": "right", "ratio": 30, "anchor": "lt:plan",
        "options": { "title": "todo" } },
      { "flavor": "com.agentwidgets.nope.nope", "label": "lt:nope", "anchor": "lt:plan" },
      { "flavor": "com.agentwidgets.checklist.checklist", "label": "lt:after", "anchor": "lt:nope" } ] } ] }]])

local function layout_blocks()
  local sid
  for _, s in ipairs((cli("ls", "--json") or {}).sessions or {}) do
    if s.label == "wl-layout" then sid = s.session_id end
  end
  if not sid then return nil end
  local labels, flavors = {}, {}
  for _, b in ipairs((cli("block", "ls", "-s", sid, "--json") or {}).blocks or {}) do
    labels[#labels + 1] = b.label
    flavors[b.label] = b.flavor
  end
  table.sort(labels)
  return sid, labels, flavors
end

t.test("a layout entry creates its session and only its panes, replacing the default shell", function()
  local r = open(nil, dir .. "/layout")
  t.eq(r.code, 0, r.stdout .. r.stderr)
  t.contains(r.stdout, "created  session wl-layout")
  t.contains(r.stderr, "requires com.agentwidgets.nope.nope ^1 isn't installed")
  t.contains(r.stderr, "child lt:after is anchored on lt:nope")
  local sid, labels, flavors = layout_blocks()
  t.ok(sid, "session wl-layout exists")
  t.eq(labels, { "lt:plan", "lt:todo" }, "no stray shell, nope and after skipped")
  t.eq(flavors["lt:todo"], "com.agentwidgets.checklist.checklist")
end)

t.test("opening a layout twice creates nothing", function()
  local before = select(2, layout_blocks())
  local r = open(nil, dir .. "/layout")
  t.eq(r.code, 0, r.stdout .. r.stderr)
  t.not_contains(r.stdout, "opened")
  t.not_contains(r.stdout, "created")
  t.contains(r.stdout, "open     wl-layout/lt:plan (already in block:")
  local sessions = 0
  for _, s in ipairs((cli("ls", "--json") or {}).sessions or {}) do if s.label == "wl-layout" then sessions = sessions + 1 end end
  t.eq(sessions, 1, "one session")
  t.eq(select(2, layout_blocks()), before)
end)

t.test("a pane the user closed comes back, anchored on the open ones", function()
  local sid = layout_blocks()
  local todo
  for _, b in ipairs((cli("block", "ls", "-s", sid, "--json") or {}).blocks or {}) do
    if b.label == "lt:todo" then todo = b.block_id end
  end
  rex.exec{ wrapper, "block", "close", "-s", sid, todo }
  t.eq(select(2, layout_blocks()), { "lt:plan" })
  local r = open(nil, dir .. "/layout")
  t.eq(r.code, 0, r.stdout .. r.stderr)
  t.contains(r.stdout, "opened   wl-layout/lt:todo")
  t.not_contains(r.stdout, "lt:plan in")
  t.eq(select(2, layout_blocks()), { "lt:plan", "lt:todo" })
end)

t.test("when the layout session's panes can't be listed, the layout is skipped, not rebuilt", function()
  -- A rex that fails only `block ls`: everything else goes to the test server.
  local flaky = dir .. "/flaky-rex"
  write(flaky, "#!/bin/sh\n[ \"$1 $2\" = 'block ls' ] && { echo 'listing failed' >&2; exit 1; }\nexec '" .. wrapper .. "' \"$@\"\n", "755")
  local before = select(2, layout_blocks())
  local r = rex.exec{ "env", "-u", "REX_BLOCK", "-u", "REX_SESSION", "REX=" .. flaky,
    "sh", rex.args.root .. "/scripts/widgets-open.sh", dir .. "/layout" }
  t.contains(r.stderr, "layout wl-layout skipped: couldn't list the panes of session")
  t.not_contains(r.stdout, "opened")
  t.eq(select(2, layout_blocks()), before, "no pane was created again")
end)

t.test("--dry-run lists the layout's steps and opens nothing", function()
  local argv = { "env", "-u", "REX_BLOCK", "-u", "REX_SESSION", "REX=" .. wrapper, "sh", rex.args.root .. "/scripts/widgets-open.sh", "--dry-run", dir .. "/layout" }
  local r = rex.exec(argv)
  local plan = rex.json.decode(r.stdout)
  t.eq(plan.layouts[1].session, "wl-layout")
  t.eq(#plan.layouts[1].create, 0)
  t.eq(#plan.layouts[1].existing, 2)
  t.eq(plan.plan_files, { dir .. "/layout/PROJECT.md" })
end)

do
  local sid = layout_blocks()
  if sid then
    for _, w in ipairs((cli("window", "ls", "-s", sid, "--json") or {}).windows or {}) do
      rex.exec{ wrapper, "window", "close", "-s", sid, w.window_id }
    end
  end
end

-- Close what we opened.
local closed = {}
for _, p in ipairs(planners()) do
  if not closed[p.window_id] then
    closed[p.window_id] = true
    rex.exec{ wrapper, "window", "close", "-s", p.session_id, p.window_id }
  end
end
rex.exec{ "rm", "-rf", dir }
return t.finish()
