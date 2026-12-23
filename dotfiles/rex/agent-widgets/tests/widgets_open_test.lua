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
