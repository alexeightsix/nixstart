-- The runtime half of standing agents: files, live sessions, Rex tabs.
--
-- Used by scripts/agents-open.lua (`rex do`, from the opener and the
-- SessionStart hook) and by the Project orchestrator widget (a plugin). Both
-- have `rex.exec`, `rex.call` and `rex.json`. The pure rules are in
-- scripts/lib/agents.lua.
--
--   local RT = require("scripts.lib.agents_rt")
--   local p = RT.project("/repo/widgets.json", env)   -- decl, records, problems
--   RT.open(p, env, { role = "reviewer" })              -- start or resume one
--   RT.autostart(p, env)                                -- what the opener does
--
-- env = { rex = rex, session_id = Rex session to open tabs in,
--         home = "$HOME" }   (tests also set claude_dir, claude_json, wrap_argv)

local lib_prefix = (... or "scripts.lib.agents_rt"):gsub("agents_rt$", "")
local A = require(lib_prefix .. "agents")

local RT = {}

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

local function write_atomic(path, text)
  local tmp = path .. ".tmp." .. tostring(os.time()) .. tostring(math.random(100000))
  local f, err = io.open(tmp, "w")
  if not f then return nil, err end
  f:write(text)
  f:close()
  local ok, rerr = os.rename(tmp, path)
  if not ok then os.remove(tmp) return nil, rerr end
  return true
end

RT.read, RT.exists = read, exists

function RT.now()
  return { iso = os.date("!%Y-%m-%dT%H:%M:%SZ"), ts = os.time() }
end

local function exec(env, argv)
  local r = env.rex.exec(argv)
  return r or {}
end

function RT.new_id(env)
  local s = read("/proc/sys/kernel/random/uuid")
  if s and s:match("%x") then return (s:gsub("%s", "")) end
  local r = exec(env, { "uuidgen" })
  return ((r.stdout or ""):gsub("%s", ""):lower())
end

---------------------------------------------------------------------------
-- Finding projects
---------------------------------------------------------------------------

local SKIP = { ".git", "node_modules", ".direnv", ".venv", "venv", "target", "dist", "build", "result", ".cache", "vendor", "__pycache__", ".agents" }

-- Every widgets.json under dir (sorted), skipping build and VCS folders.
function RT.find_configs(env, dir)
  local argv = { "find", dir, "(" }
  for i, d in ipairs(SKIP) do
    if i > 1 then argv[#argv + 1] = "-o" end
    argv[#argv + 1] = "-name"; argv[#argv + 1] = d
  end
  for _, v in ipairs({ ")", "-prune", "-o", "-type", "f", "-name", "widgets.json", "-print" }) do argv[#argv + 1] = v end
  local out = {}
  for line in (exec(env, argv).stdout or ""):gmatch("[^\n]+") do out[#out + 1] = line end
  table.sort(out)
  return out
end

---------------------------------------------------------------------------
-- State: .agents/
---------------------------------------------------------------------------

-- Keep .agents/ out of git without touching tracked files.
local function exclude_state(env, dir)
  local r = exec(env, { "git", "-C", dir, "rev-parse", "--path-format=absolute", "--git-path", "info/exclude" })
  local ex = (r.stdout or ""):gsub("%s+$", "")
  if r.code ~= 0 or ex == "" then return end
  local top = (exec(env, { "git", "-C", dir, "rev-parse", "--show-toplevel" }).stdout or ""):gsub("%s+$", "")
  local rel = "/" .. A.STATE_DIR .. "/"
  if top ~= "" and A.inside(dir, top) and dir ~= top then rel = dir:sub(#top + 1) .. "/" .. A.STATE_DIR .. "/" end
  local cur = read(ex) or ""
  for line in cur:gmatch("[^\n]+") do if line == rel then return end end
  exec(env, { "mkdir", "-p", A.dirname(ex) })
  local f = io.open(ex, "a")
  if f then
    if cur ~= "" and cur:sub(-1) ~= "\n" then f:write("\n") end
    f:write(rel, "\n")
    f:close()
  end
end

-- Load a project: its declaration, its repo id and its session records.
-- Creates .agents/ (and the repo id) on first use.
function RT.project(json_path, env)
  local dir = A.dirname(json_path)
  local p = { json_path = json_path, dir = dir, state_dir = dir .. "/" .. A.STATE_DIR, problems = {} }
  local text = read(json_path)
  local ok, cfg = pcall(env.rex.json.decode, text or "")
  if not ok or type(cfg) ~= "table" then
    p.problems[1] = json_path .. ": isn't valid JSON"
    p.decl = { dir = dir, prefix = "", agents = {}, problems = {}, by_role = {} }
    p.records = {}
    return p
  end
  p.decl = A.resolve(json_path, cfg, { exists = exists })
  for _, m in ipairs(p.decl.problems) do p.problems[#p.problems + 1] = m end
  p.records = {}
  if #p.decl.agents == 0 then return p end
  exec(env, { "mkdir", "-p", p.state_dir .. "/transcripts" })
  exclude_state(env, dir)
  local id = (read(p.state_dir .. "/id") or ""):gsub("%s", "")
  if id == "" then
    id = RT.new_id(env)
    write_atomic(p.state_dir .. "/id", id .. "\n")
  end
  p.repo_id = id
  RT.load_records(p, env)
  return p
end

function RT.load_records(p, env)
  local text = read(p.state_dir .. "/sessions.json")
  local ok, data = pcall(env.rex.json.decode, text or "")
  p.records = (ok and type(data) == "table" and type(data.sessions) == "table") and data.sessions or {}
  return p.records
end

function RT.save_records(p, env)
  local list = p.records
  if #list == 0 then list = env.rex.json.array and env.rex.json.array() or {} end
  return write_atomic(p.state_dir .. "/sessions.json",
    env.rex.json.encode({ version = 1, repo_id = p.repo_id, repo = p.dir, sessions = list }) .. "\n")
end

-- A lock so two openers (two sessions starting at once) can't both start a
-- role. mkdir is atomic; a lock older than 60 s is stale.
function RT.lock(p, env)
  local dir = p.state_dir .. "/lock"
  for _ = 1, 50 do
    if exec(env, { "mkdir", dir }).code == 0 then return true end
    local r = exec(env, { "find", dir, "-maxdepth", "0", "-mmin", "+1" })
    if (r.stdout or ""):match("%S") then exec(env, { "rmdir", dir }) end
    exec(env, { "sleep", "0.1" })
  end
  return nil, "couldn't lock " .. dir
end

function RT.unlock(p, env)
  exec(env, { "rmdir", p.state_dir .. "/lock" })
end

---------------------------------------------------------------------------
-- Live state
---------------------------------------------------------------------------

-- Claude Code's folder (~/.claude, or $CLAUDE_CONFIG_DIR) and its config
-- file (~/.claude.json); env.claude_dir and env.claude_json override them.
function RT.claude_dir(env)
  return env.claude_dir or os.getenv("CLAUDE_CONFIG_DIR") or (env.home .. "/.claude")
end

function RT.claude_json(env)
  if env.claude_json then return env.claude_json end
  local d = os.getenv("CLAUDE_CONFIG_DIR")
  return d and (d .. "/.claude.json") or (env.home .. "/.claude.json")
end

-- Live Claude Code sessions, from ~/.claude/sessions/<pid>.json, keeping
-- those whose process is still running.
function RT.claude_sessions(env)
  local dir = RT.claude_dir(env) .. "/sessions"
  local out = {}
  local r = exec(env, { "find", dir, "-maxdepth", "1", "-name", "*.json" })
  for path in (r.stdout or ""):gmatch("[^\n]+") do
    local pid = path:match("/(%d+)%.json$")
    if pid and exists("/proc/" .. pid .. "/stat") then
      local ok, s = pcall(env.rex.json.decode, read(path) or "")
      if ok and type(s) == "table" and s.sessionId then
        out[#out + 1] = { session_id = s.sessionId, name = s.name, status = s.status, cwd = s.cwd, pid = tonumber(pid) }
      end
    end
  end
  return out
end

-- The Rex session that holds a block.
function RT.session_of_block(env, block_id)
  local sessions = env.rex.call("session.list", {}) or {}
  for _, s in ipairs(sessions.sessions or {}) do
    local l = env.rex.call("session.list_blocks", { session_id = s.session_id }) or {}
    for _, b in ipairs(l.blocks or {}) do
      if b.block_id == block_id then return s.session_id end
    end
  end
  return nil
end

-- What runs now. With env.session_id (scripts run with `rex do`), every
-- block in that Rex session, so a same-named pane that isn't ours is seen.
-- Without it (the orchestrator plugin, whose connection isn't attached to a
-- session), each recorded block is checked by ID.
function RT.live(env, records)
  local live = { sessions = {}, names = {}, blocks = {}, labels = {}, now = os.time() }
  for _, s in ipairs(RT.claude_sessions(env)) do
    live.sessions[s.session_id] = s
    if s.name and s.name ~= "" then live.names[s.name] = s end
  end
  if env.session_id then
    local l = env.rex.call("session.list_blocks", { session_id = env.session_id }) or {}
    for _, b in ipairs(l.blocks or {}) do
      live.blocks[b.block_id] = { label = b.label, window_id = b.window_id }
      if b.label then live.labels[b.label] = b.block_id end
    end
  else
    for _, r in ipairs(records or {}) do
      if r.block_id and r.state ~= "archived" and env.rex.block(r.block_id) then
        live.blocks[r.block_id] = { label = "agent: " .. tostring(r.name), window_id = r.window_id }
      end
    end
  end
  return live
end

function RT.transcript_exists(env, rec)
  if rec.cli == "claude" then
    local p = A.transcript_path(RT.claude_dir(env), rec.cli, rec.cwd, rec.sessionId)
    return p ~= nil and exists(p)
  end
  -- Codex and Gemini keep transcripts in their own stores; trust the record.
  return rec.sessionId ~= nil
end

-- Folders Claude Code trusts, from ~/.claude.json.
function RT.trusted(env)
  local out = {}
  local ok, cfg = pcall(env.rex.json.decode, read(RT.claude_json(env)) or "")
  if ok and type(cfg) == "table" and type(cfg.projects) == "table" then
    for path, v in pairs(cfg.projects) do
      if type(v) == "table" and v.hasTrustDialogAccepted == true then out[path] = true end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Status and actions
---------------------------------------------------------------------------

function RT.status(p, env, live)
  return A.status(p.decl, p.records, live or RT.live(env, p.records))
end

local function link_transcript(p, env, rec)
  local t = A.transcript_path(RT.claude_dir(env), rec.cli, rec.cwd, rec.sessionId)
  if not t then return end
  exec(env, { "ln", "-sfn", t, p.state_dir .. "/transcripts/" .. rec.name .. "-" .. rec.sessionId .. ".jsonl" })
end

local function close_window(env, window_id)
  if not window_id then return end
  if env.session_id then
    env.rex.call("session.close_window", { session_id = env.session_id, window_id = window_id })
  else
    env.rex.session.close_window{ window_id = window_id }
  end
end

local function focus_window(env, window_id)
  if env.session_id then
    env.rex.call("session.focus_window", { session_id = env.session_id, window_id = window_id })
  else
    -- The plugin has no session to call it in; the CLI finds the window's.
    env.rex.exec({ env.rex_bin or "rex", "window", "focus", window_id })
  end
end

-- The repo moved (or its old folder is gone): a session made in the old repo
-- folder resumes from the new one. Claude files transcripts by folder, so
-- copy the transcript to the new folder's project directory first.
local function follow_move(p, env, rec)
  if exists(rec.cwd .. "/.") then return true end
  local cwd = RT.agent_cwd(p, env)
  if not cwd then return nil, "the folder " .. rec.cwd .. " is gone" end
  if rec.cli == "claude" then
    local from = A.transcript_path(RT.claude_dir(env), "claude", rec.cwd, rec.sessionId)
    local to = A.transcript_path(RT.claude_dir(env), "claude", cwd, rec.sessionId)
    if from ~= to and not exists(to) then
      exec(env, { "mkdir", "-p", A.dirname(to) })
      local r = exec(env, { "cp", "-p", from, to })
      if r.code ~= 0 then return nil, "couldn't copy the transcript to " .. to end
    end
  end
  rec.movedFrom, rec.cwd = rec.cwd, cwd
  return true
end

-- The shell line a tab runs: the agent with its identity in the environment,
-- through a login shell (so PATH finds it), then a shell that stays open.
function RT.tab_command(p, action, argv)
  local envs = {
    "AGENTWIDGETS_ROLE=" .. action.agent.role,
    "AGENTWIDGETS_AGENT=" .. action.name,
    "AGENTWIDGETS_PROJECT=" .. p.json_path,
  }
  local line = { "env" }
  for _, e in ipairs(envs) do line[#line + 1] = e end
  for _, a in ipairs(argv) do line[#line + 1] = a end
  return A.shell_join(line) .. '; exec "$SHELL" -l'
end

-- Open the tab for a planned action, and record it.
local function launch(p, env, action, live)
  if action.kind == "resume" then
    local ok, merr = follow_move(p, env, action.record)
    if not ok then return nil, merr end
  end
  local cwd = action.record.cwd
  local add_dir = not A.inside(p.dir, cwd)
  local argv, err = A.command(p.decl, action, p.dir, add_dir)
  if not argv then return nil, err end
  if not exists(cwd .. "/.") then return nil, "the folder " .. cwd .. " is gone" end
  -- A Claude pane whose agent exited: close its leftover shell first.
  local old = action.record.block_id and live.blocks[action.record.block_id]
  if old then close_window(env, old.window_id) end
  -- Tests swap the agent for a stub (env.wrap_argv); the result still shows the real command.
  local run_argv = env.wrap_argv and env.wrap_argv(argv, action) or argv
  local label = A.tab_label(action.name)
  local shell = os.getenv("SHELL") or "/bin/sh"
  -- No pcall: plugins may not call the Rex API inside one. new_window returns nil, err.
  local w, werr = env.rex.session.new_window{
    session_id = env.session_id, window_label = label, focus = false,
    layout = env.rex.layout.block{
      flavor = "com.superlogical.terminal.shell", label = label,
      options = { command = { shell, "-lc", RT.tab_command(p, action, run_argv) }, cwd = cwd },
    },
  }
  if type(w) ~= "table" or not w.window_id then
    return nil, "couldn't open a tab: " .. tostring(werr or "no window")
  end
  local rec = action.record
  local now = RT.now()
  rec.window_id, rec.block_id = w.window_id, w.block_ids and w.block_ids[1]
  rec.lastOpenedAt, rec.openedTs = now.iso, now.ts
  if action.archived then A.archive(action.archived, now.iso, action.note) end
  if action.kind == "fresh" then p.records[#p.records + 1] = rec end
  link_transcript(p, env, rec)
  return { kind = action.kind, role = action.agent.role, n = action.n, name = action.name,
           session_id = rec.sessionId, cwd = cwd, window_id = rec.window_id, block_id = rec.block_id,
           note = action.note, command = A.shell_join(argv) }
end

-- Plan one start (without launching): the action and the cwd it would use.
local function plan_one(p, env, live, status_rows, role, opts)
  local row
  for _, r in ipairs(status_rows) do if r.agent.role == role then row = r end end
  if not row then return nil, "no agent role " .. string.format("%q", tostring(role)) .. " is declared in " .. p.json_path end
  local cwd, why = RT.agent_cwd(p, env)
  if not cwd then return nil, why end
  return A.plan_start(p.decl, row, p.records, live, {
    n = opts.n, fresh = opts.fresh, now = RT.now(), cwd = cwd,
    new_id = function() return RT.new_id(env) end,
    transcript_exists = function(rec) return RT.transcript_exists(env, rec) end,
  })
end

-- The folder agents of this project run in: the repo, once Claude trusts
-- it. Recorded per session, so resuming always uses the folder the session
-- was made in (and its transcript folder under ~/.claude/projects).
function RT.agent_cwd(p, env)
  local cwd = A.choose_cwd(p.dir, RT.trusted(env))
  if cwd then return cwd end
  return nil, "Claude Code doesn't trust " .. p.dir .. " yet, so an agent started there would stop at the "
    .. "\"trust this folder\" prompt. Run claude once in " .. p.dir .. " (or a folder above it) and accept the prompt, then start again."
end

---------------------------------------------------------------------------
-- Approval: a person sees the prompts before any agent starts
---------------------------------------------------------------------------

-- A fingerprint of what agents would run: each role's settings and the
-- contents of its prompt file. Any change needs a new approval.
function RT.fingerprint(p, env)
  local parts = {}
  for _, a in ipairs(p.decl.agents) do
    parts[#parts + 1] = table.concat({ a.role, a.cli, a.model or "", a.permissionMode or "", a.max, a.autostart,
      a.reportsTo or "", p.decl.prefix, a.prompt_rel }, "|")
    parts[#parts + 1] = read(a.prompt) or ""
  end
  local tmp = p.state_dir .. "/.fingerprint"
  local f = io.open(tmp, "w")
  if not f then return nil end
  f:write(table.concat(parts, "\n\0\n"))
  f:close()
  local r = exec(env, { "sha256sum", tmp })
  os.remove(tmp)
  return (r.stdout or ""):match("^(%x+)")
end

-- { approved = bool, fingerprint, approved_at, changed = bool (approved before, since changed) }
function RT.approval(p, env)
  local fp = RT.fingerprint(p, env)
  local ok, a = pcall(env.rex.json.decode, read(p.state_dir .. "/approved.json") or "")
  if not ok or type(a) ~= "table" then return { approved = false, fingerprint = fp } end
  return { approved = fp ~= nil and a.fingerprint == fp, fingerprint = fp, approved_at = a.at,
           changed = a.fingerprint ~= fp }
end

-- Only the orchestrator pane calls this, from a person's key press.
function RT.approve(p, env)
  local fp = RT.fingerprint(p, env)
  if not fp then return nil, "couldn't fingerprint the prompts" end
  write_atomic(p.state_dir .. "/approved.json", env.rex.json.encode({ fingerprint = fp, at = RT.now().iso }) .. "\n")
  return true
end

local function not_approved(p, a)
  return (a.changed and "the agents' prompts or settings changed since they were approved" or "the agents' prompts haven't been approved yet")
    .. "; review them in the Project orchestrator pane and press A (" .. p.json_path .. ")"
end

-- Start or resume one instance. opts = { role, n?, fresh?, dry_run? }.
function RT.open(p, env, opts)
  if not opts.dry_run then
    local ap = RT.approval(p, env)
    if not ap.approved then return nil, not_approved(p, ap) end
  end
  local okl, lerr = RT.lock(p, env)
  if not okl then return nil, lerr end
  RT.load_records(p, env)
  local live = RT.live(env, p.records)
  local action, err = plan_one(p, env, live, A.status(p.decl, p.records, live), opts.role, opts)
  local res
  if action and opts.dry_run then
    local argv = A.command(p.decl, action, p.dir, not A.inside(p.dir, action.record.cwd))
    res = { kind = action.kind, role = action.agent.role, n = action.n, name = action.name,
            session_id = action.record.sessionId, cwd = action.record.cwd, note = action.note,
            command = argv and A.shell_join(argv), dry_run = true }
  elseif action then
    res, err = launch(p, env, action, live)
    if res then RT.save_records(p, env) end
  end
  RT.unlock(p, env)
  return res, err
end

-- Open every autostart instance that isn't running. Returns
-- { opened = { result... }, running = { name... }, problems = { msg... } }.
function RT.autostart(p, env, opts)
  opts = opts or {}
  local out = { opened = {}, running = {}, problems = {} }
  for _, m in ipairs(p.problems) do out.problems[#out.problems + 1] = m end
  if #p.decl.agents == 0 then return out end
  local live = RT.live(env, p.records)
  for _, row in ipairs(A.status(p.decl, p.records, live)) do
    for _, inst in ipairs(row.instances) do
      if inst.running then out.running[#out.running + 1] = inst.name end
    end
  end
  local wanted = A.plan_autostart(p.decl, A.status(p.decl, p.records, live))
  if #wanted > 0 and not opts.dry_run then
    local ap = RT.approval(p, env)
    if not ap.approved then
      out.problems[#out.problems + 1] = not_approved(p, ap)
      out.needs_approval = true
      return out
    end
  end
  for _, w in ipairs(wanted) do
    local res, err = RT.open(p, env, { role = w.row.agent.role, n = w.n, dry_run = opts.dry_run })
    if res then out.opened[#out.opened + 1] = res
    else out.problems[#out.problems + 1] = err end
  end
  return out
end

-- Stop an instance: close its tab. The record stays active, so the next
-- start resumes the same session.
function RT.stop(p, env, role, n)
  RT.load_records(p, env)
  local rec = A.active_record(p.records, role, n or 1)
  if not rec then return nil, "no session is recorded for " .. A.name(p.decl.prefix, role, n or 1) end
  local live = RT.live(env, p.records)
  local blk = rec.block_id and live.blocks[rec.block_id]
  if not blk then return nil, rec.name .. " has no open pane" end
  close_window(env, blk.window_id)
  return { role = role, n = n or 1, name = rec.name, session_id = rec.sessionId, closed = blk.window_id }
end

-- Focus an instance's tab.
function RT.focus(p, env, role, n)
  local rec = A.active_record(p.records, role, n or 1)
  local live = RT.live(env, p.records)
  local blk = rec and rec.block_id and live.blocks[rec.block_id]
  if not blk then return nil, A.name(p.decl.prefix, role, n or 1) .. " has no open pane" end
  focus_window(env, blk.window_id)
  return { name = rec.name, window_id = blk.window_id, block_id = rec.block_id }
end

-- Reports from .agents/reports.jsonl.
function RT.reports(p, env)
  local text = read(p.state_dir .. "/reports.jsonl")
  return A.parse_reports(text or "", env.rex.json.decode)
end

function RT.append_report(p, env, r)
  local f, err = io.open(p.state_dir .. "/reports.jsonl", "a")
  if not f then return nil, err end
  f:write(A.report_line(r.time or RT.now().iso, r.role, r.session or r.role, r.kind or "status", r.text, r.refs, env.rex.json.encode), "\n")
  f:close()
  return true
end

return RT
