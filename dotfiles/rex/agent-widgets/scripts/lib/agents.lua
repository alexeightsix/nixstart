-- Standing agents ("automated prompts") declared in widgets.json.
--
-- Pure functions, with no Rex calls and no file access, so
-- tests/agents_test.lua can check them. The runtime half, which reads files,
-- lists live sessions and opens tabs, is scripts/lib/agents_rt.lua. It is used
-- by scripts/agents-open.lua (the opener and the SessionStart hook) and by the
-- Project orchestrator widget (widgets/orchestrator).
--
-- widgets.json:
--
--   { "version": 1,
--     "widgets": [ ... ],
--     "agentNamePrefix": "demo-",                     optional, default ""
--     "agents": [
--       { "role": "orchestrator",                     required, [a-z0-9-], unique
--         "title": "Project orchestrator",            optional
--         "prompt": "agents/orchestrator.md",         required, inside the repo
--         "max": 1,                                   optional, default 1
--         "autostart": true,                          optional: false (default), true (1) or a count
--         "cli": "claude",                            claude (default), codex or gemini
--         "model": "opus",                            optional
--         "permissionMode": "auto",                   optional, claude only
--         "reportsTo": null }                         optional role name
--     ] }
--
-- Everything the agents keep lives in a gitignored .agents/ beside widgets.json:
--   id              the repo's UUID
--   sessions.json   one record per role instance (see M.new_record)
--   reports.jsonl   reports from the agents (see M.parse_reports)
--   transcripts/    symlinks to each instance's transcript

local M = {}

M.CLIS = { claude = true, codex = true, gemini = true }
M.PERMISSION_MODES = { default = true, acceptEdits = true, plan = true, auto = true, bypassPermissions = true, dontAsk = true }
M.REPORT_KINDS = { status = true, finding = true, done = true, blocked = true }
M.STATE_DIR = ".agents"
M.MAX_LIMIT = 9

function M.dirname(path)
  return path:match("^(.*)/[^/]*$") or "."
end

function M.normalize(path)
  local abs = path:sub(1, 1) == "/"
  local out = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      if #out > 0 and out[#out] ~= ".." then out[#out] = nil
      elseif not abs then out[#out + 1] = ".." end
    elseif part ~= "." then
      out[#out + 1] = part
    end
  end
  local s = table.concat(out, "/")
  if abs then return "/" .. s end
  return s == "" and "." or s
end

-- True when path is dir or inside it (both normalized, absolute).
function M.inside(path, dir)
  return path == dir or path:sub(1, #dir + 1) == dir .. "/"
end

---------------------------------------------------------------------------
-- Declarations
---------------------------------------------------------------------------

-- Resolve the agents section of a decoded widgets.json.
--   json_path  the file's absolute path (prompts resolve against its folder)
--   cfg        the decoded table
--   ctx        { exists = function(path) -> bool } (optional)
-- Returns { dir, prefix, agents = { agent... }, problems = { "msg"... } }.
-- A bad entry is skipped with a problem; the others still resolve. An agent:
--   { role, title, prompt (absolute), prompt_rel, max, autostart (integer),
--     cli, model, permissionMode, reportsTo }
function M.resolve(json_path, cfg, ctx)
  ctx = ctx or {}
  local dir = M.dirname(json_path)
  local res = { dir = dir, prefix = "", agents = {}, problems = {}, by_role = {} }
  local function problem(msg) res.problems[#res.problems + 1] = json_path .. ": " .. msg end
  if type(cfg) ~= "table" then return res end
  if cfg.agentNamePrefix ~= nil then
    if type(cfg.agentNamePrefix) ~= "string" or not cfg.agentNamePrefix:match("^[a-z0-9-]*$") then
      problem("agentNamePrefix must use only a-z, 0-9 and -; ignored")
    else
      res.prefix = cfg.agentNamePrefix
    end
  end
  if cfg.agents == nil then return res end
  if type(cfg.agents) ~= "table" then
    problem("agents must be a list")
    return res
  end
  for i, a in ipairs(cfg.agents) do
    local where = "agent " .. i
    local function bad(msg) problem(where .. ": " .. msg .. "; skipped") end
    if type(a) ~= "table" then
      bad("isn't an object")
    elseif type(a.role) ~= "string" or not a.role:match("^[a-z0-9][a-z0-9-]*$") then
      bad("role must be a name of a-z, 0-9 and -")
    elseif res.by_role[a.role] then
      bad("role " .. a.role .. " is declared twice")
    elseif type(a.prompt) ~= "string" or a.prompt == "" then
      bad("role " .. a.role .. " needs a prompt file")
    elseif a.cli ~= nil and not M.CLIS[a.cli] then
      bad("cli " .. tostring(a.cli) .. " isn't supported (claude, codex or gemini)")
    elseif a.max ~= nil and not (type(a.max) == "number" and a.max == math.floor(a.max)
        and a.max >= 1 and a.max <= M.MAX_LIMIT) then
      bad("max must be a whole number from 1 to " .. M.MAX_LIMIT)
    elseif a.permissionMode ~= nil and not M.PERMISSION_MODES[a.permissionMode] then
      bad("permissionMode " .. tostring(a.permissionMode) .. " isn't a Claude permission mode")
    elseif a.reportsTo ~= nil and a.reportsTo ~= false and type(a.reportsTo) ~= "string" then
      bad("reportsTo must be a role name")
    -- A model name starts with a letter or digit, so it can never read as a flag.
    elseif a.model ~= nil and (type(a.model) ~= "string" or not a.model:match("^[%w][%w%.%-_%[%]]*$")) then
      bad("model must be a model name")
    else
      local prompt = a.prompt:sub(1, 1) == "/" and M.normalize(a.prompt) or M.normalize(dir .. "/" .. a.prompt)
      local max = math.floor(tonumber(a.max) or 1)
      local auto = 0
      if a.autostart == true then auto = 1
      elseif type(a.autostart) == "number" then auto = math.max(0, math.floor(a.autostart)) end
      -- Confined by the real path too (ctx.realpath), so a symlink in the
      -- repo can't point a prompt at, say, ~/.aws/credentials.
      local real = ctx.realpath and ctx.realpath(prompt)
      local real_dir = ctx.realpath and ctx.realpath(dir)
      if not M.inside(prompt, dir) then
        bad("prompt " .. a.prompt .. " is outside the repo")
      elseif ctx.exists and not ctx.exists(prompt) then
        bad("prompt " .. prompt .. " doesn't exist")
      elseif ctx.realpath and not (real and real_dir and M.inside(real, real_dir)) then
        bad("prompt " .. a.prompt .. " resolves outside the repo (" .. tostring(real) .. ")")
      else
        local agent = {
          role = a.role, title = type(a.title) == "string" and a.title or a.role,
          prompt = prompt, prompt_rel = prompt:sub(#dir + 2), prompt_real = real or prompt,
          max = max, autostart = math.min(auto, max), cli = a.cli or "claude",
          model = a.model, permissionMode = a.permissionMode,
          reportsTo = type(a.reportsTo) == "string" and a.reportsTo or nil,
        }
        res.agents[#res.agents + 1] = agent
        res.by_role[a.role] = agent
      end
    end
  end
  for _, a in ipairs(res.agents) do
    if a.reportsTo and not res.by_role[a.reportsTo] then
      problem("agent " .. a.role .. " reports to " .. a.reportsTo .. ", which isn't declared; it will report only to the file")
      a.reportsTo = nil
    end
  end
  return res
end

---------------------------------------------------------------------------
-- Names and paths
---------------------------------------------------------------------------

-- Session name of instance n of a role: prefix .. role, then -n for n > 1.
function M.name(prefix, role, n)
  return (prefix or "") .. role .. ((n or 1) > 1 and ("-" .. n) or "")
end

function M.tab_label(name)
  return "agent: " .. name
end

-- The folder Claude Code keeps a cwd's transcripts in: every character that
-- isn't a letter or digit becomes "-".
function M.claude_slug(cwd)
  return (cwd:gsub("[^%w]", "-"))
end

function M.transcript_path(claude_dir, cli, cwd, session_id)
  if cli ~= "claude" or not session_id then return nil end
  return claude_dir .. "/projects/" .. M.claude_slug(cwd) .. "/" .. session_id .. ".jsonl"
end

-- Claude Code trusts a folder when its trust prompt was accepted there
-- (projects[path].hasTrustDialogAccepted in ~/.claude.json). Only the exact
-- folder counts: a repo inside a trusted folder still asks (checked with
-- Claude Code on 2026-12-23), so nothing is assumed from parents.
--   trusted: { [path] = true }
function M.is_trusted(dir, trusted)
  return trusted[dir] == true
end

-- Which folder agents run in: the repo root, and only once a person has
-- trusted it in Claude Code. Nothing here answers or sidesteps Claude's
-- "trust this folder" prompt (no --add-dir from a trusted folder, no
-- settings that pre-grant the repo): the person accepts it once, themselves.
function M.choose_cwd(repo, trusted)
  if M.is_trusted(repo, trusted) then return repo end
  return nil
end

---------------------------------------------------------------------------
-- Records (.agents/sessions.json)
---------------------------------------------------------------------------

-- now = { iso = "2026-12-23T10:00:00Z", ts = epoch seconds }
function M.new_record(agent, prefix, n, session_id, cwd, now)
  return {
    role = agent.role, n = n, name = M.name(prefix, agent.role, n), cli = agent.cli,
    sessionId = session_id, cwd = cwd, createdAt = now.iso, lastOpenedAt = now.iso,
    openedTs = now.ts, state = "active",
  }
end

-- The active record of (role, n), if any.
function M.active_record(records, role, n)
  for _, r in ipairs(records) do
    if r.role == role and r.n == n and r.state ~= "archived" then return r end
  end
  return nil
end

function M.archive(record, now, why)
  record.state = "archived"
  record.archivedAt = now
  record.note = why
  record.block_id, record.window_id = nil, nil
end

---------------------------------------------------------------------------
-- Status: what runs now
---------------------------------------------------------------------------

-- live = {
--   sessions = { [session_id] = { name, status, cwd, pid } },  live agent sessions
--   names    = { [name] = { session_id, cwd } },                live sessions by name
--   blocks   = { [block_id] = { label, window_id } },          blocks in the Rex session
--   labels   = { [label] = block_id },                         block labels in the Rex session
--   now      = epoch seconds
-- }
-- An instance runs when its recorded session is live. Claude sessions are
-- visible (~/.claude/sessions), so a Claude pane whose session isn't live
-- is "exited" (its shell stays open) once STARTUP_GRACE has passed since it
-- was opened; before that it is "starting" and counts as running. Codex and
-- Gemini sessions aren't visible, so their pane existing means running.
M.STARTUP_GRACE = 90

function M.instance_state(rec, live)
  local s = rec.sessionId and live.sessions[rec.sessionId]
  if s then return s.status or "running", true end
  if rec.block_id and live.blocks[rec.block_id] then
    if rec.cli ~= "claude" then return "open", true end
    if (live.now or 0) - (rec.openedTs or 0) < M.STARTUP_GRACE then return "starting", true end
    return "exited", false
  end
  return "stopped", false
end

-- Per role: { agent, running = count, instances = { { n, name, record, state, running } } }.
function M.status(decl, records, live)
  local out = {}
  for _, a in ipairs(decl.agents) do
    local row = { agent = a, running = 0, instances = {} }
    for n = 1, a.max do
      local rec = M.active_record(records, a.role, n)
      local inst = { n = n, name = M.name(decl.prefix, a.role, n), record = rec, state = "none", running = false }
      if rec then inst.state, inst.running = M.instance_state(rec, live) end
      if inst.running then row.running = row.running + 1 end
      row.instances[n] = inst
    end
    -- Instances above max (max was lowered) still count while they run.
    for _, rec in ipairs(records) do
      if rec.role == a.role and rec.state ~= "archived" and rec.n > a.max then
        local st, on = M.instance_state(rec, live)
        if on then
          row.running = row.running + 1
          row.instances[#row.instances + 1] = { n = rec.n, name = rec.name, record = rec, state = st, running = true }
        end
      end
    end
    out[#out + 1] = row
  end
  return out
end

---------------------------------------------------------------------------
-- Planning a start
---------------------------------------------------------------------------

-- Decide how to open one instance of a role.
--   opts = { n = wanted instance or nil (first free), fresh = start over,
--            transcript_exists = function(record) -> bool,
--            new_id = function() -> uuid, cwd = default cwd, now = timestamp }
-- Returns an action, or nil and why:
--   { kind = "resume"|"fresh", agent, n, name, record, archived = old record or nil, note }
-- Rules: never more than max running; never a second session for a role
-- instance that can be resumed; never a name that belongs to someone else.
function M.plan_start(decl, row, records, live, opts)
  local a = row.agent
  if row.running >= a.max then
    return nil, a.role .. " already has " .. row.running .. " of " .. a.max .. " running"
  end
  local n = opts.n
  if n then
    if n < 1 or n > a.max then return nil, a.role .. " has instances 1 to " .. a.max .. ", not " .. n end
    if row.instances[n] and row.instances[n].running then return nil, M.name(decl.prefix, a.role, n) .. " is already running" end
  else
    for k = 1, a.max do
      if not row.instances[k].running then n = k break end
    end
  end
  local name = M.name(decl.prefix, a.role, n)
  local rec = M.active_record(records, a.role, n)
  -- A live session or tab with this name that isn't ours: don't take its name.
  local other = live.names[name]
  if other and not (rec and rec.sessionId == other.session_id) then
    return nil, "a session named " .. name .. " is already running elsewhere (" .. tostring(other.cwd) .. "); set agentNamePrefix in widgets.json"
  end
  local blk = live.labels[M.tab_label(name)]
  if blk and not (rec and rec.block_id == blk) then
    return nil, "a pane named \"" .. M.tab_label(name) .. "\" already exists in this Rex session; set agentNamePrefix in widgets.json"
  end
  local action = { agent = a, n = n, name = name }
  if rec and not opts.fresh then
    local valid = M.valid_session_id(rec.sessionId)
    if valid and opts.transcript_exists(rec) then
      action.kind, action.record = "resume", rec
      return action
    end
    action.archived = rec
    if valid then
      action.note = "the transcript of " .. rec.sessionId .. " is gone; started fresh"
    elseif rec.sessionId then
      action.note = "the session ID recorded for " .. name .. " isn't a UUID; started fresh"
    else
      action.note = "no session ID was recorded for " .. name .. "; started fresh"
    end
  elseif rec and opts.fresh then
    action.archived = rec
    action.note = "archived " .. tostring(rec.sessionId) .. " and started fresh"
  end
  action.kind = "fresh"
  local sid = (a.cli == "codex") and nil or opts.new_id()
  action.record = M.new_record(a, decl.prefix, n, sid, opts.cwd, opts.now)
  return action
end

-- The instances autostart should open: for each role with autostart k, the
-- first k instances that aren't running.
function M.plan_autostart(decl, status)
  local want = {}
  for _, row in ipairs(status) do
    local a = row.agent
    for n = 1, a.autostart do
      if not row.instances[n].running then want[#want + 1] = { row = row, n = n } end
    end
  end
  return want
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------

-- The first prompt a fresh agent gets: who it is, where its job is, and the
-- defaults for reporting. The role's prompt file comes first: the pointer
-- only fills in what it doesn't say, and never overrides it.
function M.pointer(decl, a, name, repo)
  local to = a.reportsTo and M.name(decl.prefix, a.reportsTo, 1)
  local parts = {
    "You are the standing " .. a.title .. " agent for the repo " .. repo .. " (role " .. a.role .. ", session name " .. name .. ").",
    "Your standing instructions are in " .. a.prompt .. ": read that file now and follow it.",
    "Where that file says otherwise, it wins over anything below.",
    "Reports file: " .. repo .. "/" .. M.STATE_DIR .. "/reports.jsonl. Unless your instructions say otherwise, append one JSON line per report, as "
      .. '{"time":"<ISO 8601 UTC>","role":"' .. a.role .. '","session":"' .. name .. '","kind":"status|finding|done|blocked","text":"...","refs":[]}.',
  }
  if to then
    parts[#parts + 1] = "You report to the session named " .. to .. ": unless your instructions say otherwise, also send it each report with SendMessage."
  end
  return table.concat(parts, " ")
end

-- Session IDs go on a command line (--resume <id>), so only a UUID is taken
-- from sessions.json; anything else (say "--dangerously-...") is no ID.
function M.valid_session_id(id)
  return type(id) == "string" and id:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end

-- argv for an action. repo is the folder holding widgets.json, which is also
-- the cwd: agents get no other folder (no --add-dir), see M.choose_cwd.
function M.command(decl, action, repo)
  local a, rec = action.agent, action.record
  local argv
  if a.cli == "claude" then
    argv = { "claude" }
    if a.permissionMode then argv[#argv + 1] = "--permission-mode"; argv[#argv + 1] = a.permissionMode end
    if a.model then argv[#argv + 1] = "--model=" .. a.model end   -- one argument: never a separate value
    argv[#argv + 1] = "-n"; argv[#argv + 1] = action.name
    if action.kind == "resume" then
      argv[#argv + 1] = "--resume"; argv[#argv + 1] = rec.sessionId
    else
      argv[#argv + 1] = "--session-id"; argv[#argv + 1] = rec.sessionId
      argv[#argv + 1] = M.pointer(decl, a, action.name, repo)
    end
  elseif a.cli == "gemini" then
    argv = { "gemini" }
    if a.model then argv[#argv + 1] = "--model=" .. a.model end   -- one argument: never a separate value
    if action.kind == "resume" then
      argv[#argv + 1] = "--resume"; argv[#argv + 1] = rec.sessionId
    else
      argv[#argv + 1] = "--session-id"; argv[#argv + 1] = rec.sessionId
      argv[#argv + 1] = "-i"; argv[#argv + 1] = M.pointer(decl, a, action.name, repo)
    end
  elseif a.cli == "codex" then
    argv = { "codex" }
    if a.model then argv[#argv + 1] = "--model=" .. a.model end   -- one argument: never a separate value
    if action.kind == "resume" then
      argv[#argv + 1] = "resume"; argv[#argv + 1] = rec.sessionId
    else
      argv[#argv + 1] = M.pointer(decl, a, action.name, repo)
    end
  else
    return nil, "cli " .. tostring(a.cli) .. " isn't supported"
  end
  return argv
end


-- What a person approves, as one string to hash: the repo's absolute folder,
-- and for every role and instance the exact command a fresh start runs (so
-- the start prompt, title, model, permission mode and names are all in it)
-- and the prompt file's text. texts = { [role] = prompt text } — the text
-- that was shown, or that is on disk now. The session ID is a placeholder:
-- it is minted at start.
M.SESSION_PLACEHOLDER = "00000000-0000-4000-8000-000000000000"

function M.fingerprint_material(decl, dir, texts)
  local parts = { "agentwidgets approval v2", "repo=" .. dir, "prefix=" .. (decl.prefix or "") }
  for _, a in ipairs(decl.agents) do
    parts[#parts + 1] = table.concat({ "role=" .. a.role, "max=" .. a.max, "autostart=" .. a.autostart,
      "cli=" .. a.cli, "prompt=" .. a.prompt_rel }, "|")
    for n = 1, a.max do
      local action = { kind = "fresh", agent = a, n = n, name = M.name(decl.prefix, a.role, n),
                       record = { sessionId = M.SESSION_PLACEHOLDER } }
      local argv = M.command(decl, action, dir, false)
      parts[#parts + 1] = "argv[" .. n .. "]=" .. (argv and M.shell_join(argv) or "?")
    end
    parts[#parts + 1] = "text=" .. tostring(texts[a.role] or "")
  end
  return table.concat(parts, "\n\0\n")
end
function M.shell_quote(s)
  s = tostring(s)
  if s:match("^[%w%-_%./=:@,+]+$") then return s end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

function M.shell_join(argv)
  local out = {}
  for i, s in ipairs(argv) do out[i] = M.shell_quote(s) end
  return table.concat(out, " ")
end

---------------------------------------------------------------------------
-- Reports (.agents/reports.jsonl)
---------------------------------------------------------------------------

-- Parse reports.jsonl: one JSON object per line,
--   { time, role, session, kind = status|finding|done|blocked, text, refs }.
-- Lines that aren't JSON objects with a role and text are skipped and counted.
function M.parse_reports(text, decode)
  local out, bad = {}, 0
  for line in (text or ""):gmatch("[^\n]+") do
    if line:match("%S") then
      local ok, r = pcall(decode, line)
      if ok and type(r) == "table" and type(r.role) == "string" and r.text ~= nil then
        local kind = M.REPORT_KINDS[r.kind] and r.kind or "status"
        out[#out + 1] = {
          time = type(r.time) == "string" and r.time or "", role = r.role,
          session = type(r.session) == "string" and r.session or r.role,
          kind = kind, text = tostring(r.text), refs = type(r.refs) == "table" and r.refs or {},
        }
      else
        bad = bad + 1
      end
    end
  end
  return out, bad
end

-- Reports for a role (or all) at or after since (ISO 8601 strings compare in order).
function M.filter_reports(reports, role, since, limit)
  local out = {}
  for _, r in ipairs(reports) do
    if (not role or r.role == role) and (not since or r.time >= since) then out[#out + 1] = r end
  end
  if limit and #out > limit then
    local cut = {}
    for i = #out - limit + 1, #out do cut[#cut + 1] = out[i] end
    out = cut
  end
  return out
end

function M.last_by_role(reports)
  local last = {}
  for _, r in ipairs(reports) do last[r.role] = r end
  return last
end

function M.report_line(time, role, session, kind, text, refs, encode)
  return encode({ time = time, role = role, session = session, kind = kind, text = text, refs = refs or {} })
end

return M
