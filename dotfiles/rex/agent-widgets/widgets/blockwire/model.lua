-- blockwire workspace: pure model (no rex calls). M1 spike.
-- Derives the views the panes draw from a decoded project.json.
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

return M
