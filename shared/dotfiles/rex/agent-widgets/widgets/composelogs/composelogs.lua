-- Compose logs: a Rex block that follows the logs of a Docker Compose project
-- (or a list of containers), with a stable color per service, highlighted log
-- levels, JSON logs on one line, filters and a bounded scrollback.
--
-- Flavor:  com.agentwidgets.composelogs.composelogs
-- Options: { dir, compose, project, containers, services, tail, max_lines,
--            timestamps, poll, title }
-- Methods: get, tail, set_filter, pause, resume, clear_logs, toggle_service,
--          set_timestamps, rescan
-- Events:  service_exited, service_restarted, error_logged, status_changed
--
-- Read-only: it runs `docker compose config`, `docker ps` and `docker logs`,
-- and never starts, stops or changes containers.
-- TODO(v2): an opt-in key/method to start the stack (docker compose up -d).
--
-- How it streams: one plugin-wide loop (a single rex.after callback that
-- never returns while blocks are open) serves every block. Every `poll`
-- seconds it runs `docker ps` for each block, and it starts one
-- `docker logs --follow --timestamps` process per container. A follower ends
-- when its container stops or is removed. The loop sees that through
-- h:running() and starts a new follower once the container runs again, with
-- --since set to the last line seen, so nothing repeats.
-- Why one loop: a command lives only as long as the callback that started
-- it; Rex runs rex.after callbacks one at a time; and a block's own
-- self:after that waits holds up that block's methods.
--
-- See widgets/composelogs/README.md (people) and widgets/composelogs/AGENTS.md (agents).

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/composelogs"):gsub("/", ".")
local M = require(here .. ".model")
-- docker by absolute path: the Rex service's PATH can be bare (no docker on
-- it). F.exec and F.start find it on PATH or in the usual places, or fail with
-- "docker isn't on the Rex server's PATH or in the usual places".
local F = require(here:gsub("widgets%.composelogs$", "") .. "scripts.lib.find_program")

local tui = rex and rex.tui
local unpack = table.unpack or unpack
local FOREVER = 10 * 365 * 24 * 3600 -- seconds; rex.exec needs a timeout above zero

---------------------------------------------------------------------------
-- Styles
---------------------------------------------------------------------------

local S = tui and {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  sep = tui.style{ dim = true },
  running = tui.style{ fg = "green" },
  exited = tui.style{ fg = "red" },
  restarting = tui.style{ fg = "yellow" },
  other = tui.style{ dim = true },
  hidden = tui.style{ dim = true, strikethrough = true },
  paused = tui.style{ fg = "yellow", bold = true },
  search = tui.style{ fg = "magenta", bold = true },
  key = tui.style{ dim = true },
  val = tui.style{},
  problem = tui.style{ fg = "yellow", bold = true },
  code = tui.style{ fg = "cyan" },
  levels = {
    FATAL = tui.style{ fg = "red", bold = true, reverse = true },
    ERROR = tui.style{ fg = "red", bold = true },
    WARN = tui.style{ fg = "yellow", bold = true },
    INFO = tui.style{ fg = "green" },
    DEBUG = tui.style{ dim = true },
  },
  line = {
    ERROR = tui.style{ fg = "red" },
    FATAL = tui.style{ fg = "red" },
  },
} or {}

local svc_styles = {}
local function svc_style(name)
  if not tui then return function(x) return x end end
  local i = M.color_index(name)
  if not svc_styles[i] then svc_styles[i] = tui.style{ fg = M.PALETTE[i], bold = true } end
  return svc_styles[i]
end

local function status_style(st)
  if st == "running" then return S.running
  elseif st == "exited" or st == "dead" then return S.exited
  elseif st == "restarting" then return S.restarting end
  return S.other
end

local DOT = { running = "●", restarting = "◐", exited = "○", dead = "○", paused = "◑", created = "◌" }

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local function header_text(info)
  if info.mode == "containers" then return "containers" end
  return info.project or "…"
end

local function draw_line(frame, y, e, width, view, pad)
  local parts = {}
  if view.timestamps then
    parts[#parts + 1] = S.dim(e.ts and M.short_time(e.ts) or string.rep(" ", 12))
    parts[#parts + 1] = " "
  end
  local name = e.service
  if #name < pad then name = name .. string.rep(" ", pad - #name) end
  parts[#parts + 1] = svc_style(e.service)(name:sub(1, pad))
  parts[#parts + 1] = S.sep(" | ")
  local body = S.line[e.level]
  for _, seg in ipairs(e.segs) do
    local kind, text = seg[1], seg[2]
    if kind == "level" then
      parts[#parts + 1] = S.levels[seg[3] or text] and S.levels[seg[3] or text](text) or text
    elseif kind == "key" then
      parts[#parts + 1] = S.key(text)
    elseif body then
      parts[#parts + 1] = body(text)
    else
      parts[#parts + 1] = text
    end
  end
  frame:print(1, y, unpack(parts))
end

local function draw(self, frame)
  local view, buf, info = self.state, self.cache.buf, self.cache.info or {}
  if not buf then frame:print(2, 2, S.dim("Starting…")) return end

  local header, rest = frame:cut_top(2)
  local show_bar = view.search ~= "" or view.paused or info.docker_error or info.note
  local bar
  if show_bar then bar, rest = rest:cut_top(1) end
  local body, footer = rest:cut_bottom(1)

  -- Row 1: title · project, and the status counts on the right.
  local title = self.options.title or "Compose logs"
  local c = M.status_counts(buf)
  if info.problem then
    header:print_right(1, S.problem("needs settings"))
  elseif info.status == "docker" then
    header:print_right(1, S.exited("docker unavailable"))
  elseif #buf.services == 0 or not M.any_running(buf) and c.exited == 0 then
    header:print_right(1, S.other(info.status == "resolving" and "looking…" or "not running"))
  else
    local p = {}
    p[#p + 1] = S.running(c.running .. " running")
    p[#p + 1] = S.dim(" · ")
    p[#p + 1] = (c.exited > 0 and S.exited or S.dim)(c.exited .. " exited")
    p[#p + 1] = S.dim(" · ")
    p[#p + 1] = (c.restarting > 0 and S.restarting or S.dim)(c.restarting .. " restarting")
    header:print_right(1, unpack(p))
  end
  header:print(1, 1, S.title(title), S.dim(" · "), header_text(info))

  -- Row 2: numbered services with their status; hidden ones struck through.
  local chips = {}
  for i, name in ipairs(buf.services) do
    local st = buf.svc[name].status
    if i > 1 then chips[#chips + 1] = "  " end
    local num = i <= 9 and (i .. " ") or ""
    if view.hidden[name] then
      chips[#chips + 1] = S.hidden(num .. name)
    else
      chips[#chips + 1] = S.dim(num)
      chips[#chips + 1] = svc_style(name)(name)
    end
    chips[#chips + 1] = " "
    chips[#chips + 1] = status_style(st)(DOT[st] or "·")
  end
  if #chips > 0 then header:print(1, 2, unpack(chips)) end

  -- Optional bar: search, paused, docker errors.
  if bar then
    local p = {}
    if view.paused then
      p[#p + 1] = S.paused("paused" .. (buf.unseen > 0 and (" +" .. buf.unseen .. " new") or ""))
      p[#p + 1] = "  "
    end
    if view.search ~= "" then
      p[#p + 1] = S.dim("search ")
      p[#p + 1] = S.search(view.search)
      p[#p + 1] = "  "
    end
    if info.docker_error then p[#p + 1] = S.exited(info.docker_error)
    elseif info.note then p[#p + 1] = S.problem(info.note) end
    bar:print(1, 1, unpack(p))
  end

  -- Body.
  if info.problem then
    for i, l in ipairs(M.help_lines(info.problem)) do
      if i > body.height then break end
      local style = i == 1 and S.problem or (l:find("^  +[{.\"]") and S.code or nil)
      body:print(1, i, style and style(l) or l)
    end
  else
    local rows, nvis = M.window(buf, view, body.height)
    if #rows == 0 then
      local msg
      if info.status == "resolving" then msg = "Reading the compose project…"
      elseif #buf.lines > 0 and nvis == 0 then msg = "No lines match the filter. Press / to change the search, 0 to show every service."
      elseif not M.any_running(buf) then
        msg = (info.mode == "containers" and "None of these containers is running." or
          ("Project " .. tostring(info.project) .. " isn't running.")) ..
          " Waiting for it to start (this widget never starts it)."
      else msg = "Waiting for log lines…" end
      body:print(2, 2, S.dim(msg))
    else
      local pad = 0
      for _, n in ipairs(buf.services) do if not view.hidden[n] and #n > pad then pad = #n end end
      if pad > 16 then pad = 16 end
      for i, e in ipairs(rows) do draw_line(body, i, e, body.width, view, pad) end
    end
  end

  footer:hints{
    { key = "1-9", label = "service" },
    { key = "0", label = "all" },
    { key = "/", label = "search" },
    { key = "space", label = view.paused and "follow" or "pause" },
    { key = "G", label = "newest" },
    { key = "t", label = "time" },
    { key = "c", label = "clear" },
    { key = "j/k", label = "scroll" },
  }
end

---------------------------------------------------------------------------
-- Docker
---------------------------------------------------------------------------

local function exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function decode(s) return rex.json.decode(s) end

local function first_line(s)
  return M.trim((tostring(s or ""):match("[^\n]*%S[^\n]*") or ""))
end

local function redraw(self)
  self.cache.dirty = true
end

-- Work out the project and its services. Returns info fields, or a problem.
local function resolve(self)
  local target, problem = M.target(self.options, { exists = exists })
  if not target then return { problem = problem } end
  if target.mode == "containers" then
    return { mode = "containers", containers = target.containers, services = target.containers }
  end
  if target.mode == "project" then
    return { mode = "project", project = target.project, dir = target.dir }
  end
  -- Compose: ask Docker Compose itself (it reads .env, override files,
  -- COMPOSE_FILE and `name:`), and fall back to reading the files.
  local argv = { "docker", "compose", "--project-directory", target.dir }
  if target.explicit then argv[#argv + 1] = "-f"; argv[#argv + 1] = target.file end
  for _, v in ipairs({ "config", "--format", "json" }) do argv[#argv + 1] = v end
  local r, err = F.exec(argv, { cwd = target.dir })
  if r and r.ok then
    local ok, cfg = pcall(decode, r.stdout)
    local parsed = ok and M.from_config(cfg)
    if parsed then
      local names = {}
      for i, s in ipairs(parsed.services) do names[i] = s.name end
      local project = M.normalize_project(parsed.name or "")
      if project == "" then project = M.project_name({}, nil, target.dir) end
      return { mode = "compose", project = project, path = target.file, dir = target.dir, services = names }
    end
  end
  local docker_msg = r and first_line(r.stderr) or err
  -- Fallback: read the files ourselves.
  local env = M.compose_env(M.parse_env(read_file(target.dir .. "/.env") or ""), os.getenv)
  local files = { target.file }
  if not target.explicit then
    for _, o in ipairs(M.override_candidates(target.file)) do
      if exists(o) then files[#files + 1] = o break end
    end
  end
  local parsed = {}
  for _, f in ipairs(files) do
    local c, perr = M.parse_compose(read_file(f) or "", env)
    if not c then
      return { problem = { reason = M.basename(f) .. " can't be read: " .. perr, looked_in = M.dirname(f),
                           looked_for = { M.basename(f) }, detail = docker_msg } }
    end
    parsed[#parsed + 1] = c
  end
  local merged = M.merge_compose(parsed)
  local names = {}
  for i, s in ipairs(merged.services) do names[i] = s.name end
  return {
    mode = "compose", project = M.project_name(env, merged.name, target.dir), path = target.file,
    dir = target.dir, services = names, note = docker_msg and ("docker compose config failed: " .. docker_msg) or nil,
  }
end

-- `docker ps` rows for what this block follows.
local function list_containers(info)
  local argv = { "docker", "ps", "-a", "--no-trunc", "--format", "{{json .}}" }
  if info.mode ~= "containers" then
    table.insert(argv, 4, "--filter")
    table.insert(argv, 5, "label=com.docker.compose.project=" .. info.project)
  end
  local r, err = F.exec(argv)
  if not r then return nil, err end
  if not r.ok then return nil, first_line(r.stderr) end
  local rows = {}
  local want
  if info.mode == "containers" then
    want = {}
    for _, n in ipairs(info.containers) do want[n] = true end
  end
  for line in (r.stdout .. "\n"):gmatch("(.-)\n") do
    if line:sub(1, 1) == "{" then
      local ok, row = pcall(decode, line)
      local p = ok and M.parse_ps_row(row)
      if p then
        if want then
          if want[p.name] then p.service = p.name; rows[#rows + 1] = p end
        else
          rows[#rows + 1] = p
        end
      end
    end
  end
  -- StartedAt and RestartCount, so a restart between two polls is seen
  -- (docker ps doesn't report them). Best effort: without them, only state
  -- changes count.
  if #rows > 0 then
    local ia = { "docker", "inspect", "--format", "{{.Id}} {{.State.StartedAt}} {{.RestartCount}}" }
    for _, row in ipairs(rows) do ia[#ia + 1] = row.id end
    local ir = F.exec(ia)
    if ir and ir.stdout then M.add_inspect(rows, M.parse_inspect(ir.stdout)) end
  end
  return rows
end

local function emit(self, name, payload)
  if self.cache.closed then return end
  local ok, err = pcall(self.emit, self, name, payload)
  if not ok then rex.log("warn", "composelogs: emit " .. name .. ": " .. tostring(err)) end
end

local function on_line(self, f, line, cont)
  local buf = self.cache.buf
  if cont then
    -- The rest of a line too long to arrive in one piece: no timestamp of
    -- its own, so it carries on the entry before it.
    if f.last_entry then M.extend(f.last_entry, line) redraw(self) end
    return
  end
  -- A new line: until it becomes an entry, its continuations have nothing to
  -- extend (not the entry before it, if this one is skipped or a CLI message).
  f.last_entry = nil
  local ts, text = M.parse_docker_line(line)
  if not ts then
    -- Not a container line: a message from the docker CLI itself.
    if M.trim(line) ~= "" then self.cache.info.docker_error = M.trim(line) end
    return
  end
  local key = M.ts_key(ts)
  if f.since_key and key <= f.since_key then return end
  self.cache.last_key[f.id] = key
  local e = M.push(buf, { service = f.service, ts = ts, text = text }, decode, self.state)
  f.last_entry = e
  -- Only lines written after the follower started are news (not the backlog).
  if (e.level == "ERROR" or e.level == "FATAL") and key >= f.live_after then
    local n = M.error_due(buf, f.service, os.time())
    if n then emit(self, "error_logged", { service = f.service, text = e.plain:sub(1, 500), count = n }) end
  end
  redraw(self)
end

-- Start following one container's logs. The process lives as long as the
-- coroutine that started it, which is the plugin-wide loop below.
local function start_follower(self, row)
  local cache = self.cache
  local since = cache.last_key[row.id]
  local f = { id = row.id, service = row.service or row.name, since_key = since,
              live_after = os.date("!%Y-%m-%dT%H:%M:%S", os.time() - 1) .. ".000000000",
              pending = { out = "", err = "" }, st = { out = {}, err = {} }, started = os.time() }
  local argv = { "docker", "logs", "--follow", "--timestamps" }
  if since then
    argv[#argv + 1] = "--since"
    argv[#argv + 1] = (since:gsub("%.(%d+)$", ".%1Z"))
  else
    argv[#argv + 1] = "--tail"
    argv[#argv + 1] = tostring(math.max(0, tonumber(self.options.tail) or M.DEFAULT_TAIL))
  end
  argv[#argv + 1] = row.id
  local function feed(stream)
    return function(chunk)
      if cache.closed then return end
      local lines, conts
      lines, f.pending[stream], conts = M.split_lines(f.pending[stream], chunk, f.st[stream])
      for i, l in ipairs(lines) do on_line(self, f, l, conts[i]) end
    end
  end
  -- rex.exec has a default timeout; a follower runs as long as its container.
  local h, err = F.start(argv, { stdout = feed("out"), stderr = feed("err"), timeout = FOREVER })
  if not h then
    cache.info.docker_error = "docker logs: " .. tostring(err)
    return
  end
  f.h = h
  cache.followers[row.id] = f
end

-- Forget followers whose process ended (their container stopped or went away).
local function reap(self)
  local cache = self.cache
  for id, f in pairs(cache.followers) do
    if f.h and not f.h:running() then
      for _, stream in ipairs({ "out", "err" }) do
        if f.pending[stream] ~= "" then
          on_line(self, f, f.pending[stream], f.st[stream].cont)
          f.pending[stream] = ""
        end
      end
      cache.followers[id] = nil
      -- A follower that exits at once (while its container may keep
      -- running) waits a growing while before the next try.
      M.follower_ended(cache.backoff, id, f.started, os.time())
      redraw(self)
    end
  end
end

-- Fold one `docker ps` result into the status and emit events. Returns the
-- containers that need a follower. Nothing in here waits, so it can run under
-- pcall (rex.exec can't wait inside pcall).
local function apply(self, rows, err)
  local cache, info = self.cache, self.cache.info
  local launch = {}
  if not rows then
    info.status = "docker"
    info.docker_error = "docker: " .. tostring(err)
    redraw(self)
    return launch
  end
  info.docker_error = nil
  if type(self.options.services) == "table" and #self.options.services > 0 then
    local only = {}
    for _, s in ipairs(self.options.services) do only[s] = true end
    local kept = {}
    for _, r in ipairs(rows) do if only[r.service or r.name] then kept[#kept + 1] = r end end
    rows = kept
  end
  cache.polls = cache.polls + 1
  local before = M.status_counts(cache.buf)
  local changes = M.apply_status(cache.buf, rows)
  local after = M.status_counts(cache.buf)
  info.status = M.any_running(cache.buf) and "running" or "not running"
  for _, ch in ipairs(changes) do
    if ch.kind == "exited" then
      emit(self, "service_exited", { service = ch.service, container = ch.container, exit_code = ch.exit_code or -1 })
    else
      emit(self, "service_restarted", { service = ch.service, container = ch.container, recreated = ch.kind == "recreated" })
    end
  end
  -- The first poll only learns the counts; it doesn't announce them.
  if cache.polls > 1 and (before.running ~= after.running or before.exited ~= after.exited
      or before.restarting ~= after.restarting) then
    emit(self, "status_changed", { running = after.running, exited = after.exited, restarting = after.restarting })
  end
  -- One follower per container: always for running ones; once for stopped
  -- ones, to show how they ended.
  for _, r in ipairs(rows) do
    if not cache.followers[r.id] and M.may_follow(cache.backoff, r.id, os.time()) then
      local running = r.state == "running" or r.state == "paused"
      if running or not cache.fetched[r.id] then
        cache.fetched[r.id] = true
        launch[#launch + 1] = r
      end
    end
  end
  redraw(self)
  return launch
end

local function stop_all(self)
  for id, f in pairs(self.cache.followers or {}) do
    if f.h then pcall(f.h.kill, f.h) end
    self.cache.followers[id] = nil
  end
end

-- One step of one block: resolve it once, reap ended followers, and poll
-- `docker ps` when due. Runs inside the plugin-wide loop.
local function step(self)
  local cache = self.cache
  if cache.gen ~= cache.resolved_gen then
    cache.resolved_gen = cache.gen
    cache.info = { status = "resolving" }
    redraw(self)
    local info = resolve(self)
    info.status = info.problem and "problem" or "starting"
    cache.info = info
    if not info.problem then
      local names = info.services or {}
      if type(self.options.services) == "table" and #self.options.services > 0 then names = self.options.services end
      M.set_services(cache.buf, names)
    end
    redraw(self)
  end
  if cache.info.problem then return end
  reap(self)
  local now = os.time()
  if now < (cache.next_poll or 0) then return end
  cache.next_poll = now + math.max(1, tonumber(self.options.poll) or 2)
  local rows, derr = list_containers(cache.info)
  if cache.closed then return end
  local ok, launch = pcall(apply, self, rows, derr)
  if not ok then
    rex.log("warn", "composelogs: poll failed: " .. tostring(launch))
    cache.info.docker_error = tostring(launch)
    redraw(self)
    return
  end
  for _, r in ipairs(launch) do start_follower(self, r) end
end

-- The plugin-wide loop. Rex runs rex.after callbacks one at a time (a second
-- one waits until the first returns), and a command lives only as long as the
-- callback that started it. So a single long-running callback serves every
-- block: it starts all the `docker logs` processes and polls `docker ps`.
-- (A block's own self:after would do, but while it waits the block's methods
-- can't run.)
local blocks = {}       -- block id -> self
local loop = { running = false, beat = 0 }

local function run_loop()
  loop.running = true
  while next(blocks) do
    loop.beat = os.time()
    local list = {}
    for id, self in pairs(blocks) do list[#list + 1] = self end
    for _, self in ipairs(list) do
      if self.cache.closed then
        stop_all(self)
        blocks[self.id] = nil
      else
        step(self)
      end
    end
    rex.sleep(0.25)
  end
  loop.running = false
end

-- Start the loop if it isn't running, or if it died (no beat for 10s).
local function ensure_loop()
  if loop.running and os.time() - loop.beat < 10 then return end
  loop.beat = os.time()
  rex.after(0, run_loop)
end

local function start(self)
  local cache = self.cache
  cache.gen = (cache.gen or 0) + 1
  cache.buf = cache.buf or M.new_buffer(self.options)
  cache.followers = cache.followers or {}
  cache.fetched, cache.last_key = cache.fetched or {}, cache.last_key or {}
  cache.backoff = cache.backoff or {}
  cache.polls = cache.polls or 0
  cache.next_poll = 0
  cache.info = cache.info or { status = "resolving" }
  blocks[self.id] = self
  ensure_loop()
end

---------------------------------------------------------------------------
-- Block type
---------------------------------------------------------------------------

local function scroll(delta)
  return function(self)
    local buf = self.cache.buf
    if not buf then return end
    M.scroll(buf, self.state, delta)
    self.state.rev = self.state.rev + 1
  end
end

local function toggle_key(i)
  return function(self)
    if self.cache.buf and M.toggle_service(self.cache.buf, self.state, i) then
      self.cache.buf.scroll = 0
      self.state.rev = self.state.rev + 1
    end
  end
end

local function need_buf(self)
  if not self.cache.buf then error("the widget is still starting", 0) end
  return self.cache.buf
end

local keys = {
  j = scroll(-1), down = scroll(-1),
  k = scroll(1), up = scroll(1),
  ["ctrl+d"] = scroll(-10), page_down = scroll(-10),
  ["ctrl+u"] = scroll(10), page_up = scroll(10),
  g = function(self)
    local buf = self.cache.buf
    if buf then M.scroll(buf, self.state, #buf.lines) self.state.rev = self.state.rev + 1 end
  end,
  ["shift+g"] = function(self) if self.cache.buf then M.follow(self.cache.buf, self.state) end self.state.rev = self.state.rev + 1 end,
  ["end"] = function(self) if self.cache.buf then M.follow(self.cache.buf, self.state) end self.state.rev = self.state.rev + 1 end,
  space = function(self)
    local buf = self.cache.buf
    if not buf then return end
    if self.state.paused then M.follow(buf, self.state) else M.pause(buf, self.state) end
  end,
  p = function(self)
    local buf = self.cache.buf
    if not buf then return end
    if self.state.paused then M.follow(buf, self.state) else M.pause(buf, self.state) end
  end,
  t = function(self) self.state.timestamps = not self.state.timestamps end,
  c = function(self) if self.cache.buf then M.clear_lines(self.cache.buf) self.state.rev = self.state.rev + 1 end end,
  ["0"] = function(self) self.state.hidden = {} if self.cache.buf then self.cache.buf.scroll = 0 end end,
  r = function(self) if self.cache.info and self.cache.info.problem then start(self) end end,
  ["/"] = function(self)
    local text = self:input{ title = "Search (text, or /lua pattern/; empty clears)", value = self.state.search }
    if text == nil then return end
    text = M.trim(text)
    if M.compile_search(text) or text == "" then
      self.state.search = text
      if self.cache.buf then self.cache.buf.scroll = 0 end
    end
  end,
}
for i = 1, 9 do keys[tostring(i)] = toggle_key(i) end

local function info_for(self)
  local info = self.cache.info or {}
  return {
    mode = info.mode, project = info.project,
    -- path: only a compose file the block was given (widgets.json "file"),
    -- so the opener matches entries without a file by flavor and label. The
    -- option itself, not info.path: that is nil while resolving, and the
    -- opener would open a duplicate pane then.
    path = self.options.compose, compose_file = info.path,
    dir = info.dir or self.options.dir,
    status = info.status, docker_error = info.docker_error, note = info.note,
    -- Where docker was found (nil: not found; docker_error then says so).
    docker = F.find("docker"),
    problem = info.problem and table.concat(M.help_lines(info.problem), "\n") or nil,
  }
end

function M.declare()
  rex.block_type{
    name = M.FLAVOR,
    title = "Compose logs",
    description = "Follows the logs of a Docker Compose project (or named containers) in a pane, colored per service, with log levels highlighted, JSON logs on one line, filters and service status. Use it to watch a running stack, or to read its recent logs with the tail method without opening a terminal. It only reads; it never starts or stops containers.",
    options = {
      dir = "string?", compose = "string?", project = "string?", containers = "array?",
      services = "array?", tail = "integer?", max_lines = "integer?", timestamps = "boolean?",
      poll = "number?", title = "string?",
    },

    create = function(self)
      -- create runs again on restore: view settings live in state; the buffer
      -- is rebuilt from `docker logs --tail`.
      M.init_view(self.state, self.options)
      if not self.cache.started then
        self.cache.started = true
        self:every(0.15, function()
          if self.cache.dirty then
            self.cache.dirty = false
            self.state.rev = (self.state.rev or 0) + 1
          end
          if not self.cache.closed then ensure_loop() end
        end)
        start(self)
      end
    end,

    close = function(self)
      self.cache.closed = true
      stop_all(self)
    end,

    draw = draw,
    keys = keys,

    methods = {
      get = {
        description = "Return the mode (compose, project or containers), project, compose path, status, each service with its index, status, exit code, containers and whether it is shown, the counts, and the view (paused, search, timestamps). problem holds the help text when there is nothing to follow. docker is where the docker program was found (absent when it can't be found; docker_error then says so).",
        run = function(self)
          local buf = need_buf(self)
          return M.snapshot(buf, self.state, info_for(self))
        end,
      },
      tail = {
        description = "Return recent log lines as plain text (\"service | time text\", JSON logs on one line). service limits it to one service, lines is how many (default 50), grep keeps lines containing the text (case-insensitive) or matching a /lua pattern/. timestamps = false drops the times.",
        args = { service = "string?", lines = "integer?", grep = "string?", timestamps = "boolean?" },
        run = function(self, a)
          local r, err = M.tail(need_buf(self), a or {})
          if not r then error(err, 0) end
          return r
        end,
      },
      set_filter = {
        description = "Change what the pane shows: services = the services to show (empty list: all), hide = services to hide, search = text or /lua pattern/ (\"\" clears). Returns the filter. Doesn't affect tail.",
        args = { services = "array?", hide = "array?", search = "string?" },
        run = function(self, a)
          local r, err = M.set_filter(need_buf(self), self.state, a or {})
          if not r then error(err, 0) end
          self.state.rev = self.state.rev + 1
          return r
        end,
      },
      toggle_service = {
        description = "Show or hide one service, by name or 1-based index. Returns { service, shown }.",
        args = { service = "string?", index = "integer?" },
        run = function(self, a)
          a = a or {}
          local name, shown = M.toggle_service(need_buf(self), self.state, a.service or a.index)
          if not name then error(shown, 0) end
          self.state.rev = self.state.rev + 1
          return { service = name, shown = shown }
        end,
      },
      pause = {
        description = "Freeze the pane where it is; lines keep arriving and are counted as new.",
        run = function(self) M.pause(need_buf(self), self.state) return { paused = true } end,
      },
      resume = {
        description = "Follow again: jump to the newest line and keep up.",
        run = function(self) M.follow(need_buf(self), self.state) return { paused = false } end,
      },
      clear_logs = {
        description = "Empty the pane's scrollback (the containers' logs are untouched). Returns how many lines were removed.",
        run = function(self)
          local n = M.clear_lines(need_buf(self))
          self.state.rev = self.state.rev + 1
          return { removed = n }
        end,
      },
      set_timestamps = {
        description = "Show (on = true) or hide the time before each line.",
        args = { on = "boolean" },
        run = function(self, a) self.state.timestamps = a.on == true return { timestamps = self.state.timestamps } end,
      },
      rescan = {
        description = "Look for the compose project again (after fixing the compose file or creating it). Returns { started = true }; call get for the result.",
        run = function(self)
          stop_all(self)
          self.cache.buf = M.new_buffer(self.options)
          self.cache.fetched, self.cache.last_key, self.cache.polls, self.cache.backoff = {}, {}, 0, {}
          start(self)
          return { started = true }
        end,
      },
    },

    events = {
      service_exited = { service = "string", container = "string", exit_code = "integer" },
      service_restarted = { service = "string", container = "string", recreated = "boolean" },
      error_logged = { service = "string", text = "string", count = "integer" },
      status_changed = { running = "integer", exited = "integer", restarting = "integer" },
    },
  }
end

if rex and rex.block_type then M.declare() end

return M
