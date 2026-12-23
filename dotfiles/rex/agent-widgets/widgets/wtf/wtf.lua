-- WTF: a Rex block that tells you what's going on with any Linear ticket.
--
-- Flavor:  com.agentwidgets.wtf.wtf
-- Options: { root, cache, linear = { team, max_pages }, github = { repos },
--            fathom, models = { fetch, brief }, refresh_minutes, max_budget_usd,
--            gatherer, autostart, start_timeout }
-- Methods: get, select, context, refresh, set_filter, show
-- Events:  selected { ticket }, gathered { ticket, ok, message }, listed { count, ok, message }
--
-- Layout: one block. The ticket list sits on the right; the left side shows the
-- selected ticket in tabs (Brief, Ticket, GitHub, Meetings) plus an Overview
-- of recent activity. Below 100 columns the list and the detail share the
-- whole block and h/l (or enter/escape) switch between them.
--
-- Data: the block never talks to Linear, GitHub or Fathom itself. It starts
-- bin/wtf-gather in the background (detached, so the block never waits), which
-- writes JSON into the cache folder (ROOT/.agents/wtf by default), and a
-- one-second timer reads the status files and reloads what changed. A ticket
-- that already has a cache folder opens from it at once; r gathers it again.
--
-- See widgets/wtf/README.md (people) and widgets/wtf/AGENTS.md (agents).

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/wtf"):gsub("/", ".")
local M = require(here .. ".model")
local F = require(here:gsub("widgets%.wtf$", "") .. "scripts.lib.find_program")

local FLAVOR = "com.agentwidgets.wtf.wtf"
local WIDE = 100            -- below this many columns, list and detail take turns
local START_TIMEOUT = 20    -- seconds for a job to write its first status

---------------------------------------------------------------------------
-- Files and processes
---------------------------------------------------------------------------

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function write(path, s)
  local tmp = path .. ".tmp"
  local f, err = io.open(tmp, "w")
  if not f then return nil, err end
  f:write(s)
  f:close()
  return os.rename(tmp, path)
end

-- JSON nulls arrive as a sentinel; turn them into nil so `x or default` works.
local function denull(v)
  if type(v) ~= "table" then
    if v == rex.json.null then return nil end
    return v
  end
  for k, x in pairs(v) do v[k] = denull(x) end
  return v
end

local function json_file(path)
  local s = read(path)
  if not s or s == "" then return nil end
  local ok, v = pcall(rex.json.decode, s)
  if not ok or type(v) ~= "table" then return nil end
  return denull(v)
end

-- Programs run by absolute path (scripts/lib/find_program.lua): the Rex
-- service's PATH can be bare (no sh, setsid, claude, jq or gh on it). Shell
-- scripts get a full PATH in their environment (F.child_env): the server's
-- PATH, then the usual bin folders, so setsid, the gatherer and the programs
-- it runs (claude, jq, gh, flock) are found the same way.
local function exec(argv, opts)
  -- rex.exec waits for the command, and waiting isn't allowed inside pcall,
  -- so it is called bare. A missing command comes back as a non-zero code.
  local r, err = F.exec(argv, opts)
  return r or { code = -1, stdout = "", stderr = tostring(err or "") }
end

-- The plugin runs from the config folder, so this file's path may be relative.
local source = debug.getinfo(1, "S").source:match("^@?(.*)$")
local function widget_dir()
  local dir = source:match("^(.-)/[^/]+%.lua$") or "."
  if dir:sub(1, 1) ~= "/" then
    local cwd = os.getenv("PWD")
    if not cwd or cwd == "" then cwd = (exec({ "pwd" }).stdout or ""):gsub("%s+$", "") end
    dir = cwd .. "/" .. dir
  end
  return dir
end

local function pid_alive(pid)
  if type(pid) ~= "number" then return false end
  local f = io.open("/proc/" .. math.floor(pid) .. "/stat", "r")
  if f then f:close() return true end
  return false
end

---------------------------------------------------------------------------
-- Cache folder
---------------------------------------------------------------------------

local function cache_dir(opts)
  if type(opts.cache) == "string" and opts.cache ~= "" then return opts.cache end
  if type(opts.root) == "string" and opts.root ~= "" then return opts.root .. "/.agents/wtf" end
  return (os.getenv("HOME") or "/tmp") .. "/.local/state/agentwidgets/wtf"
end

-- What bin/wtf-gather reads from CACHE/config.json.
local function gather_config(opts)
  return {
    models = type(opts.models) == "table" and opts.models or nil,
    linear = type(opts.linear) == "table" and opts.linear or nil,
    github = type(opts.github) == "table" and opts.github or nil,
    fathom = opts.fathom ~= false,
    max_budget_usd = opts.max_budget_usd,
  }
end

local function ticket_dir(self, id) return self.cache.dir .. "/" .. id end

local function load_details(self, id)
  local dir = ticket_dir(self, id)
  local d = {
    ticket = json_file(dir .. "/ticket.json"),
    github = json_file(dir .. "/github.json"),
    meetings = json_file(dir .. "/meetings.json"),
    brief = read(dir .. "/brief.md"),
    brief_meta = json_file(dir .. "/brief.json"),
  }
  if not (d.ticket or d.github or d.meetings or d.brief) then d = nil end
  self.cache.details[id] = d
  self.cache.rev = (self.cache.rev or 0) + 1
  return d
end

local function details(self, id)
  if not id then return nil end
  local d = self.cache.details[id]
  if d == nil and self.cache.details[id] ~= false then
    d = load_details(self, id)
    if d == nil then self.cache.details[id] = false end
  end
  return d or nil
end

local function scan_cached(self)
  local set = {}
  local r = exec({ "sh", "-c", 'for f in "$1"/*/ticket.json; do [ -e "$f" ] && basename "$(dirname "$f")"; done; true', "sh", self.cache.dir },
    { env = F.child_env() })
  for id in (r.stdout or ""):gmatch("[^\n]+") do set[id] = true end
  self.cache.cached = set
end

local function load_list(self)
  local l = json_file(self.cache.dir .. "/tickets.json")
  if l then
    self.cache.tickets = l.tickets or {}
    self.cache.me = l.me and (l.me.name or l.me.id) or nil
    self.cache.list_at = M.epoch(l.fetched_at)
  end
  self.cache.overview = json_file(self.cache.dir .. "/overview.json") or self.cache.overview
  self.cache.connectors = json_file(self.cache.dir .. "/connectors.json") or {}
  self.cache.rev = (self.cache.rev or 0) + 1
end

-- Ask for a redraw: cache changes alone don't trigger one.
local function touch(self)
  self.state.rev = ((self.state.rev or 0) + 1) % 1000000
end

---------------------------------------------------------------------------
-- Jobs
---------------------------------------------------------------------------

local function job_name(kind, id) return kind == "ticket" and ("ticket-" .. id) or kind end

local function read_status(self, job)
  local raw = read(self.cache.dir .. "/status/" .. job .. ".json")
  if not raw then return nil, nil end
  local ok, st = pcall(rex.json.decode, raw)
  return raw, ok and type(st) == "table" and denull(st) or nil
end

-- Start a background gather. Returns true, or nil and why not.
--
-- rex.exec yields, so other callbacks (keys, methods, the poll timer) can run
-- while this one waits for the spawn. The job is reserved in self.cache.jobs
-- before anything yields, so a second start of the same job is refused
-- instead of spawning twice.
local function start_job(self, kind, id)
  local job = job_name(kind, id)
  if self.cache.jobs[job] then return nil, job .. " is already running" end
  local deps = self.cache.deps
  if deps and deps.blocked then return nil, "can't gather: " .. table.concat(deps.problems, " ") end
  local _, st = read_status(self, job)
  if st and st.state == "running" and pid_alive(st.pid) then
    self.cache.jobs[job] = { started = os.time(), adopted = true }
    return true
  end
  local j = { started = os.time(), starting = true }
  self.cache.jobs[job] = j
  -- The last run's status file says done or error; remove it, so the poll
  -- only ever sees this run's.
  os.remove(self.cache.dir .. "/status/" .. job .. ".json")
  self.cache.status[job] = { state = "running", step = "start", message = "starting", steps = {} }
  if kind == "ticket" and self.cache.details[id] then self.cache.details[id].running = true end
  touch(self)
  -- rex.exec ends the command's whole process group when it returns, so a
  -- plain `cmd &` dies with it. setsid -f forks the gatherer into its own
  -- session, and the outer shell waits until the child has written a ready
  -- file (so it has left the group) before returning; otherwise rex.exec can
  -- kill it before setsid() runs. sh is found by absolute path, and setsid,
  -- the inner sh and the gatherer's programs through the full PATH it gets.
  local argv = { "sh", "-c", [[
ready="$3/status/.spawn-$$"
rm -f "$ready"
setsid -f sh -c 'echo $$ >"$0"; g=$1; shift; mkdir -p "$2/logs"; exec "$g" "$@" </dev/null >>"$2/logs/spawn.log" 2>&1' "$ready" "$@" </dev/null >/dev/null 2>&1
i=0
while [ ! -s "$ready" ] && [ $i -lt 150 ]; do sleep 0.02; i=$((i + 1)); done
[ -s "$ready" ] || { echo "the gatherer didn't start" >&2; exit 1; }
rm -f "$ready"]], "sh", self.cache.gatherer, kind, self.cache.dir }
  if id then argv[#argv + 1] = id end
  local r = exec(argv, { env = F.child_env() })
  j.starting = nil
  if r.code ~= 0 then
    if self.cache.jobs[job] == j then self.cache.jobs[job] = nil end
    self.cache.message = "couldn't start " .. self.cache.gatherer .. ": " .. tostring(r.stderr or "")
    self.cache.status[job] = { state = "error", message = self.cache.message, steps = {} }
    touch(self)
    return nil, self.cache.message
  end
  return true
end

-- A job ended: reload what it wrote and announce it. Returns the follow-up
-- job to start, if any (the caller starts it, outside any loop over jobs).
local function finished(self, job, st)
  self.cache.jobs[job] = nil
  local ok = st.state == "done"
  if job == "list" then
    load_list(self)
    self:emit("listed", { count = #(self.cache.tickets or {}), ok = ok, message = tostring(st.message or "") })
    if ok then return "overview" end
  elseif job == "overview" then
    load_list(self)
  else
    local id = job:match("^ticket%-(.+)$")
    load_details(self, id)
    scan_cached(self)
    self:emit("gathered", { ticket = id, ok = ok, message = tostring(st.message or "") })
  end
  return nil
end

-- Read every running job's status; reload data that changed.
--
-- finished() runs commands (rex.exec yields), and other callbacks may start
-- or end jobs meanwhile, so this walks a copy of the job names, skips a job
-- that is no longer the one it saw, and starts follow-up jobs after the walk.
-- Only one poll runs at a time.
local function poll(self)
  if self.cache.polling then return false end
  self.cache.polling = true
  local changed, follow = false, {}
  local names = {}
  for job in pairs(self.cache.jobs) do names[#names + 1] = job end
  table.sort(names)
  local timeout = tonumber(self.options.start_timeout) or START_TIMEOUT
  for _, job in ipairs(names) do
    local j = self.cache.jobs[job]
    if j and not j.starting then
      local raw, st = read_status(self, job)
      if st then j.valid, j.pid = true, st.pid or j.pid end
      local elapsed = os.time() - j.started
      local function fail(message)
        local s = st or {}
        s.state, s.message = "error", message
        self.cache.status[job] = s
        follow[#follow + 1] = finished(self, job, s)
        changed = true
      end
      if raw and st and raw ~= j.raw then
        j.raw = raw
        changed = true
        self.cache.status[job] = st
        if st.state == "done" or st.state == "error" then
          follow[#follow + 1] = finished(self, job, st)
        elseif job:match("^ticket%-") then
          -- Show each source as soon as its file lands.
          local id = job:match("^ticket%-(.+)$")
          local d = load_details(self, id) or {}
          d.running = true
          self.cache.details[id] = d
        end
      elseif st and st.state == "running" and not pid_alive(st.pid) and elapsed > 2 then
        fail("the gatherer stopped without finishing; see " .. self.cache.dir .. "/logs/" .. job .. ".log")
      elseif raw and not st and ((j.pid and not pid_alive(j.pid) and elapsed > 2) or (not j.pid and elapsed > timeout)) then
        -- A status file that doesn't parse (empty, cut short, not JSON), and
        -- either the gatherer that wrote it is gone or none was ever seen.
        fail("the gatherer's status file can't be read: " .. self.cache.dir .. "/status/" .. job .. ".json")
      elseif not raw and not j.valid and elapsed > timeout then
        fail("the gatherer never started (" .. self.cache.gatherer .. ")")
      end
    end
  end
  self.cache.polling = false
  for _, kind in ipairs(follow) do
    if kind then start_job(self, kind) end
  end
  return changed
end

local function tick(self)
  local changed = poll(self)
  local now = os.time()
  local every = (tonumber(self.options.refresh_minutes) or 10) * 60
  if self.options.autostart ~= false and every > 0 and not self.cache.jobs.list
     and (not self.cache.list_at or now - self.cache.list_at >= every)
     and now - (self.cache.list_tried or 0) >= every then
    self.cache.list_tried = now
    start_job(self, "list")
    changed = true
  end
  -- Relative times ("3m ago") drift; redraw twice a minute.
  if changed or now - (self.cache.drawn_at or 0) >= 30 then
    self.cache.drawn_at = now
    touch(self)
  end
end

---------------------------------------------------------------------------
-- Selection
---------------------------------------------------------------------------

local function visible(self)
  return M.visible(self.cache.tickets or {}, self.state.scope, self.state.query, self.cache.me)
end

local function find_ticket(self, id)
  for _, t in ipairs(self.cache.tickets or {}) do
    if t.identifier == id then return t end
  end
  return nil
end

-- Open a ticket: from its cache when there is one, else gather it.
local function select_ticket(self, id, opts)
  opts = opts or {}
  local tid = M.ticket_id(id)
  if not tid then return nil, "\"" .. tostring(id) .. "\" isn't a ticket ID like ABC-123" end
  self.state.selected = tid
  self.state.tab = opts.tab or "brief"
  self.state.scroll = 0
  self.state.focus = "detail"
  self.cache.details[tid] = nil
  local d = details(self, tid)
  local gathering = false
  if (not d or opts.refresh) and not self.cache.jobs["ticket-" .. tid] then
    local ok, err = start_job(self, "ticket", tid)
    if not ok and opts.refresh then return nil, err end
    gathering = ok == true
  end
  gathering = gathering or self.cache.jobs["ticket-" .. tid] ~= nil
  -- Put the list cursor on it when it is visible.
  for i, t in ipairs(visible(self)) do
    if t.identifier == tid then self.state.cursor = i end
  end
  self:emit("selected", { ticket = tid })
  touch(self)
  return { ticket = tid, cached = d ~= nil, gathering = gathering, dir = ticket_dir(self, tid) }
end

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local tui = rex and rex.tui
local S = tui and {
  title = tui.style{ bold = true },
  heading = tui.style{ bold = true, fg = "cyan" },
  dim = tui.style{ dim = true },
  key = tui.style{ fg = "cyan" },
  ok = tui.style{ fg = "green" },
  bad = tui.style{ fg = "red" },
  warn = tui.style{ fg = "yellow" },
  magenta = tui.style{ fg = "magenta" },
  selected = tui.style{ reverse = true },
  tab = tui.style{ dim = true },
  tab_on = tui.style{ bold = true, reverse = true },
  query = tui.style{ fg = "magenta", bold = true },
  rule = tui.style{ dim = true },
} or {}

local function span(text, style)
  local st = style and S[style]
  if st then return st(text) end
  return text
end

local function print_line(frame, y, line)
  local parts = {}
  for _, seg in ipairs(line) do parts[#parts + 1] = span(seg[1], seg[2]) end
  if #parts > 0 then frame:print(1, y, (table.unpack or unpack)(parts)) end
end

local function draw_list(self, frame)
  local head, body = frame:cut_top(1)
  local vis = visible(self)
  local total = #(self.cache.tickets or {})
  local parts = { S.title("Tickets"), S.dim(" " .. #vis .. "/" .. total .. " · " .. self.state.scope) }
  if self.state.query ~= "" then parts[#parts + 1] = S.query(" /" .. self.state.query) end
  head:print(1, 1, (table.unpack or unpack)(parts))
  local lst = self.cache.status.list
  if self.cache.jobs.list then
    head:print_right(1, S.warn("↻"))
  elseif lst and lst.state == "error" then
    head:print_right(1, S.bad("!"))
  end
  if total == 0 then
    if lst and lst.state == "error" then
      local y = 2
      for _, l in ipairs(M.wrap(lst.message or "listing failed", body.width - 2)) do
        body:print(2, y, S.bad(l)) y = y + 1
      end
    elseif self.cache.jobs.list then
      body:print(2, 2, S.dim("Fetching tickets from Linear…"))
    elseif self.cache.deps and self.cache.deps.blocked then
      local y = 2
      for _, l in ipairs(M.wrap(self.cache.deps.problems[1], body.width - 2)) do
        body:print(2, y, S.bad(l)) y = y + 1
      end
    else
      body:print(2, 2, S.dim("No tickets. Press R to fetch them."))
    end
    return
  end
  if #vis == 0 then
    body:print(2, 2, S.dim("Nothing matches. / to search, f for scope."))
    return
  end
  self.state.cursor = M.clamp(self.state.cursor or 1, 1, #vis)
  local idw = 4
  for _, t in ipairs(vis) do idw = math.max(idw, #(t.identifier or "")) end
  local rows = {}
  for i, t in ipairs(vis) do
    local mark = t.identifier == self.state.selected and "▸" or (self.cache.cached[t.identifier] and "•" or " ")
    rows[i] = {
      span(M.status_glyph(t), M.status_style(t)),
      span(t.identifier or "", "key"),
      t.title or "",
      span(M.initials(M.name_of(t.assignee)), "dim"),
      span(mark, "ok"),
    }
  end
  -- An "auto" column takes the rest of the row, so the title gets a fixed width
  -- and the initials and cache mark still show (columns are 1 apart).
  local tw = math.max(8, body.width - idw - 1 - 2 - 1 - 4)
  for _, r in ipairs(rows) do r[3] = M.fit(r[3], tw) end
  body:list{ items = rows, columns = { 1, idw, tw, 2, 1 }, selected = self.state.cursor, selected_style = S.selected }
end

local SRC_GLYPH = { done = "✓", error = "✗", running = "…", waiting = "·", off = "-" }
local SRC_STYLE = { done = "ok", error = "bad", running = "warn", waiting = "dim", off = "dim" }

local function render(self, tab, width)
  local id = self.state.selected
  local running = id and self.cache.jobs["ticket-" .. id] and "run" or ""
  local key = table.concat({ tab, tostring(id), width, self.cache.rev or 0, self.cache.drawn_at or 0, running }, "|")
  if self.cache.render_key == key then return self.cache.render_lines end
  local now = os.time()
  local lines
  if tab == "overview" then
    local problems = {}
    for _, p in ipairs((self.cache.deps or {}).problems or {}) do problems[#problems + 1] = p end
    for name, c in pairs(self.cache.connectors or {}) do
      if c.status ~= "connected" and name ~= "Fathom" then
        problems[#problems + 1] = "claude.ai " .. name .. " isn't connected (" .. tostring(c.status) .. "). Connect it in claude.ai > Settings > Connectors."
      end
    end
    local fc = (self.cache.connectors or {}).Fathom
    if fc and fc.status ~= "connected" then
      problems[#problems + 1] = "Fathom isn't connected (" .. tostring(fc.status) .. "); the Meetings tab will be empty. Connect it in claude.ai > Settings > Connectors."
    end
    lines = M.render_overview(self.cache.overview, self.cache.tickets, width, now, { problems = problems })
  else
    local d = details(self, id)
    if d then d.running = self.cache.jobs["ticket-" .. id] ~= nil end
    if not d and self.cache.jobs["ticket-" .. tostring(id)] then d = { running = true } end
    local fn = ({ brief = M.render_brief, ticket = M.render_ticket, github = M.render_github, meetings = M.render_meetings })[tab]
    lines = fn(d, width, now)
  end
  self.cache.render_key, self.cache.render_lines = key, lines
  return lines
end

local function draw_detail(self, frame)
  local head, body = frame:cut_top(3)
  local id = self.state.selected
  local tab = self.state.tab
  if not id and tab ~= "overview" then tab = "overview" end
  -- Row 1: the ticket.
  if id then
    local t = find_ticket(self, id) or {}
    local d = details(self, id)
    local issue = d and d.ticket and d.ticket.issue or {}
    local title = issue.title or t.title or ""
    local status = issue.status or t.status
    local x = head:print(1, 1, S.title(id), "  ")
    if status then x = head:print(x, 1, span(status, M.status_style(issue.statusType and issue or t)), "  ") end
    head:print(x, 1, M.fit(title, head.width - x))
  else
    head:print(1, 1, S.title("WTF"), S.dim("  pick a ticket on the right and press enter"))
  end
  -- Row 2: tabs, and each source's progress on the right.
  local parts = {}
  for i, name in ipairs(M.TABS) do
    local label = " " .. i .. " " .. M.TAB_TITLES[name] .. " "
    local off = not id and name ~= "overview"
    parts[#parts + 1] = (name == tab) and S.tab_on(label) or (off and S.dim(label) or S.tab(label))
  end
  head:print(1, 2, (table.unpack or unpack)(parts))
  local job = id and ("ticket-" .. id)
  local st = job and self.cache.status[job]
  -- Row 3: cache age, progress or error on the left; on the right, each
  -- source's progress while gathering (or after a failure), else the scroll.
  local lines = render(self, tab, body.width)
  local maxs = math.max(0, #lines - body.height)
  self.state.scroll = M.clamp(self.state.scroll or 0, 0, maxs)
  local right, rw = nil, 0
  if id and tab ~= "overview" and st and (self.cache.jobs[job] or st.state == "error") then
    right = {}
    for _, s in ipairs(M.source_states(st)) do
      local label = " " .. s.name .. (SRC_GLYPH[s.state] or "·")
      right[#right + 1] = span(label, SRC_STYLE[s.state])
      rw = rw + M.len(label)
    end
  elseif maxs > 0 then
    right = { S.dim(string.format("%d%%", math.floor(self.state.scroll / maxs * 100 + 0.5))) }
    rw = 4
  end
  local room = math.max(10, head.width - rw - 2)
  local meta
  if tab == "overview" then
    local ov = self.cache.overview
    meta = self.cache.jobs.overview and S.warn("updating…") or S.dim(ov and ("updated " .. M.ago(ov.fetched_at, os.time())) or "")
  elseif self.cache.jobs[job] then
    meta = S.warn(M.fit("gathering: " .. tostring(st and st.message or "starting"), room))
  elseif st and st.state == "error" then
    meta = S.bad(M.fit(tostring(st.message or "failed"), room))
  else
    local at = M.cached_at(details(self, id))
    meta = S.dim(at and ("cached " .. M.ago(at, os.time()) .. " · r refresh") or "not gathered · r to gather")
  end
  head:print(1, 3, meta)
  if right then head:print_right(3, (table.unpack or unpack)(right)) end
  for y = 1, body.height do
    local line = lines[self.state.scroll + y]
    if not line then break end
    print_line(body, y, line)
  end
end

function M.draw(self, frame)
  local main, footer = frame:cut_bottom(1)
  local wide = main.width >= WIDE
  if wide then
    local lw = M.clamp(math.floor(main.width * 0.4), 38, 72)
    local left, right = main:cut_right(lw)
    local sep, list = right:cut_left(1)
    for y = 1, sep.height do sep:print(1, y, S.rule("│")) end
    local pad, detail = left:cut_left(1)
    local _ = pad
    local detail_area = detail:cut_right(1)
    draw_detail(self, detail_area)
    local _, list_area = list:cut_left(1)
    draw_list(self, list_area)
  elseif self.state.focus == "detail" then
    draw_detail(self, main)
  else
    draw_list(self, main)
  end
  local hints = {
    { key = "enter", label = "open" },
    { key = "1-5/tab", label = "tabs" },
    { key = "J/K", label = "scroll" },
    { key = "/", label = "search" },
    { key = "f", label = "scope" },
    { key = "r", label = "refresh" },
    { key = "R", label = "list" },
  }
  if not wide then table.insert(hints, 2, { key = "h/l", label = "list/detail" }) end
  footer:hints(hints)
end

---------------------------------------------------------------------------
-- Block type
---------------------------------------------------------------------------

local function move(delta)
  return function(self)
    local n = #visible(self)
    if n == 0 then return end
    self.state.cursor = M.clamp((self.state.cursor or 1) + delta, 1, n)
  end
end

local function scroll(delta)
  return function(self)
    self.state.scroll = math.max(0, (self.state.scroll or 0) + delta)
  end
end

local function set_tab(self, name)
  if not name then return end
  self.state.tab = name
  self.state.scroll = 0
  self.state.focus = "detail"
end

local function open_cursor(self)
  local t = visible(self)[self.state.cursor or 1]
  if t then select_ticket(self, t.identifier) end
end

local keys = {
  j = move(1), down = move(1), k = move(-1), up = move(-1),
  g = function(self) self.state.cursor = 1 end,
  ["shift+g"] = function(self) self.state.cursor = math.max(1, #visible(self)) end,
  enter = open_cursor,
  ["shift+j"] = scroll(3), ["shift+k"] = scroll(-3),
  ["ctrl+d"] = scroll(15), ["ctrl+u"] = scroll(-15),
  space = scroll(15), b = scroll(-15),
  tab = function(self) set_tab(self, M.next_in(M.TABS, self.state.tab, 1)) end,
  ["shift+tab"] = function(self) set_tab(self, M.next_in(M.TABS, self.state.tab, -1)) end,
  o = function(self) set_tab(self, "overview") end,
  h = function(self) self.state.focus = "list" end,
  left = function(self) self.state.focus = "list" end,
  l = function(self) self.state.focus = "detail" end,
  right = function(self) self.state.focus = "detail" end,
  escape = function(self)
    if self.state.query ~= "" then self.state.query = "" self.state.cursor = 1
    else self.state.focus = "list" end
  end,
  f = function(self)
    self.state.scope = M.next_in(M.SCOPES, self.state.scope, 1)
    self.state.cursor = 1
  end,
  ["/"] = function(self)
    local q = self:input{ title = "Search tickets (words match ID, title, people, project, labels)" }
    if q then
      self.state.query = M.trim(q)
      self.state.cursor = 1
      self.state.focus = "list"
    end
  end,
  r = function(self)
    if self.state.selected and self.state.tab ~= "overview" then
      select_ticket(self, self.state.selected, { refresh = true, tab = self.state.tab })
    else
      start_job(self, "overview")
    end
  end,
  ["shift+r"] = function(self)
    start_job(self, "list")
  end,
}
for i, name in ipairs(M.TABS) do keys[tostring(i)] = function(self) set_tab(self, name) end end

local function job_summary(self)
  local out = {}
  for job in pairs(self.cache.jobs) do
    local st = self.cache.status[job] or {}
    out[#out + 1] = { job = job, step = st.step, message = st.message, steps = st.steps }
  end
  table.sort(out, function(a, b) return a.job < b.job end)
  return out
end

function M.declare()
  rex.block_type{
    name = FLAVOR,
    title = "WTF",
    description = "Context on any Linear ticket: lists every ticket, and for the one you pick gathers its Linear history and comments, linked GitHub PRs (reviews, checks, commits), matching Fathom meeting excerpts, and a cited brief of what it is, where it stands and what's blocking. Use it when you or the user need to get up to speed on a ticket; it is read-only and caches everything under .agents/wtf.",
    options = {
      root = "string?", cache = "string?", linear = "object?", github = "object?", fathom = "boolean?",
      models = "object?", refresh_minutes = "number?", max_budget_usd = "number?",
      gatherer = "string?", autostart = "boolean?", start_timeout = "number?",
    },

    create = function(self)
      -- create also runs on restore: keep the saved state.
      M.init(self.state)
      self.cache.jobs, self.cache.status, self.cache.details, self.cache.cached = {}, {}, {}, {}
      self.cache.dir = cache_dir(self.options)
      self.cache.gatherer = self.options.gatherer or (widget_dir() .. "/bin/wtf-gather")
      -- Check the programs gathering needs before anything can start a job, the
      -- way they will be run: by absolute path, on PATH or in the usual places
      -- (a shell's `command -v` would search the Rex service's bare PATH).
      local missing = {}
      self.cache.programs = {}
      for _, c in ipairs(M.need_names()) do
        self.cache.programs[c] = F.find(c)
        if not self.cache.programs[c] then missing[c] = true end
      end
      self.cache.deps = M.dependency_problems(missing, self.options.gatherer ~= nil)
      exec({ "mkdir", "-p", self.cache.dir .. "/status" })
      local gi = self.cache.dir .. "/.gitignore"
      if not read(gi) then write(gi, "*\n") end
      write(self.cache.dir .. "/config.json", rex.json.encode(gather_config(self.options)))
      load_list(self)
      scan_cached(self)
      -- Pick up jobs that were running when the block was restored.
      for _, job in ipairs({ "list", "overview", self.state.selected and ("ticket-" .. self.state.selected) or nil }) do
        local _, st = read_status(self, job)
        if st and st.state == "running" and pid_alive(st.pid) then
          self.cache.jobs[job] = { started = os.time(), adopted = true }
          self.cache.status[job] = st
        elseif st then
          self.cache.status[job] = st
        end
      end
      if self.options.autostart ~= false and not self.cache.overview and self.cache.list_at then
        start_job(self, "overview")
      end
      self:every(1, function() tick(self) end)
      tick(self)
    end,

    draw = function(self, frame) M.draw(self, frame) end,
    keys = keys,

    methods = {
      get = {
        description = "Return the widget's state: cache folder, scope, search, tab, selected ticket, ticket counts, the visible tickets (identifier, title, status, assignee), running jobs, connector status, missing programs (problems) and where each program it runs was found (programs).",
        args = { limit = "integer?" },
        run = function(self, a)
          local vis = visible(self)
          local list = {}
          for i = 1, math.min(#vis, (a and a.limit) or 50) do
            local t = vis[i]
            list[i] = { identifier = t.identifier, title = t.title, status = t.status, assignee = M.name_of(t.assignee),
              project = M.name_of(t.project), updatedAt = t.updatedAt, cached = self.cache.cached[t.identifier] == true }
          end
          return {
            dir = self.cache.dir, scope = self.state.scope, query = self.state.query, tab = self.state.tab,
            selected = self.state.selected, total = #(self.cache.tickets or {}), visible = #vis, tickets = list,
            listed_at = self.cache.list_at and os.date("!%Y-%m-%dT%H:%M:%SZ", self.cache.list_at) or nil,
            jobs = job_summary(self), connectors = self.cache.connectors,
            problems = (self.cache.deps or {}).problems or {}, programs = self.cache.programs,
          }
        end,
      },
      select = {
        description = "Open a ticket (ticket = \"ABC-123\") in the widget. Shows its cached context at once, or starts gathering it (Linear, GitHub, Fathom, then the brief) when there is none. tab picks brief, ticket, github or meetings. Returns { ticket, cached, gathering, dir }.",
        args = { ticket = "string", tab = "string?" },
        run = function(self, a)
          if a.tab and not M.TAB_TITLES[a.tab] then error("tab must be one of brief, ticket, github, meetings, overview", 0) end
          local r, err = select_ticket(self, a.ticket, { tab = a.tab })
          if not r then error(err, 0) end
          return r
        end,
      },
      context = {
        description = "Return a ticket's cached context without fetching: the brief (markdown), title, status, assignee, links (Linear, PRs, meetings), the cache files and when they were gathered. ticket defaults to the selected one. cached = false means nothing is gathered yet: call select or refresh.",
        args = { ticket = "string?" },
        run = function(self, a)
          local id = M.ticket_id(a.ticket or self.state.selected or "")
          if not id then error("name a ticket like ABC-123 (no ticket is selected)", 0) end
          self.cache.details[id] = nil
          local r = M.context(id, details(self, id), ticket_dir(self, id))
          r.gathering = self.cache.jobs["ticket-" .. id] ~= nil
          return r
        end,
      },
      refresh = {
        description = "Gather again in the background: a ticket's context (ticket = \"ABC-123\"), or the ticket list and overview when ticket is omitted. Returns at once; watch the gathered or listed event.",
        args = { ticket = "string?" },
        run = function(self, a)
          if a.ticket then
            local id = M.ticket_id(a.ticket)
            if not id then error("\"" .. a.ticket .. "\" isn't a ticket ID like ABC-123", 0) end
            local ok, err = start_job(self, "ticket", id)
            if not ok then error(err, 0) end
            return { ticket = id, gathering = true }
          end
          local ok, err = start_job(self, "list")
          if not ok then error(err, 0) end
          return { list = true, gathering = true }
        end,
      },
      set_filter = {
        description = "Change what the ticket list shows: scope open (not done or canceled), mine (assigned to the Linear user) or all, and query (words that must all match the ID, title, status, people, project or labels; \"\" clears it). Returns the visible count.",
        args = { scope = "string?", query = "string?" },
        run = function(self, a)
          if a.scope then
            local ok = false
            for _, s in ipairs(M.SCOPES) do if s == a.scope then ok = true end end
            if not ok then error("scope must be open, mine or all", 0) end
            self.state.scope = a.scope
          end
          if a.query then self.state.query = M.trim(a.query) end
          self.state.cursor = 1
          return { scope = self.state.scope, query = self.state.query, visible = #visible(self) }
        end,
      },
      show = {
        description = "Switch the tab the user sees: brief, ticket, github, meetings or overview.",
        args = { tab = "string" },
        run = function(self, a)
          if not M.TAB_TITLES[a.tab] then error("tab must be one of brief, ticket, github, meetings, overview", 0) end
          set_tab(self, a.tab)
          return { tab = a.tab }
        end,
      },
    },

    events = {
      selected = { ticket = "string" },
      gathered = { ticket = "string", ok = "boolean", message = "string" },
      listed = { count = "integer", ok = "boolean", message = "string" },
    },
  }
end

if rex and rex.block_type then M.declare() end

return M
