-- blockwire workspace (M1: read-only, live). Design: docs/design/blockwire-workspace.md.
--
-- Flavors: com.agentwidgets.blockwire.workspace  the middle pane (label bw:canvas):
--                                                 Routes, then a route's pipeline
--          com.agentwidgets.blockwire.tree       the right pane (bw:tree): the project tree
-- Every pane of one editor URL shares a module-level hub: one decoded project,
-- one live connection and one place (route + block), so Enter in the tree moves
-- the canvas there. All blocks of a plugin share one Lua state.
--
-- Live updates: one plugin-wide loop (rex.after) owns every process. Per hub it
-- keeps `curl -N /api/cc/events` running (project-changed → refetch) and polls
-- HEAD /api/project for X-Project-Version: every `poll` seconds while the stream
-- is down, every 10 s as a safety net while it is up. Never writes to the editor.
--
-- See widgets/blockwire/README.md (people) and widgets/blockwire/AGENTS.md (agents).

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/blockwire"):gsub("/", ".")
local M = require(here .. ".model")

local tui = rex.tui
local S = {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  kind = tui.style{ fg = "cyan" },
  method = tui.style{ fg = "green", bold = true },
  warn = tui.style{ fg = "yellow" },
  err = tui.style{ fg = "red", bold = true },
  ok = tui.style{ fg = "green" },
  box = tui.style{ fg = "blue" },
  boxsel = tui.style{ fg = "yellow", bold = true },
}

local DEFAULT_EDITOR = "http://127.0.0.1:7070"
local FOREVER = 10 * 365 * 24 * 3600 -- rex.exec.start needs a timeout above zero
local TICK = 0.25                    -- the loop's sleep between rounds
local SAFETY_POLL = 10               -- seconds between HEAD checks while the stream is up
local SHELL = "com.superlogical.terminal.shell"

local function now() return rex.time and rex.time.now() or os.time() end

---------------------------------------------------------------------------
-- Hubs: one per editor URL, shared by every pane of this plugin
---------------------------------------------------------------------------

local hubs = {}
local looping = false

local function hub_for(editor)
  local h = hubs[editor]
  if h then return h end
  h = { editor = editor, panes = {}, place = {}, status = "connecting", loads = 0, polls = 0,
        next_poll = 0, every = 1, views = {}, stream_retry_at = 0, stream_backoff = 0.5 }
  hubs[editor] = h
  return h
end

local function npanes(h)
  local n = 0
  for _ in pairs(h.panes) do n = n + 1 end
  return n
end

-- Mark every pane of the hub for a redraw (a pane's own timer bumps state.rev).
local function touch(h)
  for _, self in pairs(h.panes) do self.cache.dirty = true end
end

local function emit_all(h, name, payload, flavor)
  for _, self in pairs(h.panes) do
    if not flavor or self.cache.flavor == flavor then self:emit(name, payload) end
  end
end

-- curl by absolute path: the Rex service's PATH may not have it (a systemd
-- user service gets coreutils, grep, sed and systemd only), and a bare "curl"
-- then fails every request, so the editor always looked down. Looked up again
-- until found, so installing curl later needs no plugin restart.
local CURL_MISSING = "curl isn't on the Rex server's PATH or in the usual places"
local curl_path

local function readable(file)
  local f = io.open(file, "rb")
  if not f then return false end
  f:close()
  return true
end

local function find_curl()
  if not curl_path then
    curl_path = M.find_program("curl", os.getenv("PATH"),
      M.fallback_dirs(os.getenv("HOME"), os.getenv("USER")), readable)
  end
  return curl_path
end

local function curl(h, kind)
  local bin = find_curl()
  if not bin then h.reason = CURL_MISSING; return nil end
  h.reason = nil
  return rex.exec(M.curl_argv(bin, h.editor, kind))
end

-- Derived views, cached per project version (draw has a 250 ms budget).
local function view(h, key, build)
  local v = h.views[key]
  if v == nil then v = build(); h.views[key] = v end
  return v
end

local function pipeline_of(h, route)
  if not (h.ix and route) then return {} end
  return view(h, "pipe:" .. route, function() return M.pipeline(h.ix, route) end)
end

local function tree_of(h)
  if not h.ix then return {} end
  return view(h, "tree:" .. tostring(h.place.route), function() return M.tree(h.ix, h.place.route) end)
end

local function fetch(h)
  local r = curl(h, "get")
  if not (r and r.ok) then return false, "GET /api/project failed" end
  local t0 = os.clock()
  local ok, p = pcall(rex.json.decode, r.stdout)
  if not ok or type(p) ~= "table" then return false, "the editor sent a project that isn't JSON" end
  local t1 = os.clock()
  h.ix = M.index(p)
  h.routes = M.routes(h.ix)
  h.views = {}
  h.loads = h.loads + 1
  h.name = p.name
  h.timing = string.format("%d KB · decode %d ms · index %d ms", math.floor(#r.stdout / 1024),
    math.floor((t1 - t0) * 1000), math.floor((os.clock() - t1) * 1000))
  return true
end

-- HEAD /api/project; refetch when the version changed (or a refetch is wanted).
local function poll(h)
  h.polls = h.polls + 1
  local r = curl(h, "head")
  local v = r and r.ok and (r.stdout or ""):match("[Xx]%-[Pp]roject%-[Vv]ersion: *(%x+)")
  if not v then
    if h.status ~= "down" then h.status = "down"; touch(h) end
    h.version = nil
    return
  end
  if v ~= h.version or h.want_fetch then
    h.want_fetch = false
    local ok, err = fetch(h)
    if ok then
      local first = h.version == nil
      h.version, h.status = v, "live"
      emit_all(h, "changed", { version = v, first = first }, "workspace")
    else
      h.status = err
    end
    touch(h)
  elseif h.status ~= "live" then
    h.status = "live"; touch(h)
  end
end

local function stop_stream(h)
  if h.stream and h.stream.h then pcall(h.stream.h.kill, h.stream.h) end
  h.stream = nil
end

-- Keep `curl -N /api/cc/events` running. Without ?page and without POST
-- /api/cc/tools this connection is never the page that runs MCP calls.
local function ensure_stream(h)
  if h.stream and h.stream.h:running() then return end
  if h.stream then -- it ended: back off before the next try
    h.stream = nil
    h.stream_retry_at = now() + h.stream_backoff
    h.stream_backoff = math.min(10, h.stream_backoff * 2)
    touch(h)
    return
  end
  if now() < h.stream_retry_at or h.status == "down" then return end
  local bin = find_curl()
  if not bin then return end
  local st = { parser = M.sse_parser(), connected = false, events = 0 }
  local handle = rex.exec.start(M.curl_argv(bin, h.editor, "events"), {
    timeout = FOREVER,
    stderr = false,
    stdout = function(chunk)
      for _, ev in ipairs(st.parser:feed(chunk)) do
        st.events = st.events + 1
        if ev.event == "ready" then
          st.connected = true
          h.stream_backoff = 0.5
          touch(h)
        elseif ev.event == "project-changed" then
          h.want_fetch = true
          h.next_poll = 0
          h.pushes = (h.pushes or 0) + 1
        end
      end
    end,
  })
  if not handle then
    h.stream_retry_at = now() + h.stream_backoff
    h.stream_backoff = math.min(10, h.stream_backoff * 2)
    return
  end
  st.h = handle
  h.stream = st
end

local function streaming(h) return h.stream ~= nil and h.stream.connected end

-- The one loop for the whole plugin (module-level rex.after callbacks run one
-- at a time, so every hub is served from here). Processes it starts live as
-- long as it runs; it ends when no pane is open, and that ends them too.
local function loop()
  while true do
    local any = false
    for _, h in pairs(hubs) do
      if next(h.panes) and not h.invalid then
        any = true
        local t = now()
        if h.want_fetch or t >= h.next_poll then
          poll(h)
          h.next_poll = now() + (streaming(h) and SAFETY_POLL or h.every)
        end
        ensure_stream(h)
      elseif h.stream then
        stop_stream(h)
      end
    end
    if not any then break end
    rex.sleep(TICK)
  end
  for _, h in pairs(hubs) do stop_stream(h) end
  looping = false
end

local function join(self, flavor)
  self.cache.flavor = flavor
  local editor, err = M.editor_url(self.options.editor or DEFAULT_EDITOR)
  local h
  if not editor then
    -- Shown on screen; never polled.
    h = hub_for("invalid:" .. tostring(self.options.editor))
    h.invalid, h.status = true, err
  else
    h = hub_for(editor)
    local every = tonumber(self.options.poll)
    if every then h.every = math.max(0.5, every) end
  end
  h.panes[self.id] = self
  self.cache.hub = h
  if not looping and not h.invalid then
    looping = true
    rex.after(0, loop)
  end
  self:every(0.15, function()
    if self.cache.dirty then
      self.cache.dirty = false
      self.state.rev = (self.state.rev or 0) + 1
    end
  end)
end

local function leave(self)
  local h = self.cache.hub
  if not h then return end
  h.panes[self.id] = nil
  if not next(h.panes) then stop_stream(h) end
end

local function stats()
  local out = { loop = looping, hubs = {} }
  for url, h in pairs(hubs) do
    out.hubs[#out.hubs + 1] = { editor = url, panes = npanes(h), polls = h.polls, loads = h.loads,
      pushes = h.pushes or 0, streaming = streaming(h), stream_running = h.stream ~= nil }
  end
  table.sort(out.hubs, function(a, b) return a.editor < b.editor end)
  return out
end

---------------------------------------------------------------------------
-- Shared drawing helpers
---------------------------------------------------------------------------

local function clamp(i, n) if n == 0 then return 1 end return math.max(1, math.min(n, i)) end

local function trunc(s, w)
  if w <= 0 then return "" end
  if #s <= w then return s end
  return s:sub(1, math.max(0, w - 1)) .. "…"
end

local function badge(h)
  if h.invalid then return S.err("✕ bad editor option") end
  if h.status == "live" then
    return S.dim((streaming(h) and "● live" or "○ polling") .. " · v" .. (h.version or ""):sub(1, 7))
  elseif h.status == "down" then
    return S.err("✕ editor down")
  elseif h.status == "connecting" then
    return S.dim("connecting…")
  end
  return S.warn(tostring(h.status))
end

local function header(frame, h, left)
  local top, body = frame:cut_top(1)
  top:print(1, 1, S.title(left))
  top:print_right(1, badge(h))
  return body
end

-- Down or not yet connected: only the down screen's own keys work (the
-- global keys are inert, a review nit for M1).
local function offline(h) return h.invalid or h.status ~= "live" or not h.ix end

local function project_path(self)
  local p = self.options.project
  if type(p) ~= "string" or p == "" then return nil end
  return p
end

local function dirname(p) return p:match("^(.*)/[^/]*$") or "." end

-- The start command for the down screen, or nil, err.
local function start_command(self)
  local h = self.cache.hub
  if h.invalid then return nil, h.status end
  local project = project_path(self)
  if not project then return nil, "no project option, so the server can't be started from here" end
  local argv, err = M.serve_argv(self.options.serve, { project = project, addr = M.addr(h.editor) })
  if not argv then return nil, err end
  return { argv = argv, cwd = dirname(project) }
end

local function down_screen(self, frame, h)
  if h.invalid then
    frame:print(2, 2, S.err(tostring(h.status)))
    return
  end
  if h.status == "connecting" then
    frame:print(2, 2, S.dim("connecting to " .. h.editor .. "…"))
    return
  end
  if h.reason then
    frame:print(2, 2, S.err(trunc(h.reason, frame.width - 3)))
    frame:print(2, 3, S.dim(trunc("so " .. h.editor .. " can't be reached", frame.width - 3)))
  else
    -- On a narrow pane, the URL goes on its own line rather than losing its port.
    local msg = "blockwire editor not reachable at " .. h.editor
    if #msg <= frame.width - 3 then
      frame:print(2, 2, S.err(msg))
    else
      frame:print(2, 2, S.err("editor not reachable at"))
      frame:print(2, 3, S.err(h.editor))
    end
  end
  if self.cache.flavor ~= "workspace" then
    frame:print(2, 4, S.dim("start it from the bw:canvas pane"))
    return
  end
  local c = self.cache.confirm
  if c then
    frame:print(2, 4, "Start the editor in a new tab (bw:server)?")
    frame:print(4, 6, S.title(trunc(M.quote_argv(c.argv), frame.width - 5)))
    frame:print(4, 7, S.dim("in " .. trunc(c.cwd, frame.width - 8)))
  elseif self.cache.start_error then
    frame:print(2, 4, S.warn(trunc(self.cache.start_error, frame.width - 3)))
    frame:print(2, 6, "r  ", S.dim("retry"))
  elseif self.cache.started then
    frame:print(2, 4, S.ok("started in bw:server: " .. trunc(self.cache.started, frame.width - 22)))
    frame:print(2, 5, S.dim("waiting for it to answer…"))
  else
    frame:print(2, 4, "s  ", S.dim("start it (shows the command first)"))
    frame:print(2, 5, "r  ", S.dim("retry"))
  end
end

---------------------------------------------------------------------------
-- Canvas (com.agentwidgets.blockwire.workspace)
---------------------------------------------------------------------------

local function draw_routes(self, frame, h)
  local rows = h.routes or {}
  if #rows == 0 then
    frame:print(2, 2, S.dim("This project has no routes or schedules yet."))
    return
  end
  local items = {}
  for i, r in ipairs(rows) do items[i] = { S.method(r.method), r.path, S.dim(r.desc) } end
  self.state.ri = clamp(self.state.ri or 1, #rows)
  frame:list{ items = items, columns = { 7, { max_width = 34 }, "auto" }, selected = self.state.ri }
end

local function draw_pipeline(self, frame, h)
  local steps = pipeline_of(h, h.place.route)
  local si = 1
  for i, s in ipairs(steps) do if s.id == h.place.block then si = i end end
  local BOX = 5 -- 4 box rows + 1 arrow
  local per = math.max(1, math.floor(frame.height / BOX))
  local first = 1
  if si > math.floor(per / 2) then first = math.max(1, math.min(si - math.floor(per / 2), #steps - per + 1)) end
  local w = math.min(frame.width - 4, 56)
  local x = math.max(1, math.floor((frame.width - w) / 2))
  local y = 1
  for i = first, #steps do
    if y + 3 > frame.height then break end
    local s = steps[i]
    local st = (i == si) and S.boxsel or S.box
    local kindlabel = " " .. s.kind .. " "
    frame:print(x, y, st("┌─"), S.kind(kindlabel), st(string.rep("─", math.max(0, w - 3 - #kindlabel)) .. "┐"))
    frame:print(x, y + 1, st("│ "), (i == si) and S.title(trunc(s.name, w - 4)) or trunc(s.name, w - 4))
    frame:print(x + w - 1, y + 1, st("│"))
    local ports = ""
    if #s.ins > 0 then ports = "in: " .. table.concat(s.ins, ", ") end
    if #s.outs > 0 then ports = ports .. (ports ~= "" and "  " or "") .. "out: " .. table.concat(s.outs, ", ") end
    frame:print(x, y + 2, st("│ "), S.dim(trunc(ports ~= "" and ports or s.desc, w - 4)))
    frame:print(x + w - 1, y + 2, st("│"))
    frame:print(x, y + 3, st("└" .. string.rep("─", w - 2) .. "┘"))
    if i < #steps and y + 4 <= frame.height then frame:print(x + math.floor(w / 2), y + 4, S.dim("▼")) end
    y = y + BOX
  end
end

local function canvas_draw(self, frame)
  local h = self.cache.hub
  frame:fill()
  local crumb = (h.ix and h.name) or "blockwire"
  local route = h.ix and h.place.route and h.ix.byid[h.place.route]
  local mode = self.state.mode or "routes"
  if mode == "pipeline" and route then
    local c = route.config or {}
    local what = route.kind == "schedule" and ("CRON " .. route.name) or ((c.method or "?") .. " " .. (c.path or ""))
    crumb = crumb .. " › " .. what
  else
    crumb = crumb .. " › Routes"
  end
  if offline(h) then crumb = "blockwire workspace" end
  local body = header(frame, h, crumb)
  local main, foot = body:cut_bottom(1)
  if offline(h) then
    down_screen(self, main, h)
    foot:hints(self.cache.confirm and { { key = "enter", label = "run" }, { key = "esc", label = "cancel" } }
      or (h.status == "down" and { { key = "s", label = "start" }, { key = "r", label = "retry" } } or {}))
    return
  end
  if mode == "pipeline" and route then draw_pipeline(self, main, h) else draw_routes(self, main, h) end
  local hints = (mode == "pipeline" and route)
    and { { key = "↑↓", label = "step" }, { key = "esc", label = "routes" }, { key = "ctrl+r", label = "refresh" } }
    or { { key = "↑↓", label = "move" }, { key = "enter", label = "open" }, { key = "ctrl+r", label = "refresh" } }
  local hb, info = foot:cut_right(math.min(math.floor(foot.width / 2), #(h.timing or "") + 1))
  hb:hints(hints)
  if h.timing then info:print_right(1, S.dim(h.timing)) end
end

local function set_place(h, route, block, from)
  h.place.route, h.place.block, h.place.from = route, block or route, from
  h.place.seq = (h.place.seq or 0) + 1
  -- Every other pane follows: canvases show the pipeline, trees light up the row.
  local rows, want = nil, block or route
  for _, p in pairs(h.panes) do
    if p.cache.flavor == "workspace" then
      if p.id ~= from then
        p.state.mode = "pipeline"
        for i, r in ipairs(h.routes or {}) do if r.id == route then p.state.ri = i end end
      end
      p:emit("selected", { route = route, block = want })
    elseif p.cache.flavor == "tree" and p.id ~= from then
      rows = rows or tree_of(h)
      for i, r in ipairs(rows) do if r.id == want then p.state.ti = i end end
    end
  end
  touch(h)
end

local function canvas_move(self, d)
  local h = self.cache.hub
  if offline(h) then return end
  if (self.state.mode or "routes") == "pipeline" then
    local steps = pipeline_of(h, h.place.route)
    local si = 1
    for i, s in ipairs(steps) do if s.id == h.place.block then si = i end end
    si = clamp(si + d, #steps)
    if steps[si] then set_place(h, h.place.route, steps[si].id, self.id) end
  else
    self.state.ri = clamp((self.state.ri or 1) + d, #(h.routes or {}))
    self.cache.dirty = true
  end
end

local function canvas_enter(self)
  local h = self.cache.hub
  if self.cache.confirm then
    -- Run the confirmed start command in a new tab (no shell: the argv as is).
    local c = self.cache.confirm
    self.cache.confirm = nil
    local layout = rex.layout.block{ flavor = SHELL, options = { command = c.argv, cwd = c.cwd }, label = "bw:server" }
    local w, err = rex.session.new_window{ focus = false, layout = layout }
    if w then
      self.cache.started = M.quote_argv(c.argv)
      self.cache.start_error = nil
      h.next_poll = 0
      self:emit("opened", { intent = "server", block_id = w.block_ids and w.block_ids[1] or "" })
    else
      self.cache.start_error = "couldn't open the bw:server tab: " .. tostring(err)
    end
    self.cache.dirty = true
    return
  end
  if offline(h) then return end
  if (self.state.mode or "routes") == "routes" then
    local r = (h.routes or {})[self.state.ri or 1]
    if not r then return end
    self.state.mode = "pipeline"
    set_place(h, r.id, r.id, self.id)
  end
end

local function canvas_escape(self)
  local h = self.cache.hub
  if self.cache.confirm then self.cache.confirm = nil; self.cache.dirty = true; return end
  if offline(h) then return end
  if self.state.mode == "pipeline" then self.state.mode = "routes"; self.cache.dirty = true end
end

-- `s` on the down screen: show the command first; Enter runs it.
local function canvas_start(self)
  local h = self.cache.hub
  if h.status ~= "down" or h.invalid then return end
  local c, err = start_command(self)
  if not c then self.cache.start_error = err else self.cache.confirm = c; self.cache.start_error = nil end
  self.cache.dirty = true
end

local function canvas_retry(self)
  local h = self.cache.hub
  if h.status ~= "down" or h.invalid then return end
  self.cache.start_error = nil
  h.next_poll = 0
  self.cache.dirty = true
end

local function refresh(self)
  local h = self.cache.hub
  if offline(h) then return end
  h.want_fetch = true
  h.next_poll = 0
end

local function canvas_get(self)
  local h = self.cache.hub
  return { status = h.invalid and "invalid" or h.status, editor = h.editor, version = h.version,
           project = h.name, streaming = streaming(h), reason = h.reason, curl = curl_path,
           place = { route = h.place.route, block = h.place.block }, mode = self.state.mode or "routes",
           routes = #(h.routes or {}), loads = h.loads, polls = h.polls, timing = h.timing,
           confirm = self.cache.confirm and M.quote_argv(self.cache.confirm.argv) or nil,
           plugin = stats() }
end

local function need_project(h)
  if h.invalid then error(tostring(h.status), 0) end
  if not h.ix then error("the editor at " .. h.editor .. " isn't loaded (" .. tostring(h.status) .. ")", 0) end
end

local function later(what) return function() error(what, 0) end end

rex.block_type{
  name = "com.agentwidgets.blockwire.workspace",
  title = "blockwire workspace",
  description = "The middle pane of the blockwire workspace: a blockwire project's routes and each route's pipeline, live from the editor server (blockwire serve), read-only. Use it to watch and navigate a blockwire app from the terminal, beside com.agentwidgets.blockwire.tree.",
  options = { project = "string?", editor = "string?", serve = "array?", follow_editor = "boolean?",
              poll = "number?", title = "string?" },
  create = function(self)
    self.state.mode = self.state.mode or "routes"
    join(self, "workspace")
  end,
  close = leave,
  draw = canvas_draw,
  keys = {
    up = function(self) canvas_move(self, -1) end,
    down = function(self) canvas_move(self, 1) end,
    k = function(self) canvas_move(self, -1) end,
    j = function(self) canvas_move(self, 1) end,
    enter = canvas_enter,
    escape = canvas_escape,
    s = canvas_start,
    r = canvas_retry,
    ["ctrl+r"] = refresh,
  },
  methods = {
    get = { description = "The pane's state: editor status, project version, the shared place, the mode, and the plugin's hubs.", args = {}, run = canvas_get },
    select = {
      description = "Go to a block: its route's pipeline, with the block selected. The route is found from the block.",
      args = { block = "string" },
      run = function(self, a)
        local h = self.cache.hub
        need_project(h)
        local route = M.route_of(h.ix, a.block)
        if not route then error("no route or schedule contains block " .. string.format("%q", a.block), 0) end
        self.state.mode = "pipeline"
        set_place(h, route, a.block, self.id)
        return { route = route, block = a.block }
      end,
    },
    place = {
      description = "Read the shared place, or set it: a route (and optionally a block in its pipeline).",
      args = { route = "string?", block = "string?" },
      run = function(self, a)
        local h = self.cache.hub
        if a.route == nil and a.block == nil then return { route = h.place.route, block = h.place.block } end
        need_project(h)
        local route = a.route
        if not route then route = M.route_of(h.ix, a.block) end
        local rb = route and h.ix.byid[route]
        if not (rb and (rb.kind == "route" or rb.kind == "schedule")) then
          error("no route " .. string.format("%q", tostring(route)), 0)
        end
        if a.block and not h.ix.byid[a.block] then error("no block " .. string.format("%q", a.block), 0) end
        self.state.mode = "pipeline"
        set_place(h, route, a.block or route, self.id)
        return { route = route, block = a.block or route }
      end,
    },
    refresh = {
      description = "Fetch the project again now.",
      args = {},
      run = function(self)
        local h = self.cache.hub
        if h.invalid then error(tostring(h.status), 0) end
        h.want_fetch = true
        h.next_poll = 0
        return { status = h.status }
      end,
    },
    open = { description = "Open something for a block (code, tests, logs, agent, web). Not in M1.", args = { target = "string?", what = "string" }, run = later("open isn't available yet: it arrives in M2 (act-on-block keys)") },
    start_agent = { description = "Start a standing role agent. Not in M1.", args = { role = "string" }, run = later("start_agent isn't available yet: it arrives in M4 (agents pane)") },
    stop_agent = { description = "Stop a standing role agent. Not in M1.", args = { role = "string" }, run = later("stop_agent isn't available yet: it arrives in M4 (agents pane)") },
    mark_reviewed = { description = "Mark a changed block reviewed. Not available yet.", args = { block = "string" }, run = later("editing from Rex waits for the editor's author header (decision D3)") },
    set_review_status = { description = "Set a review item's status. Not available yet.", args = { block = "string", status = "string", comment = "string?" }, run = later("editing from Rex waits for the editor's author header (decision D3)") },
  },
  events = {
    changed = { version = "string", first = "boolean" },
    selected = { route = "string", block = "string" },
    diagnostics = { count = "integer" },
    opened = { intent = "string", block_id = "string" },
    review_changed = { pending = "integer" },
  },
}

---------------------------------------------------------------------------
-- Tree (com.agentwidgets.blockwire.tree)
---------------------------------------------------------------------------

local function tree_draw(self, frame)
  local h = self.cache.hub
  frame:fill()
  local body = header(frame, h, "Tree")
  local main, foot = body:cut_bottom(1)
  if offline(h) then down_screen(self, main, h) return end
  local rows = tree_of(h)
  self.state.ti = clamp(self.state.ti or 1, #rows)
  local items = {}
  for i, r in ipairs(rows) do
    local ind = string.rep("  ", r.depth)
    if r.kind == "group" then
      items[i] = { S.title(ind .. "▾ " .. r.label), "" }
    elseif r.kind == "route" or r.kind == "schedule" then
      items[i] = { ind .. (r.id == h.place.route and "▾ " or "▸ ") .. r.label, "" }
    else
      items[i] = { ind .. "  " .. r.label, S.kind(r.kind) }
    end
  end
  main:list{ items = items, columns = { "auto", 8 }, selected = self.state.ti }
  foot:hints{ { key = "↑↓", label = "move" }, { key = "enter", label = "go" } }
end

local function tree_go(self)
  local h = self.cache.hub
  if offline(h) then return end
  local r = tree_of(h)[self.state.ti or 1]
  if not (r and r.route) then return end
  set_place(h, r.route, r.id, self.id)
end

local function tree_move(self, d)
  local h = self.cache.hub
  if offline(h) then return end
  self.state.ti = clamp((self.state.ti or 1) + d, #tree_of(h))
  self.cache.dirty = true
end

rex.block_type{
  name = "com.agentwidgets.blockwire.tree",
  title = "blockwire tree",
  description = "The right pane of the blockwire workspace: a blockwire project as a tree (routes by path, the open route's steps, shared resources), live and synced with the com.agentwidgets.blockwire.workspace pane. Use it beside that pane.",
  options = { editor = "string?", poll = "number?" },
  create = function(self) join(self, "tree") end,
  close = leave,
  draw = tree_draw,
  keys = {
    up = function(self) tree_move(self, -1) end,
    down = function(self) tree_move(self, 1) end,
    k = function(self) tree_move(self, -1) end,
    j = function(self) tree_move(self, 1) end,
    enter = tree_go,
    ["ctrl+r"] = refresh,
  },
  methods = {
    get = {
      description = "The tree's state: the selected row, the shared place and the editor status.",
      args = {},
      run = function(self)
        local h = self.cache.hub
        local r = (not offline(h)) and tree_of(h)[self.state.ti or 1] or nil
        return { status = h.invalid and "invalid" or h.status, row = r and r.label, row_id = r and r.id,
                 place = { route = h.place.route, block = h.place.block }, loads = h.loads }
      end,
    },
  },
}
