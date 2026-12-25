-- Compose logs: pure state logic (no rex calls), so tests/model_test.lua can
-- check it without a server or Docker.
--
-- Three parts:
--   * finding what to follow: compose file discovery, .env, a small YAML
--     reader for `name:` and `services:`, the project-name rules, and the
--     message shown when nothing can be found;
--   * the log buffer: docker-logs line parsing, levels, JSON rendering,
--     a bounded scrollback merged by timestamp, filters, tail;
--   * service status: folding `docker ps` rows into per-service status and
--     the transitions (exited, restarted, recreated) that become events.

local M = {}

M.COMPOSE_NAMES = { "compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.yaml" }
M.DEFAULT_TAIL = 100
M.DEFAULT_MAX_LINES = 2000
M.ERROR_EVERY = 10 -- seconds between error_logged events per service
M.FLAVOR = "com.agentwidgets.composelogs.composelogs"

local unpack = table.unpack or unpack

function M.trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

---------------------------------------------------------------------------
-- Paths
---------------------------------------------------------------------------

function M.dirname(path)
  return path:match("^(.*)/[^/]*$") or "."
end

function M.basename(path)
  return (path:gsub("/+$", "")):match("([^/]*)$")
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

function M.join(dir, rel)
  if rel:sub(1, 1) == "/" or not dir or dir == "" then return M.normalize(rel) end
  return M.normalize(dir .. "/" .. rel)
end

-- The override file Docker Compose loads beside a base file, if any:
-- compose.yaml -> compose.override.yaml (or .yml), and so on.
function M.override_candidates(file)
  local dir, base = M.dirname(file), M.basename(file)
  local stem = base:match("^(.-)%.ya?ml$")
  if not stem then return {} end
  return { dir .. "/" .. stem .. ".override.yaml", dir .. "/" .. stem .. ".override.yml" }
end

---------------------------------------------------------------------------
-- .env and compose files
---------------------------------------------------------------------------

-- KEY=VALUE lines; `export`, comments, and single or double quotes.
function M.parse_env(text)
  local env = {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\r?\n") do
    local l = M.trim(line):gsub("^export%s+", "")
    if l ~= "" and l:sub(1, 1) ~= "#" then
      local k, v = l:match("^([%w_%.%-]+)%s*=%s*(.*)$")
      if k then
        local q = v:sub(1, 1)
        if (q == '"' or q == "'") and v:find(q, 2, true) then
          v = v:sub(2, v:find(q, 2, true) - 1)
          if q == '"' then v = v:gsub("\\n", "\n"):gsub('\\"', '"') end
        else
          v = M.trim((v:gsub("%s+#.*$", "")))
        end
        env[k] = v
      end
    end
  end
  return env
end

local function unquote(s)
  s = M.trim((s or ""):gsub("%s+#.*$", ""))
  local q = s:sub(1, 1)
  if (q == '"' or q == "'") and s:sub(-1) == q and #s >= 2 then return s:sub(2, -2) end
  return s
end

-- A small reader for the parts of a compose file this widget needs: the
-- top-level `name:`, the keys under `services:`, and each service's
-- `container_name:`. It is a fallback for when `docker compose config`
-- can't run; it doesn't do anchors, includes or interpolation beyond ${VAR}.
-- Returns { name = string?, services = { { name, container_name? } } } or nil, err.
function M.parse_compose(text, env)
  if type(text) ~= "string" or M.trim(text) == "" then return nil, "the file is empty" end
  local res = { services = {} }
  local in_services, svc_indent, cur = false, nil, nil
  local saw_top = false
  local n = 0
  for raw in (text .. "\n"):gmatch("(.-)\r?\n") do
    n = n + 1
    if raw:find("\t", 1, true) and raw:match("^%s*\t") then
      return nil, "line " .. n .. " is indented with a tab"
    end
    local line = raw:gsub("%s+#.*$", "")
    if not line:match("^%s*#") and M.trim(line) ~= "" and line ~= "---" then
      local indent = #line:match("^( *)")
      local key, rest = line:match("^ *([%w_%.%-\"']+)%s*:%s*(.-)%s*$")
      if indent == 0 then
        if not key then return nil, "line " .. n .. " isn't a \"key: value\" line" end
        saw_top = true
        key = unquote(key)
        in_services = key == "services"
        svc_indent, cur = nil, nil
        if key == "name" then res.name = unquote(rest) end
      elseif in_services and key then
        if not svc_indent then svc_indent = indent end
        if indent == svc_indent then
          cur = { name = unquote(key) }
          res.services[#res.services + 1] = cur
        elseif cur and unquote(key) == "container_name" then
          cur.container_name = unquote(rest)
        end
      end
    end
  end
  if not saw_top then return nil, "no top-level keys" end
  if #res.services == 0 then return nil, "it has no services" end
  local function interp(s)
    if not s then return s end
    return (s:gsub("%${([%w_]+)[^}]*}", function(k) return (env or {})[k] or "" end))
  end
  res.name = res.name and interp(res.name)
  for _, s in ipairs(res.services) do s.container_name = interp(s.container_name) end
  return res
end

-- Merge parsed files in order (overrides add services and replace name).
function M.merge_compose(list)
  local out, seen = { services = {} }, {}
  for _, c in ipairs(list) do
    if c.name and c.name ~= "" then out.name = c.name end
    for _, s in ipairs(c.services or {}) do
      if seen[s.name] then
        if s.container_name then seen[s.name].container_name = s.container_name end
      else
        local copy = { name = s.name, container_name = s.container_name }
        seen[s.name] = copy
        out.services[#out.services + 1] = copy
      end
    end
  end
  return out
end

-- Docker Compose's project-name rule: lowercase letters, digits, dashes and
-- underscores, starting with a letter or digit.
function M.normalize_project(name)
  local s = tostring(name or ""):lower():gsub("[^a-z0-9_%-]", "")
  s = s:gsub("^[^a-z0-9]+", "")
  return s
end

-- The project name, as Compose picks it: COMPOSE_PROJECT_NAME (pass env from
-- compose_env, so the process environment and .env both count)
-- then the files' top-level `name:`, then the directory's name.
function M.project_name(env, compose_name, dir)
  local n = env and env.COMPOSE_PROJECT_NAME
  if n and n ~= "" then return M.normalize_project(n) end
  if compose_name and compose_name ~= "" then return M.normalize_project(compose_name) end
  return M.normalize_project(M.basename(dir or ""))
end

-- Turn `docker compose config --format json` output (decoded) into
-- { name, services = { { name, container_name? } } }, sorted by name.
function M.from_config(cfg)
  if type(cfg) ~= "table" or type(cfg.services) ~= "table" then return nil, "no services in the config" end
  local out = { name = cfg.name, services = {} }
  for name, s in pairs(cfg.services) do
    out.services[#out.services + 1] = { name = name, container_name = type(s) == "table" and s.container_name or nil }
  end
  table.sort(out.services, function(a, b) return a.name < b.name end)
  return out
end

---------------------------------------------------------------------------
-- What to follow
---------------------------------------------------------------------------

-- Decide what the block follows, from its options and the file system.
--   opts   block options: dir, compose, project, containers
--   fs     { exists = function(path) -> bool }
-- Returns a target:
--   { mode = "containers", containers = {...} }
--   { mode = "project",    project = "name", dir = dir? }
--   { mode = "compose",    file = path?, dir = dir, explicit = bool }
-- or nil and a problem { reason, looked_in, looked_for }.
function M.target(opts, fs)
  opts = opts or {}
  if type(opts.containers) == "table" and #opts.containers > 0 then
    local list = {}
    for _, c in ipairs(opts.containers) do
      if type(c) == "string" and M.trim(c) ~= "" then list[#list + 1] = M.trim(c):gsub("^/", "") end
    end
    if #list > 0 then return { mode = "containers", containers = list } end
  end
  if type(opts.project) == "string" and M.trim(opts.project) ~= "" then
    return { mode = "project", project = M.normalize_project(opts.project), dir = opts.dir }
  end
  local dir = opts.dir and opts.dir ~= "" and M.normalize(opts.dir) or nil
  if type(opts.compose) == "string" and M.trim(opts.compose) ~= "" then
    local file = M.join(dir or "", M.trim(opts.compose))
    if file:sub(1, 1) ~= "/" then
      return nil, { reason = "the compose path " .. opts.compose .. " is relative, and no dir was given to resolve it against",
                    looked_for = { opts.compose } }
    end
    if not fs.exists(file) then
      return nil, { reason = file .. " doesn't exist", looked_in = M.dirname(file), looked_for = { M.basename(file) } }
    end
    return { mode = "compose", file = file, dir = M.dirname(file), explicit = true }
  end
  if not dir then
    return nil, { reason = "no dir, compose, project or containers option was given", looked_for = M.COMPOSE_NAMES }
  end
  for _, name in ipairs(M.COMPOSE_NAMES) do
    local p = dir .. "/" .. name
    if fs.exists(p) then return { mode = "compose", file = p, dir = dir, explicit = false } end
  end
  return nil, { reason = "no compose file in " .. dir, looked_in = dir, looked_for = M.COMPOSE_NAMES }
end

-- The lines shown when there is nothing to follow. The widget does nothing
-- until widgets.json (or the block's options) say what to follow.
function M.help_lines(problem)
  problem = problem or {}
  local out = {}
  out[#out + 1] = "Nothing to follow: " .. (problem.reason or "no compose project was found") .. "."
  if problem.looked_in then
    out[#out + 1] = "Looked for " .. table.concat(problem.looked_for or M.COMPOSE_NAMES, ", ")
    out[#out + 1] = "in " .. problem.looked_in
  else
    out[#out + 1] = "Looks for " .. table.concat(problem.looked_for or M.COMPOSE_NAMES, ", ") .. " next to widgets.json."
  end
  if problem.detail and problem.detail ~= "" then
    out[#out + 1] = ""
    for l in (problem.detail .. "\n"):gmatch("(.-)\n") do
      if M.trim(l) ~= "" and #out < 12 then out[#out + 1] = "  " .. l end
    end
  end
  out[#out + 1] = ""
  out[#out + 1] = "Say what to follow in widgets.json; one of file, project or containers:"
  out[#out + 1] = '  { "flavor": "' .. M.FLAVOR .. '", "label": "logs",'
  out[#out + 1] = '    "file": "docker-compose.yml" }'
  out[#out + 1] = '  ... "options": { "project": "myapp" }'
  out[#out + 1] = '  ... "options": { "containers": ["myapp-web-1", "myapp-db-1"] }'
  out[#out + 1] = "This widget only reads logs; it never starts or stops containers."
  return out
end

---------------------------------------------------------------------------
-- Log lines
---------------------------------------------------------------------------

M.MAX_PIECE = 16384  -- a partial line longer than this is passed on in pieces
M.MAX_LINE = 65536   -- an entry stops growing here (and ends with …)

-- Split a chunk of output into whole lines, keeping any partial last line.
--   st: optional { cont = bool } kept by the caller between chunks.
-- Returns lines, remainder, conts: conts[i] is true when lines[i] carries on
-- the line before it. A partial line over MAX_PIECE is passed on as it is
-- (so a runaway line isn't held forever), and what follows it, up to the
-- newline, comes back marked as its continuation.
function M.split_lines(pending, chunk, st)
  st = st or {}
  local buf = (pending or "") .. (chunk or "")
  local lines, conts = {}, {}
  local start = 1
  while true do
    local nl = buf:find("\n", start, true)
    if not nl then break end
    lines[#lines + 1] = (buf:sub(start, nl - 1):gsub("\r$", ""))
    conts[#lines] = st.cont or nil
    st.cont = false
    start = nl + 1
  end
  local rest = buf:sub(start)
  if #rest > M.MAX_PIECE then
    lines[#lines + 1] = rest
    conts[#lines] = st.cont or nil
    st.cont = true
    rest = ""
  end
  return lines, rest, conts
end

-- Carry on an entry with the next piece of its line (see split_lines).
function M.extend(entry, text)
  if #entry.plain >= M.MAX_LINE then return entry end
  text = M.strip_ansi(text)
  local room = M.MAX_LINE - #entry.plain
  if #text > room then text = text:sub(1, room) .. "…" end
  entry.segs[#entry.segs + 1] = { "text", text }
  entry.plain = entry.plain .. text
  return entry
end

function M.strip_ansi(s)
  return (s:gsub("\27%[[%d;?]*[%a@]", ""):gsub("\27%][^\7]*\7", ""):gsub("[\1-\8\11\12\14-\31\127]", ""))
end

-- `docker logs --timestamps` puts an RFC 3339 time first:
-- "2026-12-23T10:00:00.123456789Z text". Returns ts, text (ts nil if absent).
function M.parse_docker_line(line)
  local ts, text = line:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d[%.%d]*Z) ?(.*)$")
  if not ts then
    ts, text = line:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d[%.%d]*[%+%-]%d%d:%d%d) ?(.*)$")
  end
  if ts then return ts, text end
  return nil, line
end

-- A sortable key for a docker timestamp: nanoseconds padded to 9 digits
-- (Docker trims trailing zeros, so the raw strings don't sort).
function M.ts_key(ts)
  if not ts then return nil end
  local base, frac = ts:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d)%.?(%d*)")
  if not base then return ts end
  return base .. "." .. (frac .. "000000000"):sub(1, 9)
end

-- "10:00:00.123" from a docker timestamp (UTC, as Docker reports it).
function M.short_time(ts)
  if not ts then return "" end
  local hms, frac = ts:match("T(%d%d:%d%d:%d%d)%.?(%d*)")
  if not hms then return "" end
  return hms .. "." .. (frac .. "000"):sub(1, 3)
end

local LEVEL_ALIASES = {
  error = "ERROR", err = "ERROR", eror = "ERROR", fatal = "FATAL", panic = "FATAL", crit = "FATAL",
  critical = "FATAL", alert = "FATAL", emerg = "FATAL", emergency = "FATAL", severe = "ERROR",
  warn = "WARN", warning = "WARN",
  info = "INFO", notice = "INFO", information = "INFO", informational = "INFO",
  debug = "DEBUG", trace = "DEBUG", verbose = "DEBUG", dbg = "DEBUG",
}
M.LEVEL_ALIASES = LEVEL_ALIASES

-- Normalize a level name or a pino/bunyan number to ERROR, FATAL, WARN, INFO or DEBUG.
function M.normalize_level(v)
  if type(v) == "number" then
    if v >= 60 then return "FATAL" elseif v >= 50 then return "ERROR" elseif v >= 40 then return "WARN"
    elseif v >= 30 then return "INFO" else return "DEBUG" end
  end
  if type(v) ~= "string" then return nil end
  return LEVEL_ALIASES[M.trim(v):lower()]
end

local PLAIN_TOKENS = {
  "ERROR", "FATAL", "PANIC", "CRITICAL", "CRIT", "WARNING", "WARN", "INFO", "NOTICE", "DEBUG", "TRACE",
}

-- Find a level in a plain line: an upper-case word (ERROR, WARN...), a
-- level=name pair, or a bracketed [error]. Returns level, start, finish of
-- the matched token (positions in text), or nil.
function M.find_level(text)
  local best
  for _, tok in ipairs(PLAIN_TOKENS) do
    local s, e = text:find("%f[%w]" .. tok .. "%f[%W]")
    if s and (not best or s < best[2]) then best = { M.normalize_level(tok), s, e } end
  end
  local s, e, name = text:find("[Ll][Ee][Vv][Ee][Ll]%s*[=:]%s*\"?([%a]+)\"?")
  if s and M.normalize_level(name) and (not best or s < best[2]) then best = { M.normalize_level(name), s, e } end
  s, e, name = text:find("%[(%a+)%]")
  if s and M.normalize_level(name) and (not best or s < best[2]) then best = { M.normalize_level(name), s, e } end
  if best then return unpack(best) end
  return nil
end

local MSG_KEYS = { "msg", "message", "event", "text" }
local LEVEL_KEYS = { "level", "lvl", "severity", "log.level", "levelname", "loglevel" }
local DROP_KEYS = { time = true, ts = true, timestamp = true, ["@timestamp"] = true, t = true, v = true, pid = true, hostname = true }

local function scalar(v)
  local t = type(v)
  if t == "string" then
    if v:find("[%s=\"]") then return string.format("%q", v):gsub("\\\n", "\\n") end
    return v
  elseif t == "number" then
    if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
    return tostring(v)
  elseif t == "boolean" then return tostring(v)
  elseif t == "table" then return nil end
  return "null"
end

-- Flatten nested tables into "a.b=1" pairs, at most a few levels deep.
local function flatten(prefix, v, out, depth)
  if type(v) == "table" and depth < 3 then
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    if #keys == 0 then out[#out + 1] = { prefix, "{}" } return end
    for _, k in ipairs(keys) do flatten(prefix .. "." .. tostring(k), v[k], out, depth + 1) end
  else
    out[#out + 1] = { prefix, scalar(v) or "{...}" }
  end
end

-- Render a log text into styled segments:
--   { level = "ERROR"?, json = bool, segs = { { kind, text }, ... } }
-- kinds: "text", "level" (the level word), "key" (a JSON key with =), "val".
-- JSON objects become "LEVEL message key=value ..." on one line.
function M.render(text, decode)
  local trimmed = M.trim(text)
  if decode and trimmed:sub(1, 1) == "{" and trimmed:sub(-1) == "}" then
    local ok, obj = pcall(decode, trimmed)
    if ok and type(obj) == "table" and next(obj) ~= nil then
      local segs, used = {}, {}
      local level
      for _, k in ipairs(LEVEL_KEYS) do
        local v = obj[k]
        if v == nil and k == "log.level" and type(obj.log) == "table" then v = obj.log.level; if v ~= nil then used.log = true end end
        if v ~= nil and M.normalize_level(v) then level = M.normalize_level(v); used[k] = true break end
      end
      if level then segs[#segs + 1] = { "level", level } end
      for _, k in ipairs(MSG_KEYS) do
        if type(obj[k]) == "string" then
          if #segs > 0 then segs[#segs + 1] = { "text", " " } end
          segs[#segs + 1] = { "text", obj[k] }
          used[k] = true
          break
        end
      end
      local keys = {}
      for k in pairs(obj) do
        if not used[k] and not DROP_KEYS[k] then keys[#keys + 1] = k end
      end
      table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
      local pairs_out = {}
      for _, k in ipairs(keys) do flatten(tostring(k), obj[k], pairs_out, 0) end
      for _, p in ipairs(pairs_out) do
        if #segs > 0 then segs[#segs + 1] = { "text", " " } end
        segs[#segs + 1] = { "key", p[1] .. "=" }
        segs[#segs + 1] = { "val", p[2] }
      end
      return { level = level, json = true, segs = segs }
    end
  end
  local level, s, e = M.find_level(text)
  if level then
    local segs = {}
    if s > 1 then segs[#segs + 1] = { "text", text:sub(1, s - 1) } end
    segs[#segs + 1] = { "level", text:sub(s, e), level }
    if e < #text then segs[#segs + 1] = { "text", text:sub(e + 1) } end
    return { level = level, json = false, segs = segs }
  end
  return { json = false, segs = { { "text", text } } }
end

-- The plain text of rendered segments.
function M.plain(segs)
  local out = {}
  for i, s in ipairs(segs) do out[i] = s[2] end
  return table.concat(out)
end

---------------------------------------------------------------------------
-- Colors
---------------------------------------------------------------------------

M.PALETTE = { "cyan", "magenta", "blue", "green", "yellow", "bright_cyan", "bright_magenta", "bright_blue" }

-- A stable palette index for a service name (same name, same color, every run).
function M.color_index(name, n)
  n = n or #M.PALETTE
  local h = 5381
  for i = 1, #name do h = (h * 33 + name:byte(i)) % 2147483647 end
  return h % n + 1
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

-- The parts saved with the block (self.state): view settings only.
function M.init_view(view, opts)
  opts = opts or {}
  if view.hidden == nil then view.hidden = {} end
  if view.search == nil then view.search = "" end
  if view.timestamps == nil then view.timestamps = opts.timestamps == true end
  if view.paused == nil then view.paused = false end
  view.rev = view.rev or 0
  return view
end

-- The live buffer (self.cache): lines, services, status. Rebuilt on restore.
function M.new_buffer(opts)
  opts = opts or {}
  return {
    lines = {},
    seq = 0,
    max = math.max(50, tonumber(opts.max_lines) or M.DEFAULT_MAX_LINES),
    scroll = 0,            -- lines from the bottom while paused or scrolled up
    unseen = 0,            -- lines that arrived while paused
    services = {},         -- ordered names
    svc = {},              -- name -> { name, status, containers = {id = row}, exit_code }
    last_error = {},       -- service -> { at, suppressed }
    errors = 0,
    dropped = 0,
  }
end

-- Add a service name in a stable order (known services first, in the order
-- given; others as they appear).
function M.ensure_service(buf, name)
  if not buf.svc[name] then
    buf.svc[name] = { name = name, status = "not created", containers = {} }
    buf.services[#buf.services + 1] = name
  end
  return buf.svc[name]
end

function M.set_services(buf, names)
  for _, n in ipairs(names) do M.ensure_service(buf, n) end
end

-- Search: plain text, case-insensitive; /pattern/ is a Lua pattern.
function M.compile_search(search)
  search = search or ""
  if search == "" then return nil end
  local pat = search:match("^/(.+)/$")
  if pat then
    -- Lua parses a pattern lazily, so a check against "" misses a broken piece
    -- after the first item ("err%", "x("). Try a few subjects, and keep the
    -- matcher safe anyway: an error on a real line counts as no match, so a
    -- bad search can never break draw or the plugin loop.
    for _, subject in ipairs({ "", "a", "aaaaaaaa", "err x( %" }) do
      local ok = pcall(string.find, subject, pat)
      if not ok then return nil, "bad pattern " .. pat end
    end
    return function(s)
      local ok, hit = pcall(string.find, s, pat)
      return ok and hit ~= nil
    end
  end
  local needle = search:lower()
  return function(s) return s:lower():find(needle, 1, true) ~= nil end
end

-- Push one log line. Lines are merged by timestamp (a container's backlog
-- arriving late slots in where it belongs). Returns the entry.
--   e: { service, ts, text, stream }
function M.push(buf, e, decode, view)
  buf.seq = buf.seq + 1
  local r = M.render(M.strip_ansi(e.text or ""), decode)
  local entry = {
    seq = buf.seq, service = e.service, ts = e.ts, key = M.ts_key(e.ts), stream = e.stream,
    level = r.level, json = r.json, segs = r.segs, system = e.system,
  }
  entry.plain = M.plain(r.segs)
  M.ensure_service(buf, e.service)
  local lines = buf.lines
  local pos = #lines + 1
  if entry.key then
    local floor = math.max(1, #lines - 500)
    while pos > floor and lines[pos - 1].key and lines[pos - 1].key > entry.key do pos = pos - 1 end
  end
  table.insert(lines, pos, entry)
  -- Trim in batches: shifting a 2000-line array on every push is quadratic
  -- and starves the plugin. Up to max/10 extra lines are kept between trims.
  local slack = math.max(10, math.floor(buf.max / 10))
  if #lines > buf.max + slack then
    local excess = #lines - buf.max
    local kept = {}
    for i = excess + 1, #lines do kept[#kept + 1] = lines[i] end
    buf.lines = kept
    buf.dropped = buf.dropped + excess
  end
  if view and (view.paused or buf.scroll > 0) and M.matches(view, entry) then
    buf.scroll = buf.scroll + 1
    buf.unseen = buf.unseen + 1
  end
  return entry
end

-- Does an entry pass the view's filters?
function M.matches(view, entry, search_fn)
  if view.hidden[entry.service] then return false end
  if view.search ~= "" then
    local f = search_fn or M.compile_search(view.search)
    if f and not f(entry.service .. " | " .. entry.plain) then return false end
  end
  return true
end

function M.visible(buf, view)
  local f = M.compile_search(view.search)
  local out = {}
  for _, e in ipairs(buf.lines) do
    if M.matches(view, e, f) then out[#out + 1] = e end
  end
  return out
end

-- The window of visible entries to draw in `height` rows, honoring scroll.
function M.window(buf, view, height)
  local vis = M.visible(buf, view)
  local maxscroll = math.max(0, #vis - height)
  if buf.scroll > maxscroll then buf.scroll = maxscroll end
  local last = #vis - buf.scroll
  local first = math.max(1, last - height + 1)
  local out = {}
  for i = first, last do out[#out + 1] = vis[i] end
  return out, #vis
end

function M.scroll(buf, view, delta)
  buf.scroll = math.max(0, buf.scroll + delta)
  if buf.scroll > 0 then view.paused = true end
end

function M.follow(buf, view)
  buf.scroll = 0
  buf.unseen = 0
  view.paused = false
end

function M.pause(buf, view)
  view.paused = true
end

function M.clear_lines(buf)
  local n = #buf.lines
  buf.lines = {}
  buf.scroll = 0
  buf.unseen = 0
  return n
end

-- Toggle a service by name or 1-based index. Returns the name and whether it
-- is now shown, or nil and an error.
function M.toggle_service(buf, view, which)
  local name = type(which) == "number" and buf.services[which] or which
  if not name or not buf.svc[name] then return nil, "no service " .. tostring(which) end
  if view.hidden[name] then view.hidden[name] = nil else view.hidden[name] = true end
  return name, not view.hidden[name]
end

-- set_filter: services = names to show (empty or nil: all), hide = names to
-- hide, search = text or /pattern/ ("" clears). Returns the filter.
function M.set_filter(buf, view, a)
  a = a or {}
  local function check(list, what)
    if list == nil then return true end
    if type(list) ~= "table" then return nil, what .. " must be a list of service names" end
    for _, n in ipairs(list) do
      if not buf.svc[n] then
        return nil, "no service \"" .. tostring(n) .. "\" (services: " .. table.concat(buf.services, ", ") .. ")"
      end
    end
    return true
  end
  local ok, err = check(a.services, "services")
  if not ok then return nil, err end
  ok, err = check(a.hide, "hide")
  if not ok then return nil, err end
  if a.search ~= nil then
    local _, serr = M.compile_search(a.search)
    if serr then return nil, serr end
  end
  if a.services ~= nil then
    view.hidden = {}
    if #a.services > 0 then
      local show = {}
      for _, n in ipairs(a.services) do show[n] = true end
      for _, n in ipairs(buf.services) do if not show[n] then view.hidden[n] = true end end
    end
  end
  for _, n in ipairs(a.hide or {}) do view.hidden[n] = true end
  if a.search ~= nil then view.search = a.search end
  buf.scroll = 0
  return M.filter_info(buf, view)
end

function M.filter_info(buf, view)
  local shown, hidden = {}, {}
  for _, n in ipairs(buf.services) do
    if view.hidden[n] then hidden[#hidden + 1] = n else shown[#shown + 1] = n end
  end
  return { services = shown, hidden = hidden, search = view.search }
end

-- One line as plain text: "service | [time ]text".
function M.format_line(e, timestamps)
  local t = timestamps and e.ts and (M.short_time(e.ts) .. " ") or ""
  return e.service .. " | " .. t .. e.plain
end

-- Recent lines as text, for agents. a: { service?, lines?, grep?, timestamps? }
function M.tail(buf, a)
  a = a or {}
  local n = math.max(1, math.min(tonumber(a.lines) or 50, buf.max))
  if a.service and not buf.svc[a.service] then
    return nil, "no service \"" .. tostring(a.service) .. "\" (services: " .. table.concat(buf.services, ", ") .. ")"
  end
  local f, err = M.compile_search(a.grep)
  if err then return nil, err end
  local picked = {}
  for i = #buf.lines, 1, -1 do
    local e = buf.lines[i]
    if (not a.service or e.service == a.service) and (not f or f(e.service .. " | " .. e.plain)) then
      picked[#picked + 1] = e
      if #picked >= n then break end
    end
  end
  local out = {}
  for i = #picked, 1, -1 do out[#out + 1] = M.format_line(picked[i], a.timestamps ~= false) end
  return { text = table.concat(out, "\n"), count = #out }
end

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------

-- Parse one `docker ps --format '{{json .}}'` row into
-- { id, name, service, project, state, exit_code }.
function M.parse_ps_row(row)
  if type(row) ~= "table" then return nil end
  local labels = {}
  for pair in tostring(row.Labels or ""):gmatch("[^,]+") do
    local k, v = pair:match("^([^=]+)=(.*)$")
    if k then labels[k] = v end
  end
  local name = tostring(row.Names or ""):match("^/?([^,]+)") or ""
  local state = tostring(row.State or ""):lower()
  local code = tonumber(tostring(row.Status or ""):match("^Exited %((%-?%d+)%)"))
  return {
    id = row.ID, name = name, state = state, exit_code = code,
    service = labels["com.docker.compose.service"],
    project = labels["com.docker.compose.project"],
  }
end

-- `docker inspect --format '{{.Id}} {{.State.StartedAt}} {{.RestartCount}}'`
-- output: id -> { started_at, restart_count }.
function M.parse_inspect(text)
  local out = {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    local id, started, count = line:match("^(%S+)%s+(%S+)%s+(%d+)%s*$")
    if id then out[id] = { started_at = started, restart_count = tonumber(count) } end
  end
  return out
end

-- Copy started_at and restart_count from parse_inspect onto ps rows.
function M.add_inspect(rows, info)
  for _, r in ipairs(rows) do
    local i = info and info[r.id]
    if i then r.started_at, r.restart_count = i.started_at, i.restart_count end
  end
  return rows
end

-- Did Docker start this container again since we last saw it? Only Docker's
-- own record counts: a new StartedAt or a higher RestartCount. (A log
-- follower ending is not evidence: `docker logs` can exit while the
-- container keeps running.)
local function started_again(was, r)
  if was.started_at and r.started_at and r.started_at ~= was.started_at then return true end
  if was.restart_count and r.restart_count and r.restart_count > was.restart_count then return true end
  return false
end

local STATUS_RANK = { running = 5, restarting = 4, paused = 3, created = 2, exited = 1, dead = 1, removing = 1 }

-- Fold container rows into per-service status, and report what changed:
-- returns a list of { kind = "exited"|"restarted"|"recreated"|"started", service, container, exit_code? }.
--   rows: parsed ps rows (service = compose service, or the container name),
--         with started_at and restart_count from add_inspect when known
function M.apply_status(buf, rows)
  local changes = {}
  local by_svc = {}
  for _, r in ipairs(rows) do
    local s = r.service or r.name
    by_svc[s] = by_svc[s] or {}
    by_svc[s][#by_svc[s] + 1] = r
    M.ensure_service(buf, s)
  end
  for _, name in ipairs(buf.services) do
    local svc = buf.svc[name]
    local now = by_svc[name] or {}
    local old = svc.containers
    local new = {}
    local best, best_rank = nil, 0
    for _, r in ipairs(now) do
      new[r.id] = r
      local rank = STATUS_RANK[r.state] or 0
      if rank > best_rank then best, best_rank = r, rank end
      local was = old[r.id]
      if was then
        if was.state == "running" and r.state ~= "running" and r.state ~= "restarting" then
          changes[#changes + 1] = { kind = "exited", service = name, container = r.name, exit_code = r.exit_code }
        elseif was.state ~= "running" and r.state == "running" then
          changes[#changes + 1] = { kind = "restarted", service = name, container = r.name }
        elseif was.state == "running" and r.state == "restarting" then
          changes[#changes + 1] = { kind = "exited", service = name, container = r.name, exit_code = r.exit_code }
        elseif r.state == "running" and started_again(was, r) then
          -- Stopped and started again between two polls.
          changes[#changes + 1] = { kind = "restarted", service = name, container = r.name }
        end
      elseif svc.seen and r.state == "running" then
        local replaced = false
        for _ in pairs(old) do replaced = true end
        changes[#changes + 1] = { kind = replaced and "recreated" or "started", service = name, container = r.name }
      end
    end
    if svc.seen then
      for id, was in pairs(old) do
        if not new[id] and was.state == "running" then
          local gone_for_good = true
          for _, r in ipairs(now) do if r.state == "running" then gone_for_good = false end end
          if gone_for_good then
            changes[#changes + 1] = { kind = "exited", service = name, container = was.name, removed = true }
          end
        end
      end
    end
    svc.containers = new
    svc.status = best and best.state or "not created"
    svc.exit_code = best and best.exit_code or nil
  end
  -- The first poll only learns the state; it doesn't announce it.
  for _, name in ipairs(buf.services) do buf.svc[name].seen = true end
  return changes
end

-- Counts for the header: running, exited, restarting, other.
function M.status_counts(buf)
  local c = { running = 0, exited = 0, restarting = 0, other = 0 }
  for _, name in ipairs(buf.services) do
    local st = buf.svc[name].status
    if st == "running" then c.running = c.running + 1
    elseif st == "exited" or st == "dead" then c.exited = c.exited + 1
    elseif st == "restarting" then c.restarting = c.restarting + 1
    else c.other = c.other + 1 end
  end
  return c
end

function M.any_running(buf)
  for _, name in ipairs(buf.services) do
    local st = buf.svc[name].status
    if st == "running" or st == "restarting" then return true end
  end
  return false
end

-- Throttle error_logged: at most one per service every ERROR_EVERY seconds.
-- Returns nil, or the number of errors folded into this one (including it).
function M.error_due(buf, service, now, every)
  every = every or M.ERROR_EVERY
  local le = buf.last_error[service]
  if not le then
    buf.last_error[service] = { at = now, suppressed = 0 }
    return 1
  end
  if now - le.at >= every then
    local n = le.suppressed + 1
    le.at, le.suppressed = now, 0
    return n
  end
  le.suppressed = le.suppressed + 1
  return nil
end

-- Followers that exit at once (`docker logs` failing while the container
-- runs, say) are retried after a growing delay instead of on every poll.
M.BACKOFF_MIN, M.BACKOFF_MAX, M.QUICK_EXIT = 2, 60, 10

-- Record that the follower for id ended. started/now are os.time() seconds.
-- Returns the delay before it may start again (0 after a long run).
function M.follower_ended(backoff, id, started, now)
  local prev = backoff[id] and backoff[id].delay or 0
  local delay = 0
  if now - (started or now) < M.QUICK_EXIT then
    delay = math.min(math.max(prev * 2, M.BACKOFF_MIN), M.BACKOFF_MAX)
  end
  backoff[id] = { delay = delay, retry_at = now + delay }
  return delay
end

function M.may_follow(backoff, id, now)
  local b = backoff[id]
  return not b or now >= b.retry_at
end

-- The variables Compose sees: .env, with the process environment winning
-- for COMPOSE_PROJECT_NAME and for every key .env sets (as Compose does).
--   getenv: os.getenv, or a stand-in in tests
function M.compose_env(dotenv, getenv)
  local env = {}
  for k, v in pairs(dotenv or {}) do env[k] = v end
  if getenv then
    local keys = { COMPOSE_PROJECT_NAME = true }
    for k in pairs(env) do keys[k] = true end
    for k in pairs(keys) do
      local v = getenv(k)
      if v and v ~= "" then env[k] = v end
    end
  end
  return env
end

-- The whole state for `get`.
function M.snapshot(buf, view, info)
  info = info or {}
  local services = {}
  for i, name in ipairs(buf.services) do
    local s = buf.svc[name]
    local containers = {}
    for _, r in pairs(s.containers) do containers[#containers + 1] = { name = r.name, state = r.state, exit_code = r.exit_code } end
    table.sort(containers, function(a, b) return a.name < b.name end)
    services[i] = { name = name, index = i, status = s.status, exit_code = s.exit_code, shown = not view.hidden[name], containers = containers }
  end
  local c = M.status_counts(buf)
  return {
    mode = info.mode, project = info.project, path = info.path, compose_file = info.compose_file, dir = info.dir,
    status = info.status, problem = info.problem, docker_error = info.docker_error, note = info.note, docker = info.docker,
    counts = c, services = services, lines = #buf.lines, dropped = buf.dropped,
    paused = view.paused, timestamps = view.timestamps, search = view.search,
    filter = M.filter_info(buf, view),
  }
end

return M
