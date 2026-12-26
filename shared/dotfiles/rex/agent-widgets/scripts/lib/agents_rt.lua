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
local F = require(lib_prefix .. "find_program")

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

-- Every command by absolute path (find_program.lua): in the orchestrator
-- plugin the PATH is the Rex service's, which can be bare (no sh, git,
-- uuidgen or rex on it). A missing program comes back as code 127.
local function exec(env, argv)
  local r, err = F.default():run(env.rex.exec, argv)
  return r or { code = 127, stdout = "", stderr = tostring(err or "") }
end

-- The resolved, absolute path of an existing file or folder, or nil.
function RT.realpath(env, path)
  local r = exec(env, { "realpath", "-e", "--", path })
  if r.code ~= 0 then return nil end
  local s = (r.stdout or ""):gsub("\n$", "")
  return s ~= "" and s or nil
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

-- What the user's login shell finds for `name`, the way an agent tab runs it:
-- the last line `$SHELL -lc 'command -v NAME'` prints (a path), or nil when
-- it finds nothing. nil, "no shell" when $SHELL is unset or not absolute.
-- Hits are kept; a miss is asked again after LOGIN_MISS_TTL seconds (the
-- orchestrator refreshes every 2 seconds, and a login shell is slow).
local LOGIN_MISS_TTL = 30
local login_seen = {}
function RT.login_find(env, name, shell)
  if shell == nil then shell = os.getenv("SHELL") end
  if type(shell) ~= "string" or shell:sub(1, 1) ~= "/" then return nil, "no shell" end
  local key = shell .. "\0" .. name
  local seen = login_seen[key]
  if seen and (seen.hit or os.time() - seen.at < LOGIN_MISS_TTL) then return seen.hit end
  local r = env.rex.exec({ shell, "-lc", "command -v " .. F.quote_word(name) }, { timeout = 20 })
  local hit
  if type(r) == "table" and r.code == 0 then
    for line in (r.stdout or ""):gmatch("[^\n]+") do
      line = line:gsub("^%s+", ""):gsub("%s+$", "")
      if line ~= "" then hit = line end
    end
  end
  login_seen[key] = { hit = hit, at = os.time() }
  return hit
end

-- Where each agent CLI the project declares (claude, codex, gemini) is found,
-- in p.clis (false: not found). Tabs run the CLI by name through the user's
-- login shell, so that is where it is looked up: one the Rex service's PATH
-- lacks is fine when the login shell finds it. A CLI the login shell can't
-- find is a problem: say so rather than open tabs that fail.
-- Without an absolute $SHELL, the finder (server PATH, then the usual dirs)
-- decides.
function RT.check_clis(p, env)
  p.clis = {}
  local shell = os.getenv("SHELL")
  for _, a in ipairs(p.decl.agents) do
    local cli = a.cli or "claude"
    if p.clis[cli] == nil then
      local hit, why = RT.login_find(env, cli, shell)
      if why == "no shell" then
        p.clis[cli] = F.find(cli) or false
        if not p.clis[cli] then
          p.problems[#p.problems + 1] = F.message(cli) .. ", and $SHELL isn't set to a login shell: tabs for "
            .. a.role .. " can't start it"
        end
      else
        p.clis[cli] = hit or false
        if not hit then
          -- Tabs would fail even when the finder knows a path: say where it is.
          local elsewhere = F.find(cli)
          p.problems[#p.problems + 1] = cli .. " isn't found by your login shell (" .. shell .. " -lc 'command -v "
            .. cli .. "')" .. (elsewhere and (", though it is at " .. elsewhere) or "")
            .. ": tabs for " .. a.role .. " can't start it"
        end
      end
    end
  end
end

-- Load a project: its declaration, its repo id and its session records.
-- Creates .agents/ (and the repo id) on first use.
function RT.project(json_path, env)
  -- The physical path: Claude files trust and transcripts by it.
  json_path = RT.realpath(env, json_path) or json_path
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
  p.decl = A.resolve(json_path, cfg, { exists = exists, realpath = function(x) return RT.realpath(env, x) end })
  for _, m in ipairs(p.decl.problems) do p.problems[#p.problems + 1] = m end
  p.records = {}
  if #p.decl.agents == 0 then return p end
  RT.check_clis(p, env)
  -- .agents/ is local state. If git tracks any of it, a clone could ship
  -- forged records or reports, so nothing starts until it's untracked.
  local tracked = (exec(env, { "git", "-C", dir, "ls-files", "--", A.STATE_DIR }).stdout or ""):gsub("%s+$", "")
  if tracked ~= "" then
    p.tracked = tracked
    p.problems[#p.problems + 1] = json_path .. ": git tracks files in " .. A.STATE_DIR .. "/ (" .. tracked:gsub("\n", ", ")
      .. "); agents won't start until they're removed from git (git rm -r --cached " .. A.STATE_DIR .. ")"
  end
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
-- role. The lock is a folder (mkdir is atomic) holding "owner": the pid of
-- the process that took it and a token. It is broken only when that process
-- is dead, or when it is this very process and the token isn't one this
-- process holds (a lock leaked by an error). Breaking renames the folder to a
-- unique name first, so two breakers can't both remove a fresh lock.
local held = {}    -- lock folder -> token, for this process

function RT.pid(env)
  if not RT._pid then RT._pid = tonumber((exec(env, { "sh", "-c", "echo $PPID" }).stdout or ""):match("%d+")) end
  return RT._pid
end

local function lock_owner(dir)
  local s = read(dir .. "/owner") or ""
  local pid, token, at = s:match("^(%d+) (%S+) ?(%d*)")
  return tonumber(pid), token, tonumber(at)
end

-- Seconds since the lock was taken: the owner's time, else the folder's.
local function lock_age(env, dir, at)
  if not at then
    at = tonumber(((exec(env, { "stat", "-c", "%Y", "--", dir }).stdout) or ""):match("%d+"))
  end
  return at and (os.time() - at) or nil
end

-- Openers hold the lock for a moment (plan, open one tab). Past these ages a
-- lock that can't be checked otherwise is taken as leaked.
RT.LOCK_NO_OWNER_STALE, RT.LOCK_LEAK_STALE = 30, 120

local function try_break(env, dir)
  local pid, token, at = lock_owner(dir)
  local mine = pid and pid == RT.pid(env)
  local dead = pid and not exists("/proc/" .. pid .. "/stat")
  local age = lock_age(env, dir, at)
  local stale
  if not pid then
    -- No owner file: the taker is between mkdir and writing it, or died
    -- there. Only the folder's age tells, so such a lock can't block forever.
    stale = age and age > RT.LOCK_NO_OWNER_STALE
  elseif dead or (mine and held[dir] ~= token) then
    stale = true
  elseif mine then
    -- This process's own lock, still in `held`: an error inside with_lock
    -- skipped the unlock. A long-lived process (the orchestrator plugin)
    -- would otherwise keep it, and block every opener, until it restarts.
    stale = age and age > RT.LOCK_LEAK_STALE
  end
  if not stale then return false end
  local grave = dir .. ".broken." .. RT.new_id(env)
  if os.rename(dir, grave) then
    local pid2, token2 = lock_owner(grave)
    if pid2 == pid and token2 == token then
      exec(env, { "rm", "-rf", "--", grave })
      return true
    end
    -- Someone else's fresh lock moved under us: put it back.
    os.rename(grave, dir)
  end
  return false
end

function RT.lock(p, env)
  local dir = p.state_dir .. "/lock"
  for _ = 1, env.lock_tries or 100 do
    if exec(env, { "mkdir", "--", dir }).code == 0 then
      local token = RT.new_id(env)
      local f = io.open(dir .. "/owner", "w")
      if f then f:write(RT.pid(env) or 0, " ", token, " ", os.time(), "\n") f:close() end
      held[dir] = token
      return true
    end
    if not try_break(env, dir) then exec(env, { "sleep", "0.1" }) end
  end
  return nil, "couldn't lock " .. dir .. " (another opener holds it)"
end

function RT.unlock(p, env)
  local dir = p.state_dir .. "/lock"
  local _, token = lock_owner(dir)
  if held[dir] and token == held[dir] then
    exec(env, { "rm", "-rf", "--", dir })
  end
  held[dir] = nil
end

-- Run fn(...) holding the lock, and release it on every return path. (No
-- pcall: plugins may not call the Rex API inside one. An error inside fn
-- leaves the lock to be broken by try_break, which this process does on its
-- next try, and any other process once this one has exited.)
function RT.with_lock(p, env, fn, ...)
  local ok, err = RT.lock(p, env)
  if not ok then return nil, err end
  local a, b = fn(...)
  RT.unlock(p, env)
  return a, b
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

-- What runs now. Every recorded block is checked by ID, in whatever Rex
-- session it is, so max holds across sessions. With env.session_id (scripts
-- run with `rex do`) the caller's session is also listed, so a same-named
-- pane there that isn't ours is seen. (The plugin can't list: its
-- connection isn't attached to a session.)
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
  end
  for _, r in ipairs(records or {}) do
    if r.block_id and r.state ~= "archived" and not live.blocks[r.block_id] and env.rex.block(r.block_id) then
      live.blocks[r.block_id] = { label = "agent: " .. tostring(r.name), window_id = r.window_id, elsewhere = env.session_id ~= nil }
    end
  end
  return live
end

-- sessions.json is in the repo, so anything in it could have been written by
-- someone else. Only its session ID (a UUID) and role/n are used. The name
-- comes from the prefix, role and n, and the cwd is always the repo folder.
-- A transcript filed under another folder (a moved repo) is used only when
-- the transcript itself says it is this session, made in that folder.
local function transcript_says(env, path, session_id, cwd)
  local head = (exec(env, { "head", "-c", "65536", "--", path }).stdout or "")
  -- Claude writes these unescaped; a value with a quote or backslash never matches.
  local function has(k, v) return not v:find('["\\]') and head:find('"' .. k .. '":"' .. v .. '"', 1, true) ~= nil end
  return has("sessionId", session_id) and has("cwd", cwd)
end

-- Where this record's transcript is: { path, moved_from? }, or nil.
function RT.find_transcript(env, rec, dir)
  if rec.cli ~= "claude" then
    -- Codex and Gemini keep transcripts in their own stores; trust the ID.
    return A.valid_session_id(rec.sessionId) and { path = nil } or nil
  end
  if not A.valid_session_id(rec.sessionId) then return nil end
  local here = A.transcript_path(RT.claude_dir(env), "claude", dir, rec.sessionId)
  if exists(here) then return { path = here } end
  if type(rec.cwd) == "string" and rec.cwd ~= dir and rec.cwd:sub(1, 1) == "/" then
    local old = A.transcript_path(RT.claude_dir(env), "claude", rec.cwd, rec.sessionId)
    if exists(old) and transcript_says(env, old, rec.sessionId, rec.cwd) then return { path = here, moved_from = old } end
  end
  return nil
end

function RT.transcript_exists(env, rec, dir)
  return RT.find_transcript(env, rec, dir or rec.cwd) ~= nil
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
  local t = A.transcript_path(RT.claude_dir(env), rec.cli, p.dir, rec.sessionId)
  if not t or not A.valid_session_id(rec.sessionId) then return end
  exec(env, { "ln", "-sfn", "--", t, p.state_dir .. "/transcripts/" .. rec.name .. "-" .. rec.sessionId .. ".jsonl" })
end

-- By window ID, so a tab in any Rex session closes.
local function close_window(env, window_id)
  if window_id then env.rex.session.close_window{ window_id = window_id } end
end

local function focus_window(env, window_id)
  if env.session_id then
    env.rex.call("session.focus_window", { session_id = env.session_id, window_id = window_id })
  else
    -- The plugin has no session to call it in; the CLI finds the window's.
    exec(env, { env.rex_bin or "rex", "window", "focus", window_id })
  end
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

-- Open the tab for a planned action, and record it. The name and the cwd are
-- recomputed here (prefix + role + n, and the repo folder), never taken from
-- sessions.json.
local function launch(p, env, action, live)
  local rec = action.record
  rec.name = A.name(p.decl.prefix, action.agent.role, action.n)
  action.name = rec.name
  local cwd = p.dir
  if action.kind == "resume" then
    local t = RT.find_transcript(env, rec, cwd)
    if not t then return nil, "the transcript of " .. tostring(rec.sessionId) .. " is gone" end
    if t.moved_from then
      exec(env, { "mkdir", "-p", "--", A.dirname(t.path) })
      if exec(env, { "cp", "-p", "--", t.moved_from, t.path }).code ~= 0 then
        return nil, "couldn't copy the transcript to " .. t.path
      end
      rec.movedFrom = rec.cwd
    end
  end
  rec.cwd = cwd
  local argv, err = A.command(p.decl, action, p.dir, false)
  if not argv then return nil, err end
  if not exists(cwd .. "/.") then return nil, "the folder " .. cwd .. " is gone" end
  -- A Claude pane whose agent exited: close its leftover shell first.
  local old = rec.block_id and live.blocks[rec.block_id]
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

-- Plan one start (without launching).
local function plan_one(p, env, live, status_rows, role, opts)
  local row
  for _, r in ipairs(status_rows) do if r.agent.role == role then row = r end end
  if not row then return nil, "no agent role " .. string.format("%q", tostring(role)) .. " is declared in " .. p.json_path end
  local cwd, why = RT.agent_cwd(p, env)
  if not cwd then return nil, why end
  return A.plan_start(p.decl, row, p.records, live, {
    n = opts.n, fresh = opts.fresh, now = RT.now(), cwd = cwd,
    new_id = function() return RT.new_id(env) end,
    transcript_exists = function(rec) return RT.find_transcript(env, rec, p.dir) ~= nil end,
  })
end

-- The folder agents of this project run in: the folder holding widgets.json,
-- once Claude trusts that exact folder. Codex and Gemini roles wait for
-- Claude's trust too, for now: one rule for every agent the repo declares.
function RT.agent_cwd(p, env)
  local cwd = A.choose_cwd(p.dir, RT.trusted(env))
  if cwd then return cwd end
  return nil, "Claude Code doesn't trust " .. p.dir .. " yet, so an agent started there would stop at the "
    .. "\"trust this folder\" prompt. Run claude once in " .. p.dir .. " and accept the prompt, then start again."
end

---------------------------------------------------------------------------
-- Approval: a person sees the prompts before any agent starts
---------------------------------------------------------------------------

-- Approvals live outside the repo, so a repo can't ship one and an agent in
-- it can't rewrite one by editing repo files:
--   ${XDG_STATE_HOME:-~/.local/state}/agentwidgets/approvals/<sha256 of the repo's real path>.json  (0600)
-- env.state_home overrides the base folder (tests).
local function sha256(env, text)
  local tmp = (exec(env, { "mktemp" }).stdout or ""):gsub("%s+$", "")
  if tmp == "" then return nil end
  local f = io.open(tmp, "w")
  if not f then return nil end
  f:write(text)
  f:close()
  local r = exec(env, { "sha256sum", "--", tmp })
  os.remove(tmp)
  return (r.stdout or ""):match("^(%x+)")
end

function RT.real_dir(p, env)
  if not p.real_dir then p.real_dir = RT.realpath(env, p.dir) or p.dir end
  return p.real_dir
end

function RT.approval_path(p, env)
  local base = env.state_home or os.getenv("XDG_STATE_HOME") or (env.home .. "/.local/state")
  local key = sha256(env, RT.real_dir(p, env))
  return key and (base .. "/agentwidgets/approvals/" .. key .. ".json") or nil
end

-- The prompt texts on disk now, read through their real paths.
function RT.prompt_texts(p)
  local texts = {}
  for _, a in ipairs(p.decl.agents) do texts[a.role] = read(a.prompt_real or a.prompt) or "" end
  return texts
end

-- The fingerprint of what would run: the repo's real path, each role's exact
-- commands (start prompt, title, model... see A.fingerprint_material) and the
-- prompt texts (texts, or what is on disk).
function RT.fingerprint(p, env, texts)
  return sha256(env, A.fingerprint_material(p.decl, RT.real_dir(p, env), texts or RT.prompt_texts(p)))
end

-- { approved = bool, fingerprint, approved_at, changed = bool (approved before, since changed) }
function RT.approval(p, env)
  local fp = RT.fingerprint(p, env)
  local path = RT.approval_path(p, env)
  local ok, a = pcall(env.rex.json.decode, (path and read(path)) or "")
  if not ok or type(a) ~= "table" then return { approved = false, fingerprint = fp } end
  return { approved = fp ~= nil and a.fingerprint == fp and a.repo == RT.real_dir(p, env),
           fingerprint = fp, approved_at = a.at, changed = a.fingerprint ~= fp }
end

-- Only the orchestrator pane calls this, from a person's key press.
-- shown_fp is the fingerprint of what the pane displayed; if the files on
-- disk no longer match it, nothing is approved.
function RT.approve(p, env, shown_fp)
  if p.tracked then return nil, "git tracks files in " .. A.STATE_DIR .. "/; remove them from git first" end
  local fp = RT.fingerprint(p, env)
  if not fp then return nil, "couldn't fingerprint the prompts" end
  if shown_fp and shown_fp ~= fp then
    return nil, "the prompts or settings changed on disk while you were reading them; nothing was approved. Review them again"
  end
  local path = RT.approval_path(p, env)
  if not path then return nil, "couldn't work out where approvals are kept" end
  exec(env, { "mkdir", "-p", "-m", "700", "--", A.dirname(path) })
  local tmp = path .. ".tmp." .. RT.new_id(env)
  local f = io.open(tmp, "w")
  if not f then return nil, "couldn't write " .. path end
  f:write(env.rex.json.encode({ fingerprint = fp, repo = RT.real_dir(p, env), at = RT.now().iso }), "\n")
  f:close()
  exec(env, { "chmod", "600", "--", tmp })
  if not os.rename(tmp, path) then os.remove(tmp) return nil, "couldn't write " .. path end
  return true
end

local function not_approved(p, a)
  return (a.changed and "the agents' prompts or settings changed since they were approved" or "the agents' prompts haven't been approved yet")
    .. "; review them in the Project orchestrator pane and press A (" .. p.json_path .. ")"
end

local function open_locked(p, env, opts)
  RT.load_records(p, env)
  local live = RT.live(env, p.records)
  local action, err = plan_one(p, env, live, A.status(p.decl, p.records, live), opts.role, opts)
  if not action then return nil, err end
  if opts.dry_run then
    action.name = A.name(p.decl.prefix, action.agent.role, action.n)
    local argv = A.command(p.decl, action, p.dir, false)
    return { kind = action.kind, role = action.agent.role, n = action.n, name = action.name,
             session_id = action.record.sessionId, cwd = p.dir, note = action.note,
             command = argv and A.shell_join(argv), dry_run = true }
  end
  local res, lerr = launch(p, env, action, live)
  if res then RT.save_records(p, env) end
  return res, lerr
end

-- Start or resume one instance. opts = { role, n?, fresh?, dry_run? }.
function RT.open(p, env, opts)
  if p.tracked then return nil, p.problems[#p.problems] end
  if not opts.dry_run then
    local ap = RT.approval(p, env)
    if not ap.approved then return nil, not_approved(p, ap) end
  end
  return RT.with_lock(p, env, open_locked, p, env, opts)
end

-- Open every autostart instance that isn't running. Returns
-- { opened = { result... }, running = { name... }, problems = { msg... } }.
function RT.autostart(p, env, opts)
  opts = opts or {}
  local out = { opened = {}, running = {}, problems = {} }
  for _, m in ipairs(p.problems) do out.problems[#out.problems + 1] = m end
  if #p.decl.agents == 0 or p.tracked then return out end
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

-- Stop an instance: close its tab, and wait (up to 5 s) until the tab and
-- the agent's session are gone, so a start right after (restart) doesn't
-- find it still running. The record stays active: the next start resumes.
function RT.stop(p, env, role, n)
  RT.load_records(p, env)
  local rec = A.active_record(p.records, role, n or 1)
  local name = A.name(p.decl.prefix, role, n or 1)
  if not rec then return nil, "no session is recorded for " .. name end
  local live = RT.live(env, p.records)
  local blk = rec.block_id and live.blocks[rec.block_id]
  if not blk then return nil, name .. " has no open pane" end
  close_window(env, blk.window_id)
  for _ = 1, 50 do
    local l = RT.live(env, { rec })
    if not l.blocks[rec.block_id] and not (rec.sessionId and l.sessions[rec.sessionId]) then break end
    exec(env, { "sleep", "0.1" })
  end
  return { role = role, n = n or 1, name = name, session_id = rec.sessionId, closed = blk.window_id }
end

-- Focus an instance's tab.
function RT.focus(p, env, role, n)
  local rec = A.active_record(p.records, role, n or 1)
  local live = RT.live(env, p.records)
  local blk = rec and rec.block_id and live.blocks[rec.block_id]
  if not blk then return nil, A.name(p.decl.prefix, role, n or 1) .. " has no open pane" end
  focus_window(env, blk.window_id)
  return { name = A.name(p.decl.prefix, role, n or 1), window_id = blk.window_id, block_id = rec.block_id }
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
