-- Screenshot scenes for the project planner. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/planner/screenshots.lua root="$PWD" out=widgets/planner/screenshots
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")

local FLAVOR = "com.agentwidgets.planner.planner"

local dir = rex.exec{ "mktemp", "-d" }.stdout:gsub("%s+$", "")
local function write(path, s) local f = assert(io.open(path, "w")); f:write(s); f:close() end

local function wait_for(b, text)
  for _ = 1, 100 do
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text .. ":\n" .. b:format{}.content)
end

local function keys(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

-- A plan file plus its session log, in its own folder.
local function plan(name, text, log)
  local d = dir .. "/" .. name
  rex.exec{ "mkdir", "-p", d }
  write(d .. "/PROJECT.md", text)
  if log then
    local now, lines = os.time(), {}
    for i, e in ipairs(log) do
      lines[i] = rex.json.encode{
        time = "t", ts = now - e.ago, agent = e.agent, session_id = e.id, session_name = e.name or "",
        parent = e.parent or "user", cwd = d, event = e.event, plan = d .. "/PROJECT.md",
      }
    end
    write(d .. "/.project-log.jsonl", table.concat(lines, "\n") .. "\n")
  end
  return d .. "/PROJECT.md"
end

local function scene(name, path, cols, rows, steps, expect)
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = { path = path } } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols, rows = rows }
  wait_for(b, "PLAN")
  if steps then steps(b) end
  wait_for(b, expect)
  rex.sleep(0.3)
  local html = b:format{ format = "html" }.content
  local out = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(out, "w"))
  f:write(svg.render(html, { columns = cols, rows = rows, title = "Project planner" }))
  f:close()
  rex.session.close_window{ window_id = w.window_id }
  print("wrote " .. out)
end

local RELEASE = [[
# Planner widget v1

The planner shows PROJECT.md files live in a Rex pane.

## Build
- [x] Parse PROJECT.md task lists
- [x] Write status changes back to the file
- [~] Poll the file for outside edits
  - [x] Keep item ids across reloads
  - [ ] Debounce bursts of writes
- [!] Resume Gemini sessions: needs a login

## Ship
- [ ] Screenshots
- [ ] Docs for people and agents
- [ ] Announce in #tools
]]

local SESSIONS = {
  { agent = "claude", id = "9c41e2d0-77aa-4b51-9f1e-0d6a7e3c2b10", name = "planner", parent = "test-92", event = "read", ago = 40 },
  { agent = "claude", id = "9c41e2d0-77aa-4b51-9f1e-0d6a7e3c2b10", name = "planner", parent = "test-92", event = "started", ago = 95 },
  { agent = "codex", id = "019b4c2e-5a1f-7d33-8e0a-3f2b1c9d8e7f", event = "resumed", ago = 3600 * 3 + 120 },
  { agent = "gemini", id = "5be0c7a2-1d4e-4f6a-b8c9-2e3f4a5b6c7d", event = "started", ago = 86400 * 2 + 600 },
}
-- The log is oldest first on disk; the pane shows it newest first.
local function oldest_first(t)
  local r = {}
  for i = #t, 1, -1 do r[#r + 1] = t[i] end
  return r
end

-- 1. A plan in progress, with the agent sessions that worked on it.
scene("in-progress", plan("release", RELEASE, oldest_first(SESSIONS)), 100, 20,
  function(b) keys(b, "j", "j") end, "Poll the file")

-- 2. Driven by an agent through methods: statuses change in the file.
scene("agent-driven", plan("agent", [[
# Fix login redirect loop

## Investigate
- [ ] Reproduce with an expired session cookie
- [ ] Find where /login redirects back to itself

## Fix
- [ ] Write a failing test
- [ ] Fix the redirect check in auth middleware
- [ ] Run the auth test suite
]], oldest_first{
  { agent = "claude", id = "3f2a91c4-0b8e-4c1d-a6f7-5e9d8c7b6a50", name = "login-fix", parent = "user", event = "started", ago = 300 },
}), 100, 16, function(b)
  b:call("check", { text = "reproduce" })
  b:call("check", { text = "find where" })
  b:call("set_status", { text = "write a failing", status = "doing" })
  b:call("add", { text = "Open a pull request", section = "Ship", status = "blocked" })
end, "Open a pull request")

-- 3. The sessions panel focused, after trying to resume one that is gone.
scene("resume-gone", plan("resume", RELEASE, oldest_first(SESSIONS)), 100, 20,
  function(b) keys(b, "tab", "j", "j", "enter") end, "no longer exists")

-- 4. A narrow pane: the sessions go below the plan.
scene("narrow", plan("narrow", [[
# Docs site

## Content
- [x] Getting started
- [~] API reference
- [ ] Recipes
]], {
  { agent = "codex", id = "019b4c2e-5a1f-7d33-8e0a-3f2b1c9d8e7f", event = "started", ago = 120 },
  { agent = "claude", id = "3f2a91c4-0b8e-4c1d-a6f7-5e9d8c7b6a50", name = "docs", event = "read", ago = 20 },
}), 56, 16, nil, "API reference")

-- 5. Adding a task with the a key.
scene("add-task", plan("add", [[
# Groceries

- [ ] Oat milk
- [x] Eggs
- [ ] Sourdough
]]), 72, 12, function(b)
  keys(b, "j", "a")
  wait_for(b, "New task")
  b:input{ parts = { { text = "Lemons" } } }
end, "Lemons")

rex.exec{ "rm", "-rf", dir }
