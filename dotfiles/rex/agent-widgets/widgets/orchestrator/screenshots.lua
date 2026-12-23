-- Screenshot scenes for the Project orchestrator. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/orchestrator/screenshots.lua root="$PWD" out=widgets/orchestrator/screenshots
-- No agent really starts: the "running" scene records shell panes that
-- sleep, as a just-opened team looks. The live demo's screenshots, with real
-- agents, are in the README.
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")
local RT = require("scripts.lib.agents_rt")

local FLAVOR = "com.agentwidgets.orchestrator.orchestrator"
local COLS, ROWS = 96, 16

local function sh(cmd)
  local r = rex.exec({ "sh", "-c", cmd })
  return ((r and r.stdout) or ""):gsub("%s+$", "")
end
local function write(path, s)
  local f = assert(io.open(path, "w")); f:write(s); f:close()
end

local tmp = sh("mktemp -d")
local repo = tmp .. "/webshop"
sh("mkdir -p " .. repo .. "/agents && git -C " .. repo .. " init -q")
for _, name in ipairs({ "orchestrator", "reviewer", "integrator" }) do
  sh("cp " .. rex.args.root .. "/widgets/orchestrator/templates/" .. name .. ".md " .. repo .. "/agents/")
end
write(repo .. "/widgets.json", rex.json.encode({ version = 1, widgets = {}, agents = {
  { role = "orchestrator", title = "Project orchestrator", prompt = "agents/orchestrator.md", max = 1, autostart = true, permissionMode = "auto" },
  { role = "reviewer", title = "Code reviewer", prompt = "agents/reviewer.md", max = 3, autostart = true, permissionMode = "auto", reportsTo = "orchestrator" },
  { role = "integrator", title = "Integrator", prompt = "agents/integrator.md", max = 1, permissionMode = "auto", reportsTo = "orchestrator" },
} }))

local windows = {}
local function wait_for(b, text)
  for _ = 1, 120 do
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text .. ":\n" .. b:format{}.content)
end

local function shot(b, name, rows)
  rex.sleep(0.3)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = COLS, rows = rows or ROWS, title = "Project orchestrator" }))
  f:close()
  print("wrote " .. path)
end

local function keys(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

local function new_pane(rows)
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = { path = repo .. "/widgets.json" } } })
  windows[#windows + 1] = w.window_id
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = COLS, rows = rows or ROWS }
  return b
end

-- 1. A new repo: nothing has started, and the prompts wait for approval.
local b = new_pane()
wait_for(b, "0/3")
shot(b, "needs-approval")

-- 2. Reviewing the prompts before approving them.
b:resize{ columns = COLS, rows = 22 }
keys(b, "shift+a")
wait_for(b, "press A again")
shot(b, "prompts", 22)

-- 3. A running team: the orchestrator and two reviewers, with their reports.
local env = { rex = rex, session_id = rex.session_id, home = os.getenv("HOME") or "" }
local p = RT.project(repo .. "/widgets.json", env)
RT.approve(p, env)
local now = os.time()
local function pane(label)
  local w = assert(rex.session.new_window{ focus = false, window_label = label, layout = rex.layout.block{
    flavor = "com.superlogical.terminal.shell", label = label, options = { command = { "sleep", "600" }, cwd = tmp } } })
  windows[#windows + 1] = w.window_id
  return w
end
local recs = {}
local function rec(role, n, name, sid, live, state, note)
  local r = { role = role, n = n, name = name, cli = "claude", sessionId = sid, cwd = repo,
    createdAt = "2026-12-23T09:12:00Z", lastOpenedAt = "2026-12-23T14:02:00Z", openedTs = now, state = state or "active", note = note }
  if live then local w = pane("agent: " .. name); r.block_id, r.window_id = w.block_ids[1], w.window_id end
  recs[#recs + 1] = r
end
rec("reviewer", 1, "reviewer", "1f0c9a4e-6b2d-4c11-9e1a-7d3f2b8c5a01", false, "archived", "archived 1f0c9a4e and started fresh")
rec("orchestrator", 1, "orchestrator", "6045b5c6-76fa-491d-ab9d-10334ce66985", true)
rec("reviewer", 1, "reviewer", "1a7a72a2-ce7d-4430-ab69-f55d91359176", true)
rec("reviewer", 2, "reviewer-2", "88f2026b-5ce2-4354-9e30-bf85759d3e6c", true)
rec("integrator", 1, "integrator", "abfeb573-8ef6-4f77-8a86-c89dfef111a7", false)
write(repo .. "/.agents/sessions.json", rex.json.encode({ version = 1, repo_id = p.repo_id, repo = repo, sessions = recs }))
local today = os.date("!%Y-%m-%d")
local lines = {
  { "14:02", "orchestrator", "orchestrator", "status", "up; 3 tasks open in PROJECT.md, handing feat/cart-totals to reviewer" },
  { "14:05", "reviewer", "reviewer", "status", "reviewing feat/cart-totals" },
  { "14:06", "reviewer", "reviewer-2", "status", "reviewing feat/search-index" },
  { "14:21", "reviewer", "reviewer-2", "finding", "search: index rebuild races the writer (indexer.go:88)" },
  { "14:24", "reviewer", "reviewer", "done", "feat/cart-totals approved with 2 fixes (a1b2c3d); sent to integrator" },
  { "14:25", "orchestrator", "orchestrator", "blocked", "integrator isn't running; start it to merge feat/cart-totals" },
}
local out = {}
for i, l in ipairs(lines) do
  out[i] = rex.json.encode({ time = today .. "T" .. l[1] .. ":00Z", role = l[2], session = l[3], kind = l[4], text = l[5], refs = {} })
end
write(repo .. "/.agents/reports.jsonl", table.concat(out, "\n") .. "\n")

local t = new_pane()
wait_for(t, "2/3")
keys(t, "j")
wait_for(t, "agent: reviewer-2")
shot(t, "running")

-- 4. The reports view.
keys(t, "tab")
wait_for(t, "[reports]")
shot(t, "reports")

-- 5. The sessions view: archived sessions stay listed.
keys(t, "tab")
wait_for(t, "archived")
shot(t, "sessions", 12)

-- The approval went to ~/.local/state (the pane reads it there); remove it.
local ap = RT.approval_path(p, env)
if ap then os.remove(ap) end
for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
sh("rm -rf " .. tmp)
return nil
