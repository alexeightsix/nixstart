-- blockwire workspace: M1 SPIKE (read-only). See docs/design/blockwire-workspace.md.
--
-- Flavors: com.agentwidgets.blockwire.workspace  (the middle pane: Routes, then a pipeline)
--          com.agentwidgets.blockwire.tree       (the right pane: the project tree)
-- Both share one module-level hub per editor URL: one poller, one decoded
-- project and one "place" (route + block), so selecting in the tree focuses the
-- block in the canvas. Live updates: HEAD /api/project every `poll` seconds,
-- refetching only when X-Project-Version changes. Never writes to the editor.

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/blockwire"):gsub("/", ".")
local M = require(here .. ".model")

local tui = rex.tui
local S = {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  kind = tui.style{ fg = "cyan" },
  method = tui.style{ fg = "green", bold = true },
  sel = tui.style{ reverse = true },
  warn = tui.style{ fg = "yellow" },
  err = tui.style{ fg = "red", bold = true },
  box = tui.style{ fg = "blue" },
  boxsel = tui.style{ fg = "yellow", bold = true },
}

local DEFAULT_EDITOR = "http://127.0.0.1:7070"

---------------------------------------------------------------------------
-- Hub: shared by every block of this plugin (one Lua process per plugin).
---------------------------------------------------------------------------

local hubs = {}

local function hub_for(editor)
  local h = hubs[editor]
  if h then return h end
  h = { editor = editor, panes = {}, place = {}, status = "connecting", loads = 0 }
  hubs[editor] = h
  return h
end

local function touch(h)
  for _, self in pairs(h.panes) do self.cache.dirty = true end
end

local function curl(args)
  local argv = { "curl", "-s", "-m", "10" }
  for _, a in ipairs(args) do argv[#argv + 1] = a end
  return rex.exec(argv)
end

local function fetch(h)
  local r = curl({ h.editor .. "/api/project" })
  if not r or r.code ~= 0 then return false, "GET /api/project failed" end
  local t0 = os.clock()
  local ok, p = pcall(rex.json.decode, r.stdout)
  if not ok or type(p) ~= "table" then return false, "bad project JSON" end
  local t1 = os.clock()
  h.ix = M.index(p)
  h.routes = M.routes(h.ix)
  h.loads = h.loads + 1
  h.timing = string.format("%d KB · decode %d ms · index %d ms", math.floor(#r.stdout / 1024),
    math.floor((t1 - t0) * 1000), math.floor((os.clock() - t1) * 1000))
  return true
end

local function poll_once(h)
  local r = curl({ "-I", h.editor .. "/api/project" })
  local v = r and r.code == 0 and (r.stdout or ""):match("[Xx]%-[Pp]roject%-[Vv]ersion: *(%x+)")
  if not v then
    h.status = "down"
    h.version = nil
  elseif v ~= h.version then
    local ok, err = fetch(h)
    if ok then h.version = v; h.status = "live" else h.status = err end
  end
  touch(h)
end

-- One poll loop for the whole plugin, serving every hub. Found in the spike: a
-- second rex.after loop started while another one is sleeping in rex.sleep
-- never ran (Rex 1.1.0-preview.2), so hubs must not each own a loop.
local looping = false
local function poll_loop()
  while true do
    local any, every = false, 5
    for _, h in pairs(hubs) do
      if next(h.panes) and not h.invalid then
        any = true
        every = math.min(every, h.every or 1)
        poll_once(h)
      end
    end
    if not any then break end
    rex.sleep(every)
  end
  looping = false
end

local function join(self)
  local editor, err = M.editor_url(self.options.editor or DEFAULT_EDITOR)
  if not editor then
    -- Shown in the header; never polled (poll_loop skips invalid hubs).
    local h = hub_for("invalid:" .. tostring(self.options.editor))
    h.invalid, h.status = true, err
    h.panes[self.id] = self
    self.cache.hub = h
    return
  end
  local h = hub_for(editor)
  h.panes[self.id] = self
  self.cache.hub = h
  h.every = math.min(h.every or 5, math.max(0.5, tonumber(self.options.poll) or 1))
  if not looping then
    looping = true
    rex.after(0, poll_loop)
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
  if h then h.panes[self.id] = nil end
end

---------------------------------------------------------------------------
-- Shared drawing helpers
---------------------------------------------------------------------------

local function header(frame, h, left)
  local top, body = frame:cut_top(1)
  top:print(1, 1, S.title(left))
  local badge
  if h.status == "live" then badge = S.dim("● live · v" .. (h.version or ""):sub(1, 7))
  elseif h.status == "down" then badge = S.err("✕ editor down")
  else badge = S.warn(tostring(h.status)) end
  top:print_right(1, badge)
  return body
end

local function down_screen(frame, h)
  frame:print(2, 2, S.err("blockwire editor not reachable at " .. h.editor))
  frame:print(2, 4, "s  start it: ", S.dim("blockwire serve (in a bw:server tab; M1 TODO)"))
  frame:print(2, 5, "r  retry")
end

local function clamp(i, n) if n == 0 then return 1 end return math.max(1, math.min(n, i)) end

local function trunc(s, w)
  if w <= 0 then return "" end
  if #s <= w then return s end
  return s:sub(1, math.max(0, w - 1)) .. "…"
end

---------------------------------------------------------------------------
-- Canvas (middle): Routes list, then a route's pipeline as boxes.
---------------------------------------------------------------------------

local function canvas_steps(h)
  if not (h.ix and h.place.route) then return {} end
  return M.pipeline(h.ix, h.place.route)
end

local function draw_routes(self, frame, h)
  local rows = h.routes or {}
  local items = {}
  for i, r in ipairs(rows) do
    items[i] = { S.method(r.method), r.path, S.dim(r.desc) }
  end
  self.state.ri = clamp(self.state.ri or 1, #rows)
  frame:list{ items = items, columns = { 7, { max_width = 34 }, "auto" }, selected = self.state.ri }
end

local function draw_pipeline(self, frame, h)
  local steps = canvas_steps(h)
  local sel = h.place.block
  local si = 1
  for i, s in ipairs(steps) do if s.id == sel then si = i end end
  local BOX = 5 -- rows per step: 4 box rows + 1 arrow
  local per = math.max(1, math.floor(frame.height / BOX))
  local first = math.max(1, si - per + 1)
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
    self.cache.hits[y] = s.id; self.cache.hits[y + 1] = s.id; self.cache.hits[y + 2] = s.id; self.cache.hits[y + 3] = s.id
    y = y + BOX
  end
end

local function canvas_draw(self, frame)
  local h = self.cache.hub
  self.cache.hits = {}
  frame:fill()
  local crumb = "my project"
  if h.ix then crumb = h.ix.project.name or crumb end
  local mode = self.state.mode or "routes"
  local route = h.ix and h.place.route and h.ix.byid[h.place.route]
  if mode == "pipeline" and route then
    local c = route.config or {}
    crumb = crumb .. " › " .. (c.method or route.kind) .. " " .. (c.path or route.name or "")
  else
    crumb = crumb .. " › Routes"
  end
  local body = header(frame, h, crumb)
  local main, foot = body:cut_bottom(1)
  if h.status == "down" then
    down_screen(main, h)
  elseif not h.ix then
    main:print(2, 2, S.dim("loading…"))
  elseif mode == "pipeline" and route then
    draw_pipeline(self, main, h)
  else
    draw_routes(self, main, h)
  end
  local hints = mode == "pipeline"
    and { { key = "↑↓", label = "step" }, { key = "esc", label = "routes" }, { key = "r", label = "refresh" } }
    or { { key = "↑↓", label = "move" }, { key = "enter", label = "open" }, { key = "r", label = "refresh" } }
  local hb, info = foot:cut_right(math.min(math.floor(foot.width / 2), #(h.timing or "") + 1))
  hb:hints(hints)
  if h.timing then info:print_right(1, S.dim(h.timing)) end
end

local function canvas_move(self, d)
  local h = self.cache.hub
  if (self.state.mode or "routes") == "pipeline" then
    local steps = canvas_steps(h)
    local si = 1
    for i, s in ipairs(steps) do if s.id == h.place.block then si = i end end
    si = clamp(si + d, #steps)
    if steps[si] then h.place.block = steps[si].id end
  else
    self.state.ri = clamp((self.state.ri or 1) + d, #(h.routes or {}))
    local r = (h.routes or {})[self.state.ri]
    if r then h.place.route = r.id end
  end
  touch(h)
end

local function canvas_open(self)
  local h = self.cache.hub
  local r = (h.routes or {})[self.state.ri or 1]
  if not r then return end
  h.place.route = r.id
  h.place.block = r.id
  self.state.mode = "pipeline"
  touch(h)
end

local function refresh(self)
  local h = self.cache.hub
  h.version = nil
  self.cache.dirty = true
end

-- Follow the hub: a place set elsewhere (the tree) switches to that pipeline.
local function canvas_follow(self)
  local h = self.cache.hub
  if h.place.route and h.place.from == "tree" then
    self.state.mode = "pipeline"
    for i, r in ipairs(h.routes or {}) do if r.id == h.place.route then self.state.ri = i end end
    h.place.from = nil
  end
end

rex.block_type{
  name = "com.agentwidgets.blockwire.workspace",
  title = "blockwire canvas",
  description = "The middle pane of the blockwire workspace: a blockwire project's routes and the selected route's pipeline, live from the editor server (read-only spike). Use it to watch and navigate a blockwire app from the terminal.",
  options = { editor = "string?", poll = "number?", title = "string?" },
  create = function(self)
    self.state.mode = self.state.mode or "routes"
    self.cache.hits = {}
    join(self)
  end,
  close = leave,
  draw = function(self, frame) canvas_follow(self) canvas_draw(self, frame) end,
  keys = {
    up = function(self) canvas_move(self, -1) end,
    down = function(self) canvas_move(self, 1) end,
    k = function(self) canvas_move(self, -1) end,
    j = function(self) canvas_move(self, 1) end,
    enter = function(self) if (self.state.mode or "routes") == "routes" then canvas_open(self) end end,
    escape = function(self) self.state.mode = "routes"; touch(self.cache.hub) end,
    r = refresh,
  },
  on = {
    mouse = function(self, e)
      if e.kind ~= "press" or e.button ~= "left" then return end
      local h = self.cache.hub
      if (self.state.mode or "routes") == "pipeline" then
        local id = self.cache.hits[(e.y or 0) - 1]
        if id then h.place.block = id; touch(h) end
      else
        self.state.ri = clamp((e.y or 0) - 1, #(h.routes or {}))
        canvas_open(self)
      end
    end,
  },
  methods = {
    get = {
      description = "The canvas state: editor status, project version, place and mode.",
      args = {},
      run = function(self)
        local h = self.cache.hub
        return { status = h.status, version = h.version, place = { route = h.place.route, block = h.place.block },
                 mode = self.state.mode, routes = #(h.routes or {}), loads = h.loads, timing = h.timing }
      end,
    },
    select = {
      description = "Go to a route (and optionally a block in its pipeline).",
      args = { route = "string", block = "string?" },
      run = function(self, a)
        local h = self.cache.hub
        if not (h.ix and h.ix.byid[a.route]) then error("no route " .. string.format("%q", a.route), 0) end
        h.place.route = a.route
        h.place.block = a.block or a.route
        self.state.mode = "pipeline"
        touch(h)
        return { route = h.place.route, block = h.place.block }
      end,
    },
  },
}

---------------------------------------------------------------------------
-- Tree (right)
---------------------------------------------------------------------------

local function tree_rows(h)
  if not h.ix then return {} end
  return M.tree(h.ix, h.place.route)
end

local function tree_draw(self, frame)
  local h = self.cache.hub
  frame:fill()
  local body = header(frame, h, "Tree")
  local main, foot = body:cut_bottom(1)
  if h.status == "down" then down_screen(main, h) return end
  local rows = tree_rows(h)
  -- follow the place: light up the selected block, or the route
  local want = h.place.block or h.place.route
  if want and self.cache.followed ~= want then
    for i, r in ipairs(rows) do if r.id == want then self.state.ti = i end end
    self.cache.followed = want
  end
  self.state.ti = clamp(self.state.ti or 1, #rows)
  local items = {}
  for i, r in ipairs(rows) do
    local ind = string.rep("  ", r.depth)
    if r.kind == "group" then
      items[i] = { S.title(ind .. "▾ " .. r.label), "" }
    elseif r.kind == "route" or r.kind == "schedule" then
      local open = r.id == h.place.route
      items[i] = { ind .. (open and "▾ " or "▸ ") .. r.label, "" }
    else
      items[i] = { ind .. "  " .. r.label, S.kind(r.kind) }
    end
  end
  local l = main:list{ items = items, columns = { "auto", 8 }, selected = self.state.ti }
  self.cache.top = l and l.top or 1
  foot:hints{ { key = "↑↓", label = "move" }, { key = "enter", label = "go" } }
end

local function tree_go(self)
  local h = self.cache.hub
  local r = tree_rows(h)[self.state.ti or 1]
  if not (r and r.route) then return end
  h.place.route = r.route
  h.place.block = r.id
  h.place.from = "tree"
  self.cache.followed = r.id
  touch(h)
end

local function tree_move(self, d)
  self.state.ti = clamp((self.state.ti or 1) + d, #tree_rows(self.cache.hub))
  self.cache.followed = nil
  self.cache.dirty = true
end

rex.block_type{
  name = "com.agentwidgets.blockwire.tree",
  title = "blockwire tree",
  description = "The right pane of the blockwire workspace: the project as a tree (routes by path, the open route's steps, shared resources), synced with the canvas pane. Use it beside the blockwire canvas.",
  options = { editor = "string?", poll = "number?" },
  create = function(self) join(self) end,
  close = leave,
  draw = tree_draw,
  keys = {
    up = function(self) tree_move(self, -1) end,
    down = function(self) tree_move(self, 1) end,
    k = function(self) tree_move(self, -1) end,
    j = function(self) tree_move(self, 1) end,
    enter = tree_go,
  },
  on = {
    mouse = function(self, e)
      if e.kind ~= "press" or e.button ~= "left" then return end
      self.state.ti = (self.cache.top or 1) + (e.y or 0) - 2
      tree_go(self)
    end,
  },
  methods = {
    get = {
      description = "The tree state: the selected row and the shared place.",
      args = {},
      run = function(self)
        local h = self.cache.hub
        local r = tree_rows(h)[self.state.ti or 1]
        return { row = r and r.label, place = { route = h.place.route, block = h.place.block }, loads = h.loads }
      end,
    },
  },
}
