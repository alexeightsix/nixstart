-- blockwire workspace: pure model (no rex calls).
-- Derives the views the panes draw from a decoded project.json, and holds the
-- other logic that needs no Rex: URL and argv checks, and the SSE parser.
local M = {}

local SHARED = { database = true, cache = true, constant = true, openapi = true, cookie = true }

-- The editor option goes into curl's argv, and it can come from a repo's
-- widgets.json, so accept only a loopback http URL (scheme, host, optional
-- port, no path): never file://, another host, or something curl reads as a
-- flag. Returns the URL without a trailing slash, or nil, err.
function M.editor_url(s)
  if type(s) ~= "string" then return nil, "editor must be a URL" end
  local url = s:gsub("/+$", "")
  local host = url:match("^http://([^/?#@]+)$")
  host = host and (host:match("^(%[[^%]]+%]):%d+$") or host:match("^(%[[^%]]+%])$")
    or host:match("^([^:]+):%d+$") or host:match("^([^:]+)$"))
  if host == "127.0.0.1" or host == "localhost" or host == "[::1]" then return url end
  return nil, "editor must be a loopback http URL (http://127.0.0.1:PORT), not " .. string.format("%q", s)
end

-- The curl argv for one editor request: "get" (GET /api/project), "head"
-- (HEAD /api/project, for X-Project-Version) or "events" (the SSE stream).
-- `curl` is the program (an absolute path from find_program); `editor` must be
-- a URL that editor_url accepted, so it is the last argument and never a flag.
local REQUESTS = {
  get = { { "-s", "-m", "15" }, "/api/project" },
  head = { { "-s", "-m", "5", "-I" }, "/api/project" },
  events = { { "-s", "-N", "--no-buffer" }, "/api/cc/events" },
}
function M.curl_argv(curl, editor, kind)
  local r = assert(REQUESTS[kind], "unknown request kind")
  local argv = { curl }
  for _, a in ipairs(r[1]) do argv[#argv + 1] = a end
  argv[#argv + 1] = editor .. r[2]
  return argv
end

-- Where to look for a program the Rex server's PATH lacks. A Rex server run as
-- a systemd user service gets a PATH of coreutils, findutils, grep, sed and
-- systemd only, so a bare "curl" fails there and every poll reads as "down".
function M.fallback_dirs(home, user)
  local dirs = { "/run/current-system/sw/bin" }
  if user and user ~= "" then dirs[#dirs + 1] = "/etc/profiles/per-user/" .. user .. "/bin" end
  if home and home ~= "" then
    dirs[#dirs + 1] = home .. "/.nix-profile/bin"
    dirs[#dirs + 1] = home .. "/.local/state/nix/profile/bin"
  end
  for _, d in ipairs({ "/nix/var/nix/profiles/default/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin" }) do
    dirs[#dirs + 1] = d
  end
  return dirs
end

-- The absolute path of program `name`: the first absolute dir of `path` (a
-- ":"-separated PATH), then of `extra`, where exists(file) is true; or nil.
function M.find_program(name, path, extra, exists)
  for dir in (path or ""):gmatch("[^:]+") do
    if dir:sub(1, 1) == "/" and exists(dir .. "/" .. name) then return dir .. "/" .. name end
  end
  for _, dir in ipairs(extra or {}) do
    if exists(dir .. "/" .. name) then return dir .. "/" .. name end
  end
  return nil
end

-- Index a project: blocks by id, children by parent, wires in/out.
function M.index(p)
  local ix = { byid = {}, children = {}, into = {}, out = {}, project = p }
  for _, b in ipairs(p.blocks or {}) do
    ix.byid[b.id] = b
    if b.parent and b.parent ~= "" then
      ix.children[b.parent] = ix.children[b.parent] or {}
      table.insert(ix.children[b.parent], b)
    end
  end
  for _, w in ipairs(p.wires or {}) do
    local f, t = w.from and w.from.block, w.to and w.to.block
    if f and t then
      ix.into[t] = ix.into[t] or {}; table.insert(ix.into[t], f)
      ix.out[f] = ix.out[f] or {}; table.insert(ix.out[f], t)
    end
  end
  return ix
end

-- Routes and schedules, sorted by path then method: { id, method, path, name, desc }.
function M.routes(ix)
  local rows = {}
  for _, b in ipairs(ix.project.blocks or {}) do
    if b.kind == "route" or b.kind == "schedule" then
      local c = b.config or {}
      rows[#rows + 1] = {
        id = b.id, kind = b.kind, name = b.name or b.id,
        method = b.kind == "schedule" and "CRON" or (c.method or "?"),
        path = b.kind == "schedule" and (c.every or c.cron or b.name or "") or (c.path or ""),
        desc = (b.description or ""):gsub("\n.*", ""),
      }
    end
  end
  table.sort(rows, function(a, b)
    if a.path ~= b.path then return a.path < b.path end
    return a.method < b.method
  end)
  return rows
end

-- A route's pipeline in data-flow order: the route, then the steps that feed
-- its output (traced backwards over wires, shared resources left out), then
-- the output. Each step: { id, kind, name, desc, depth, ins = {names}, outs = {names} }.
function M.pipeline(ix, route_id)
  local route = ix.byid[route_id]
  if not route then return {} end
  local inpipe, order = {}, {}
  local outputs = {}
  for _, c in ipairs(ix.children[route_id] or {}) do
    if c.kind == "output" then outputs[#outputs + 1] = c.id end
  end
  -- depth = longest distance from a source, computed by DFS over incoming wires.
  local depth = {}
  local function visit(id, guard)
    if depth[id] then return depth[id] end
    if guard[id] then return 0 end
    guard[id] = true
    local b = ix.byid[id]
    local d = 0
    for _, src in ipairs(ix.into[id] or {}) do
      local sb = ix.byid[src]
      if sb and src ~= route_id and not SHARED[sb.kind] then
        d = math.max(d, visit(src, guard) + 1)
      end
    end
    guard[id] = nil
    depth[id] = d
    if b and not inpipe[id] then inpipe[id] = true; order[#order + 1] = id end
    return d
  end
  for _, o in ipairs(outputs) do visit(o, {}) end
  local steps = {}
  for _, id in ipairs(order) do
    local b = ix.byid[id]
    if b.kind ~= "output" then
      steps[#steps + 1] = M.step(b, depth[id] + 1)
    end
  end
  table.sort(steps, function(a, b) if a.depth ~= b.depth then return a.depth < b.depth end return a.name < b.name end)
  table.insert(steps, 1, M.step(route, 0))
  for _, o in ipairs(outputs) do steps[#steps + 1] = M.step(ix.byid[o], (depth[o] or 0) + 1) end
  return steps
end

function M.step(b, d)
  local function names(ports)
    local r = {}
    for _, p in ipairs(ports or {}) do if p.name:sub(1, 1) ~= "_" then r[#r + 1] = p.name end end
    return r
  end
  return { id = b.id, kind = b.kind, name = b.name or b.id, desc = (b.description or ""):gsub("\n.*", ""),
           depth = d, ins = names(b.inputs), outs = names(b.outputs) }
end

-- The Tree: routes grouped by their first path segment, the selected route
-- expanded into its steps, then Shared. Rows: { depth, label, kind, id, route }.
function M.tree(ix, selected_route)
  local rows = {}
  local groups, gorder = {}, {}
  for _, r in ipairs(M.routes(ix)) do
    local g = r.kind == "schedule" and "schedules" or (r.path:match("^/([^/{]+/?[^/{]*)") or "/")
    if not groups[g] then groups[g] = {}; gorder[#gorder + 1] = g end
    table.insert(groups[g], r)
  end
  for _, g in ipairs(gorder) do
    rows[#rows + 1] = { depth = 0, label = g, kind = "group" }
    for _, r in ipairs(groups[g]) do
      rows[#rows + 1] = { depth = 1, label = r.method .. " " .. r.path, kind = r.kind, id = r.id, route = r.id }
      if r.id == selected_route then
        for i, s in ipairs(M.pipeline(ix, r.id)) do
          if i > 1 then rows[#rows + 1] = { depth = 2, label = s.name, kind = s.kind, id = s.id, route = r.id } end
        end
      end
    end
  end
  rows[#rows + 1] = { depth = 0, label = "Shared", kind = "group" }
  for _, b in ipairs(ix.project.blocks or {}) do
    if SHARED[b.kind] then rows[#rows + 1] = { depth = 1, label = b.name or b.id, kind = b.kind, id = b.id } end
  end
  return rows
end

---------------------------------------------------------------------------
-- The editor's address, and the `serve` command (§2.5 of the design doc)
---------------------------------------------------------------------------

-- "http://127.0.0.1:7070" -> "127.0.0.1:7070" (port 80 when there is none).
-- Call it only on a URL that editor_url accepted.
function M.addr(url)
  local hp = url:match("^http://(.+)$") or url
  if hp:match("^%[.-%]:%d+$") or hp:match("^[^:%[]+:%d+$") then return hp end
  return hp .. ":80"
end

M.DEFAULT_SERVE = { "blockwire", "serve", "-project", "{project}", "-addr", "{addr}" }

-- Replace every {name} in s whose name is in vars, in one pass, as plain
-- text: a substituted value is never scanned again, and unknown {words} stay.
local function substitute(s, vars)
  return (s:gsub("{(%w+)}", function(name)
    local v = vars[name]
    if v == nil then return nil end
    return tostring(v) -- a function's result is used as is (no % escapes)
  end))
end

-- The argv that "start it" runs. `serve` must be a non-empty list of strings
-- (never a shell string: it never goes through sh -c). {project} and {addr}
-- are replaced inside each element separately, as plain text, so a value can
-- never add or split arguments. Returns argv, or nil, err.
function M.serve_argv(serve, vars)
  serve = serve or M.DEFAULT_SERVE
  if type(serve) ~= "table" or #serve == 0 then
    return nil, "serve must be a list of arguments, such as [\"blockwire\",\"serve\",…]"
  end
  local n = 0
  for _ in pairs(serve) do n = n + 1 end
  if n ~= #serve then return nil, "serve must be a list of arguments, not an object" end
  local argv = {}
  for i, a in ipairs(serve) do
    if type(a) ~= "string" then return nil, "serve argument " .. i .. " is not a string" end
    argv[i] = substitute(a, { project = vars.project or "", addr = vars.addr or "" })
  end
  if argv[1] == "" then return nil, "serve has an empty program name" end
  return argv
end

-- An argv as one line for people to read: plain words stay bare, anything
-- else is single-quoted the way a POSIX shell would read it back.
function M.quote_argv(argv)
  local out = {}
  for i, a in ipairs(argv) do
    if a ~= "" and not a:find("[^%w%-%._/:=@+,]") then
      out[i] = a
    else
      out[i] = "'" .. a:gsub("'", "'\\''") .. "'"
    end
  end
  return table.concat(out, " ")
end

---------------------------------------------------------------------------
-- Server-sent events
---------------------------------------------------------------------------

M.SSE_MAX = 256 * 1024 -- longest data kept for one event; longer ones are cut and marked

-- A parser for an SSE byte stream that arrives in chunks of any size.
-- p:feed(chunk) returns the events it completed: { event = "name", data = "...", truncated? }.
function M.sse_parser()
  local p = { buf = "", event = nil, data = {}, size = 0, cut = false }
  function p:line(line)
    if line:sub(-1) == "\r" then line = line:sub(1, -2) end
    if line == "" then
      if self.event or #self.data > 0 then
        local ev = { event = self.event or "message", data = table.concat(self.data, "\n"), truncated = self.cut or nil }
        self.event, self.data, self.size, self.cut = nil, {}, 0, false
        return ev
      end
      return nil
    end
    if line:sub(1, 1) == ":" then return nil end -- comment (pings)
    local field, value = line:match("^([^:]*):? ?(.*)$")
    if field == "event" then
      self.event = value
    elseif field == "data" then
      if self.size + #value > M.SSE_MAX then
        self.cut = true
      else
        self.data[#self.data + 1] = value
        self.size = self.size + #value
      end
    end
    return nil
  end
  function p:feed(chunk)
    local out = {}
    self.buf = self.buf .. (chunk or "")
    while true do
      local nl = self.buf:find("\n", 1, true)
      if not nl then break end
      local ev = self:line(self.buf:sub(1, nl - 1))
      self.buf = self.buf:sub(nl + 1)
      if ev then out[#out + 1] = ev end
    end
    -- A line longer than SSE_MAX without a newline: keep only its start.
    if #self.buf > M.SSE_MAX then self.buf = self.buf:sub(1, M.SSE_MAX); self.cut = true end
    return out
  end
  return p
end

---------------------------------------------------------------------------
-- Places
---------------------------------------------------------------------------

-- The route (or schedule) a block belongs to: itself, the nearest one up its
-- parent chain, or the first route whose pipeline contains it. nil if none.
function M.route_of(ix, block_id)
  local b = ix.byid[block_id]
  if not b then return nil end
  local seen, cur = {}, b
  while cur and not seen[cur.id] do
    if cur.kind == "route" or cur.kind == "schedule" then return cur.id end
    seen[cur.id] = true
    cur = cur.parent and ix.byid[cur.parent]
  end
  for _, r in ipairs(M.routes(ix)) do
    for _, s in ipairs(M.pipeline(ix, r.id)) do
      if s.id == block_id then return r.id end
    end
  end
  return nil
end

return M
