-- Project orchestrator: a Rex block that shows and manages the standing
-- agents a widgets.json declares (its "agents" section).
--
-- Flavor:  com.agentwidgets.orchestrator.orchestrator
-- Options: { path = "string" (absolute path of widgets.json), title = "string?" }
-- Methods: get, start, stop, restart, reports, sessions, report, refresh
-- Events:  changed { running, roles }, report { role, kind, text, session },
--          started { role, name, kind, session_id }, stopped { role, name }
--
-- The rules (max, the existence check, resume) are in scripts/lib/agents.lua;
-- files, live sessions and tabs in scripts/lib/agents_rt.lua. The same code
-- runs scripts/agents-open.sh, so the pane and the opener always agree.
-- See widgets/orchestrator/README.md (people) and AGENTS.md (agents).

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/orchestrator"):gsub("/", ".")
local M = require(here .. ".model")
local root = here:gsub("widgets%.orchestrator$", "")
local RT = require(root .. "scripts.lib.agents_rt")
local A = require(root .. "scripts.lib.agents")
local F = require(root .. "scripts.lib.find_program")

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local tui = rex and rex.tui
local S = tui and {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  warn = tui.style{ fg = "yellow", bold = true },
  err = tui.style{ fg = "red" },
  ok = tui.style{ fg = "green", bold = true },
  selected = tui.style{ reverse = true },
  head = tui.style{ dim = true, bold = true },
  filter = tui.style{ fg = "magenta", bold = true },
  tab = tui.style{ dim = true },
  tab_on = tui.style{ fg = "cyan", bold = true },
} or {}

local STATE_COLOR = { busy = "yellow", starting = "cyan", waiting = "magenta", idle = "green", running = "green",
  open = "green", exited = "red", stopped = "dim", none = "dim" }
local KIND_COLOR = { status = "cyan", finding = "yellow", done = "green", blocked = "red" }
local styles = {}
local function color(name)
  if not tui then return function(x) return x end end
  if not styles[name] then
    styles[name] = name == "dim" and tui.style{ dim = true } or tui.style{ fg = name }
  end
  return styles[name]
end

local function fit(s, w)
  s = tostring(s or ""):gsub("[\r\n\t]", " ")
  if w <= 0 then return "" end
  if utf8 and utf8.len(s) and utf8.len(s) > w then
    return s:sub(1, utf8.offset(s, w) - 1) .. "…"
  elseif #s > w then
    return s:sub(1, w - 1) .. "…"
  end
  return s
end

local function today() return os.date("!%Y-%m-%d") end

local function draw_roles(state, f)
  local vis = M.visible(state)
  local last = M.last_reports(state)
  if #(state.snap.roles or {}) == 0 then
    f:print(2, 2, S.dim("No agents are declared. Add an \"agents\" list to widgets.json."))
    return
  end
  if #vis == 0 then
    f:print(2, 2, S.dim("No role matches \"" .. state.filter .. "\". Press / to change the filter."))
    return
  end
  local head, body = f:cut_top(1)
  local wrole = 14
  for _, i in ipairs(vis) do wrole = math.max(wrole, #state.snap.roles[i].role + 1) end
  wrole = math.min(wrole, 20)
  head:print(1, 1, S.head(string.format("%-" .. wrole .. "s %-5s %-9s ", "role", "run", "state")),
    S.head("last report"))
  head:print_right(1, S.head("time"))
  local rows = {}
  local wtext = math.max(8, f.width - wrole - 5 - 9 - 3 - 12)
  for r, i in ipairs(vis) do
    local row = state.snap.roles[i]
    local st = M.role_state(row)
    local rep = last[row.role]
    local runs = row.running .. "/" .. row.max
    rows[r] = {
      fit(row.role, wrole),
      row.running >= row.max and S.ok(runs) or (row.running > 0 and runs or S.dim(runs)),
      color(STATE_COLOR[st] or "cyan")(st),
      rep and color(KIND_COLOR[rep.kind] or "cyan")(fit(rep.kind .. ": " .. rep.text, wtext)) or S.dim("—"),
      S.dim(rep and M.short_time(rep.time, today()) or ""),
    }
  end
  M.clamp(state)
  local list_f, detail = body:cut_bottom(math.min(4, math.max(0, body.height - #rows - 1)))
  list_f:list{ items = rows, columns = { wrole, 5, 9, "auto", 11 }, selected = state.cursor, selected_style = S.selected }
  -- Detail of the selected role: its instances and where its prompt is.
  local sel = M.selected(state)
  if sel and detail.height > 0 then
    local y = 1
    local to = sel.reportsTo and ("  → reports to " .. sel.reportsTo) or ""
    detail:print(1, y, S.dim(fit((sel.title or sel.role) .. " · " .. (sel.cli or "claude") .. " · " .. (sel.prompt_rel or "") .. to, detail.width)))
    for _, inst in ipairs(sel.instances or {}) do
      y = y + 1
      if y > detail.height then break end
      local sid = inst.session_id and inst.session_id:sub(1, 8) or "—"
      detail:print(2, y, fit(A.tab_label(inst.name), 24), " ", color(STATE_COLOR[inst.state] or "cyan")(string.format("%-8s", inst.state)),
        " ", S.dim(sid), " ", S.dim(fit(inst.cwd or "", math.max(0, detail.width - 46))))
    end
  end
end

local function draw_reports(state, f)
  local list = state.snap.reports or {}
  local flt = state.filter and state.filter:lower()
  local shown = {}
  for _, r in ipairs(list) do
    if not flt or flt == "" or (r.role .. " " .. r.session .. " " .. r.text):lower():find(flt, 1, true) then
      shown[#shown + 1] = r
    end
  end
  if #shown == 0 then
    f:print(2, 2, S.dim(#list == 0 and "No reports yet. Agents append them to .agents/reports.jsonl." or "No report matches the filter."))
    return
  end
  local h = f.height
  local first = math.max(1, #shown - h + 1 - (state.scroll or 0))
  local y = 1
  for i = first, math.min(#shown, first + h - 1) do
    local r = shown[i]
    local x = f:print(1, y, S.dim(M.short_time(r.time, today()) .. " "))
    x = f:print(x, y, string.format("%-16s ", fit(r.session, 16)))
    x = f:print(x, y, color(KIND_COLOR[r.kind] or "cyan")(string.format("%-8s", r.kind)))
    f:print(x, y, fit(r.text, f.width - x))
    y = y + 1
  end
end

local function draw_sessions(state, f)
  local list = state.snap.sessions or {}
  if #list == 0 then
    f:print(2, 2, S.dim("No sessions yet. Start a role with s."))
    return
  end
  local y = 1
  for i = math.max(1, #list - f.height + 1 - (state.scroll or 0)), #list do
    if y > f.height then break end
    local s = list[i]
    local st = s.state == "archived" and S.dim("archived") or S.ok("active  ")
    local x = f:print(1, y, string.format("%-16s ", fit(s.name, 16)), st, " ", S.dim((s.sessionId or "—"):sub(1, 8)), " ")
    f:print(x, y, S.dim(fit((s.lastOpenedAt or s.createdAt or ""):sub(1, 16) .. (s.note and ("  " .. s.note) or ""), f.width - x)))
    y = y + 1
  end
end

local function draw_prompts(state, f)
  local lines = {}
  for _, r in ipairs(state.snap.roles or {}) do
    lines[#lines + 1] = { S.title("── " .. r.role .. " · " .. (r.prompt_rel or "")) }
    lines[#lines + 1] = { S.dim("   runs: " .. (r.cli or "claude")
      .. (r.permissionMode and (" --permission-mode " .. r.permissionMode) or "")
      .. (r.model and (" --model " .. r.model) or "") .. " · max " .. r.max .. " · autostart " .. (r.autostart or 0)
      .. (r.reportsTo and (" · reports to " .. r.reportsTo) or "")) }
    -- Wrapped, not cut: a person approves what they have read in full.
    for line in ((state.prompts or {})[r.role] or "(missing)"):gmatch("([^\n]*)\n?") do
      line = line:gsub("\t", "  ")
      local w = math.max(10, f.width)
      if #line <= w then lines[#lines + 1] = { line } end
      while #line > w do
        local cut = line:sub(1, w):match("^.*()%s") or (w + 1)
        if cut < w / 2 then cut = w + 1 end
        lines[#lines + 1] = { line:sub(1, cut - 1) }
        line = line:sub(cut):gsub("^%s+", "")
        if #line <= w then lines[#lines + 1] = { line } end
      end
    end
  end
  local top = math.min(state.scroll or 0, math.max(0, #lines - f.height))
  state.scroll = top
  for y = 1, f.height do
    local l = lines[top + y]
    if not l then break end
    f:print(1, y, type(l[1]) == "string" and fit(l[1], f.width) or l[1])
  end
end

function M.notice(state)
  local snap = state.snap
  if state.message and state.message ~= "" then return "warn", state.message end
  if #(snap.roles or {}) > 0 and not snap.approved then
    return "warn", snap.approval_changed and "⚠ prompts changed since approval: p to review, A to approve"
      or "⚠ prompts not approved yet: p to review, A to approve and allow starts"
  end
  if snap.problems and snap.problems[1] then return "err", snap.problems[1] end
  return nil
end

function M.draw(state, frame)
  local kind, notice = M.notice(state)
  local header, rest = frame:cut_top(notice and 3 or 2)
  local body, footer = rest:cut_bottom(1)
  local running, roles = M.counts(state)
  local snap = state.snap
  local name = (snap.repo or ""):match("([^/]+)$") or ""
  header:print(1, 1, S.title(fit(state.title or "Project orchestrator", 24)), S.dim(" · " .. fit(name, math.max(0, header.width - 50))))
  header:print_right(1, S.dim(running .. " running · " .. roles .. " roles"))
  -- Row 2: the views and the filter. Row 3 (only when needed): a message,
  -- the approval banner, or the first problem.
  local x = 1
  for _, v in ipairs(M.VIEWS) do
    x = header:print(x, 2, v == state.view and S.tab_on("[" .. v .. "]") or S.tab(" " .. v .. " "), " ")
  end
  if state.filter and state.filter ~= "" then header:print(x + 1, 2, S.filter("/" .. state.filter)) end
  if notice then header:print(1, 3, (kind == "err" and S.err or S.warn)(fit(notice, header.width))) end
  if state.view == "reports" then draw_reports(state, body)
  elseif state.view == "sessions" then draw_sessions(state, body)
  elseif state.view == "prompts" then draw_prompts(state, body)
  else draw_roles(state, body) end

  if state.view == "prompts" then
    footer:hints{ { key = "j/k", label = "scroll" }, { key = "A", label = "approve" }, { key = "tab", label = "view" }, { key = "p", label = "back" } }
  elseif state.view == "sessions" then
    footer:hints{ { key = "j/k", label = "scroll" }, { key = "tab", label = "view" }, { key = "o", label = "reports file" } }
  else
    footer:hints{
      { key = "s", label = "start" }, { key = "⏎", label = "focus" }, { key = "r", label = "restart" },
      { key = "x", label = "stop" }, { key = "o", label = "reports" }, { key = "/", label = "filter" },
      { key = "tab", label = "view" }, { key = "p", label = "prompts" },
    }
  end
end

---------------------------------------------------------------------------
-- Runtime
---------------------------------------------------------------------------

local function env_for(self)
  local env = self.cache.env
  if not env then
    env = { rex = rex, home = os.getenv("HOME") or "", rex_bin = os.getenv("REX") or "rex" }
    self.cache.env = env
  end
  -- No session_id: a plugin's connection isn't attached to a Rex session, so
  -- RT checks recorded blocks by ID, and new tabs open in the block's session.
  return env
end

-- The project, reloaded when widgets.json or a prompt file changes.
local function project(self, force)
  local env = env_for(self)
  local path = self.state.path
  local text = RT.read(path) or ""
  local p = self.cache.project
  local prompts_text = ""
  if p then
    for _, a in ipairs(p.decl.agents) do prompts_text = prompts_text .. (RT.read(a.prompt_real or a.prompt) or "") .. "\0" end
  end
  if force or not p or self.cache.json_text ~= text or self.cache.prompts_text ~= prompts_text then
    p = RT.project(path, env)
    self.cache.project, self.cache.json_text = p, text
    local pt, prompts = "", {}
    for _, a in ipairs(p.decl.agents) do
      local t = RT.read(a.prompt_real or a.prompt) or ""
      pt = pt .. t .. "\0"
      prompts[a.role] = t
    end
    self.cache.prompts_text = pt
    self.state.prompts = prompts
    self.cache.approval = RT.approval(p, env)
  end
  return p, env
end

local function snapshot(self, force)
  local p, env = project(self, force)
  RT.load_records(p, env)
  local live = RT.live(env, p.records)
  local roles = {}
  for _, row in ipairs(RT.status(p, env, live)) do
    local a = row.agent
    local inst = {}
    for _, i in ipairs(row.instances) do
      inst[#inst + 1] = { n = i.n, name = i.name, state = i.state, running = i.running,
        session_id = i.record and i.record.sessionId or nil, cwd = i.record and i.record.cwd or nil }
    end
    roles[#roles + 1] = { role = a.role, title = a.title, max = a.max, running = row.running, autostart = a.autostart,
      cli = a.cli, model = a.model, permissionMode = a.permissionMode, prompt = a.prompt, prompt_rel = a.prompt_rel,
      reportsTo = a.reportsTo, instances = inst }
  end
  local reports = RT.reports(p, env)
  local ap = self.cache.approval or {}
  return {
    repo = p.dir, repo_id = p.repo_id, prefix = p.decl.prefix, problems = p.problems, clis = p.clis,
    approved = ap.approved == true, approval_changed = ap.changed == true,
    roles = roles, sessions = p.records, reports = M.cap_reports(reports), report_total = #reports,
  }
end

local function refresh(self, force)
  local old = self.state.snap or {}
  -- No pcall: plugins may not call the Rex API inside one.
  local snap = snapshot(self, force)
  -- A message about the old approval state is stale once it changes.
  if old.approved ~= nil and old.approved ~= snap.approved then self.state.message = nil end
  self.state.snap = snap
  local before, after = 0, 0
  for _, r in ipairs(old.roles or {}) do before = before + (r.running or 0) end
  for _, r in ipairs(snap.roles) do after = after + (r.running or 0) end
  if self.cache.started then
    for _, r in ipairs(M.new_reports(old.report_total, snap.reports, snap.report_total)) do
      self:emit("report", { role = r.role, kind = r.kind, text = r.text, session = r.session })
    end
    if before ~= after then self:emit("changed", { running = after, roles = #snap.roles }) end
  end
end

local function project_or_error(self)
  local p, env = project(self)
  return p, env
end

local function do_start(self, role, n, fresh)
  local p, env = project_or_error(self)
  local res, err = RT.open(p, env, { role = role, n = n, fresh = fresh })
  if not res then return nil, err end
  self:emit("started", { role = res.role, name = res.name, kind = res.kind, session_id = res.session_id or "" })
  refresh(self)
  return res
end

local function do_stop(self, role, n)
  local p, env = project_or_error(self)
  local res, err = RT.stop(p, env, role, n)
  if not res then return nil, err end
  self:emit("stopped", { role = role, name = res.name })
  refresh(self)
  return res
end

local function open_tab(self, label, argv, cwd)
  local env = env_for(self)
  local w, err = rex.session.new_window{
    session_id = env.session_id, window_label = label, focus = true,
    layout = rex.layout.block{ flavor = "com.superlogical.terminal.shell", label = label,
      -- The program by absolute path when it can be found: the terminal runs
      -- it through $SHELL -c with the Rex service's environment, whose PATH
      -- can be bare.
      options = { command = F.resolve(argv) or argv, cwd = cwd } },
  }
  if type(w) ~= "table" then return nil, "couldn't open a tab: " .. tostring(err) end
  return w
end

-- Run a key action and show its outcome as the pane's message.
local function say(self, res, err, ok_text)
  if res then self.state.message = ok_text and ok_text(res) or nil
  else self.state.message = err end
end

local function confirm(self, question)
  local a = self:input{ title = question .. " (y/N)" }
  return a and a:lower():match("^%s*y")
end

local function method(description, args, fn)
  return { description = description, args = args, run = function(self, a)
    local res, err = fn(self, a or {})
    if res == nil then error(err, 0) end
    return res
  end }
end

rex.block_type{
  name = "com.agentwidgets.orchestrator.orchestrator",
  title = "Project orchestrator",
  description = "Shows and manages a repo's standing agents (the \"agents\" section of widgets.json: an orchestrator, reviewers, an integrator...), each a Claude session in its own Rex tab: running count against max, state, last report, and keys to start, focus, restart and stop them. Use it in any repo whose widgets.json declares agents; agents read and add reports with its methods.",
  options = { path = "string", title = "string?" },

  create = function(self)
    local st = self.state
    if st.path == nil then
      local p = self.options.path
      if type(p) ~= "string" or p:sub(1, 1) ~= "/" then
        error("path must be the absolute path of a widgets.json", 0)
      end
      st.path = p
      st.title = self.options.title
    end
    M.init(st)
    st.message = nil
    refresh(self, true)
    self.cache.started = true
    self:every(2, function() refresh(self) end)
  end,

  draw = function(self, frame)
    M.draw(self.state, frame)
  end,

  keys = {
    j = function(self) if self.state.view == "roles" then M.move(self.state, 1) else self.state.scroll = math.max(0, (self.state.scroll or 0) + (self.state.view == "prompts" and 1 or -1)) end end,
    k = function(self) if self.state.view == "roles" then M.move(self.state, -1) else self.state.scroll = math.max(0, (self.state.scroll or 0) + (self.state.view == "prompts" and -1 or 1)) end end,
    down = function(self) if self.state.view == "roles" then M.move(self.state, 1) else self.state.scroll = math.max(0, (self.state.scroll or 0) + (self.state.view == "prompts" and 1 or -1)) end end,
    up = function(self) if self.state.view == "roles" then M.move(self.state, -1) else self.state.scroll = math.max(0, (self.state.scroll or 0) + (self.state.view == "prompts" and -1 or 1)) end end,
    tab = function(self) M.cycle_view(self.state) end,
    p = function(self)
      self.state.view = self.state.view == "prompts" and "roles" or "prompts"
      self.state.scroll = 0
    end,
    g = function(self) refresh(self, true); self.state.message = nil end,
    escape = function(self) self.state.message = nil; self.state.filter = nil end,
    s = function(self)
      local row = M.selected(self.state)
      if not row then return end
      local inst = M.target(row, false)
      if not inst then self.state.message = row.role .. " already has " .. row.running .. " of " .. row.max .. " running" return end
      local res, err = do_start(self, row.role, inst.n)
      say(self, res, err, function(r) return (r.kind == "resume" and "resumed " or "started ") .. A.tab_label(r.name) .. (r.note and (" — " .. r.note) or "") end)
    end,
    enter = function(self)
      local row = M.selected(self.state)
      local inst = M.target(row, true)
      if not inst then self.state.message = row and (row.role .. " isn't running; press s to start it") or nil return end
      local p, env = project_or_error(self)
      local res, err = RT.focus(p, env, row.role, inst.n)
      say(self, res, err)
    end,
    r = function(self)
      local row = M.selected(self.state)
      if not row then return end
      local inst = M.target(row, true) or M.target(row, false)
      if not inst then return end
      if inst.running then
        local _, err = do_stop(self, row.role, inst.n)
        if err then self.state.message = err return end
      end
      local res, err = do_start(self, row.role, inst.n)
      say(self, res, err, function(r) return "restarted " .. A.tab_label(r.name) .. " (" .. r.kind .. ")" end)
    end,
    ["shift+r"] = function(self)
      local row = M.selected(self.state)
      if not row then return end
      local inst = M.target(row, true) or M.target(row, false)
      if not inst or not confirm(self, "Archive " .. inst.name .. "'s session and start it fresh?") then return end
      if inst.running then do_stop(self, row.role, inst.n) end
      local res, err = do_start(self, row.role, inst.n, true)
      say(self, res, err, function(r) return "started " .. A.tab_label(r.name) .. " fresh; the old session is under sessions" end)
    end,
    x = function(self)
      local row = M.selected(self.state)
      local inst = M.target(row, true)
      if not inst then self.state.message = row and (row.role .. " isn't running") or nil return end
      if not confirm(self, "Stop " .. inst.name .. "? Its session is kept and resumes next time") then return end
      local res, err = do_stop(self, row.role, inst.n)
      say(self, res, err, function(r) return "stopped " .. r.name end)
    end,
    o = function(self)
      local file = self.state.path:match("^(.*)/[^/]*$") .. "/" .. A.STATE_DIR .. "/reports.jsonl"
      local f = io.open(file, "a"); if f then f:close() end
      local _, err = open_tab(self, "agent reports", { "less", "+F", file }, file:match("^(.*)/[^/]*$"))
      self.state.message = err
    end,
    ["/"] = function(self)
      local v = self:input{ title = "Filter roles (empty: all)", value = self.state.filter or "" }
      if v == nil then return end
      v = v:match("^%s*(.-)%s*$")
      self.state.filter = v ~= "" and v or nil
      self.state.cursor = 1
    end,
    ["shift+a"] = function(self)
      if self.state.view ~= "prompts" then
        self.state.view, self.state.scroll = "prompts", 0
        self.state.message = "Read the prompts below, then press A again to approve them"
        return
      end
      -- What the person read: the prompts and settings on screen now. The
      -- fingerprint is taken before asking, and approval is refused if the
      -- files on disk differ from it by the time they answer.
      local shown_p, env = self.cache.project, env_for(self)
      if not shown_p then return end
      local shown_fp = RT.fingerprint(shown_p, env, self.state.prompts or {})
      if not confirm(self, "Approve these prompts and settings, and allow these agents to start?") then return end
      local p = RT.project(self.state.path, env)
      local ok, err = RT.approve(p, env, shown_fp)
      if not ok then
        refresh(self, true)
        self.state.message = err
        return
      end
      self.cache.approval = RT.approval(p, env)
      -- Approving starts the autostart roles, as the opener would have.
      local out = RT.autostart(p, env)
      refresh(self, true)
      self.state.view = "roles"
      self.state.message = "approved; started " .. #out.opened .. (out.problems[1] and (" — " .. out.problems[1]) or "")
    end,
  },

  methods = {
    get = method("Return the whole state: repo, repo_id, approved, problems, and every role with title, max, running, autostart, cli, prompt, reportsTo and its instances (n, name, state: busy/idle/waiting/starting/exited/stopped/none, running, session_id, cwd), plus the last report per role. clis maps each agent CLI the roles use to where it was found (false: not found, which problems also says).",
      {}, function(self)
        refresh(self)
        local s = self.state.snap
        return { repo = s.repo, repo_id = s.repo_id, approved = s.approved, problems = s.problems, roles = s.roles, clis = s.clis,
                 last_reports = M.last_reports(self.state), path = self.state.path, session_id = env_for(self).session_id }
      end),
    start = method("Start (or resume) one instance of a role: the first one not running, or instance n. fresh=true archives its old session and starts a new one. Refused past the role's max, when the prompts aren't approved, or when the name is taken. Returns { kind: resume|fresh, name, session_id, cwd, window_id, note }.",
      { role = "string", n = "integer?", fresh = "boolean?" }, function(self, a)
        return do_start(self, a.role, a.n, a.fresh == true)
      end),
    stop = method("Stop an instance of a role (instance n, default 1) by closing its tab. Its session is kept, so the next start resumes it.",
      { role = "string", n = "integer?" }, function(self, a)
        return do_stop(self, a.role, a.n)
      end),
    restart = method("Close an instance's tab and resume the same session in a new one.",
      { role = "string", n = "integer?" }, function(self, a)
        do_stop(self, a.role, a.n)
        return do_start(self, a.role, a.n)
      end),
    reports = method("Return reports from .agents/reports.jsonl, oldest first: { time, role, session, kind, text, refs }. Filter by role and by since (an ISO 8601 time); limit keeps the newest (default 50).",
      { role = "string?", since = "string?", limit = "integer?" }, function(self, a)
        local p, env = project_or_error(self)
        local list = RT.reports(p, env)
        return { reports = A.filter_reports(list, a.role, a.since, a.limit or 50), total = #list }
      end),
    sessions = method("Return every recorded session, active and archived: { role, n, name, cli, sessionId, cwd, state, createdAt, lastOpenedAt, note }.",
      {}, function(self)
        local p, env = project_or_error(self)
        return { repo_id = p.repo_id, sessions = RT.load_records(p, env) }
      end),
    report = method("Append a report to .agents/reports.jsonl for a role: kind is status, finding, done or blocked.",
      { role = "string", text = "string", kind = "string?", session = "string?", refs = "array?" }, function(self, a)
        if a.kind and not A.REPORT_KINDS[a.kind] then return nil, "kind must be status, finding, done or blocked" end
        local p, env = project_or_error(self)
        local ok, err = RT.append_report(p, env, a)
        if not ok then return nil, err end
        refresh(self)
        return { ok = true, total = self.state.snap.report_total }
      end),
    refresh = method("Read widgets.json, the sessions and the reports again now (the pane also polls every 2 seconds).",
      {}, function(self)
        refresh(self, true)
        return { ok = true }
      end),
  },

  events = {
    changed = { running = "integer", roles = "integer" },
    report = { role = "string", kind = "string", text = "string", session = "string" },
    started = { role = "string", name = "string", kind = "string", session_id = "string" },
    stopped = { role = "string", name = "string" },
  },
}
