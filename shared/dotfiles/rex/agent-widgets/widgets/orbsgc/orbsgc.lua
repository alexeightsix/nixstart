-- Orbs GC board: a Rex block that lists every orb with its GC countdown, so you can see
-- what is about to be deleted before the confirm popup, and keep or mark orbs.
--
-- Flavor:  com.agentwidgets.orbsgc.orbsgc
-- Options: { title = "string?", poll = "number?", orbs = "string?" }
--          poll: seconds between looks (default 5). orbs: the full path of the orbs
--          program (default: found on PATH or in the usual places; tests give a fake).
-- Methods: get, refresh, keep, mark
-- Events:  changed { total, marked }
--
-- Read-mostly: it runs `orbs api GET /v1/orbs` every few seconds. keep and mark run
-- `orbs api DELETE|POST /v1/orbs/NAME/gc`. It never creates or destroys orbs.
--
-- How it polls: one plugin-wide loop (a single rex.after callback that never returns while
-- blocks are open) serves every block, because a command lives only as long as the callback
-- that started it. See widgets/composelogs for the same shape.
--
-- See widgets/orbsgc/README.md (people) and widgets/orbsgc/AGENTS.md (agents).

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/orbsgc"):gsub("/", ".")
local M = require(here .. ".model")
local F = require(here:gsub("widgets%.orbsgc$", "") .. "scripts.lib.find_program")

local tui = rex and rex.tui
local unpack = table.unpack or unpack

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local S = tui and {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  soon = tui.style{ fg = "red", bold = true },
  close = tui.style{ fg = "yellow", bold = true },
  later = tui.style{ fg = "green" },
  kept = tui.style{ dim = true },
  running = tui.style{ fg = "green" },
  other = tui.style{ fg = "yellow" },
  problem = tui.style{ fg = "red", bold = true },
  selected = tui.style{ reverse = true },
} or {}

local function draw(self, frame)
  local state = self.state
  local now = os.time()
  local header, rest = frame:cut_top(2)
  local body, footer = rest:cut_bottom(1)
  local c = M.counts(state)

  header:print(1, 1, S.title(state.title))
  local summary = string.format("%d orbs, %d marked", c.total, c.marked)
  header:print_right(1, c.marked > 0 and S.close(summary) or S.dim(summary))
  if state.error then
    header:print(1, 2, S.problem("can't read the orbs"))
  elseif state.fetched_at then
    header:print(1, 2, S.dim(string.format("looked %ds ago, every %ds", math.max(0, now - state.fetched_at), state.poll)))
  else
    header:print(1, 2, S.dim("looking..."))
  end

  if state.error then
    local lines = { S.problem(state.error), "", S.dim("Press r to try again.") }
    for r, line in ipairs(lines) do body:print(2, r + 1, line) end
  elseif #state.orbs == 0 then
    body:print(2, 2, S.dim(state.fetched_at and "No orbs." or "Waiting for the first answer..."))
  else
    local rows = {}
    for r, o in ipairs(state.orbs) do
      local left = M.left(state, o, now)
      local urgency = M.urgency(state, o, now)
      local st = o.state == "running" and S.running or (o.state == "stopped" and S.dim or S.other)
      rows[r] = {
        o.name,
        st(o.state),
        S[urgency](left and M.format_left(left) or "kept"),
        S.dim(o.priority),
      }
    end
    M.clamp_cursor(state)
    body:list{
      items = rows,
      columns = { "auto", 10, 7, 8 },
      selected = state.cursor,
      selected_style = S.selected,
    }
  end

  footer:hints{
    { key = "j/k", label = "move" },
    { key = "p", label = "keep" },
    { key = "m", label = "mark" },
    { key = "r", label = "refresh" },
  }
end

---------------------------------------------------------------------------
-- Talking to orbs
---------------------------------------------------------------------------

-- The orbs program: the option, or found by the finder. Nil, message when missing.
local function orbs_path(self)
  local given = self.options and self.options.orbs
  if type(given) == "string" and given ~= "" then return given end
  local path = F.find("orbs")
  if not path then return nil, F.message("orbs") end
  return path
end

-- Run `orbs api ...` and return its stdout, or nil and a reason. Outside any pcall.
local function orbs_api(self, argv)
  local program, err = orbs_path(self)
  if not program then return nil, err end
  local full = { program }
  for _, a in ipairs(argv) do full[#full + 1] = a end
  local r, e = F.exec(full, { timeout = 15, env = F.child_env() })
  if not r then return nil, e end
  if r.timed_out then return nil, "orbs did not answer within 15 seconds" end
  if not r.ok then
    local text = (r.stderr ~= "" and r.stderr or r.stdout):gsub("^orbs: ", ""):gsub("%s+$", "")
    return nil, text ~= "" and text or ("orbs ended with code " .. tostring(r.code))
  end
  return r.stdout
end

local function emit_changed(self)
  local c = M.counts(self.state)
  self:emit("changed", { total = c.total, marked = c.marked })
end

-- One look: ask the daemon, update the state, tell watchers if the list changed.
local function look(self)
  local out, err = orbs_api(self, { "api", "GET", "/v1/orbs" })
  if not out then
    M.set_error(self.state, err)
    return
  end
  local decoded, derr = rex.json.decode(out)
  if decoded == nil then
    M.set_error(self.state, "the orbs API answered something that is not JSON: " .. tostring(derr))
    return
  end
  local changed, why = M.set_orbs(self.state, decoded, os.time())
  if changed == nil then
    M.set_error(self.state, why)
  elseif changed then
    emit_changed(self)
  end
end

---------------------------------------------------------------------------
-- The plugin-wide loop
---------------------------------------------------------------------------

local blocks = {}   -- block id -> self
local loop = { running = false, beat = 0 }

local function run_loop()
  loop.running = true
  while next(blocks) do
    loop.beat = os.time()
    local list = {}
    for _, self in pairs(blocks) do list[#list + 1] = self end
    for _, self in ipairs(list) do
      if self.cache.closed then
        blocks[self.id] = nil
      elseif os.time() >= (self.cache.due or 0) then
        look(self)
        self.cache.due = os.time() + self.state.poll
      end
    end
    rex.sleep(0.25)
  end
  loop.running = false
end

local function ensure_loop()
  if loop.running and os.time() - loop.beat < 10 then return end
  loop.beat = os.time()
  rex.after(0, run_loop)
end

local function look_soon(self) self.cache.due = 0 end

---------------------------------------------------------------------------
-- Keys and methods
---------------------------------------------------------------------------

local function move_cursor(delta)
  return function(self)
    self.state.cursor = (self.state.cursor or 1) + delta
    M.clamp_cursor(self.state)
  end
end

-- keep: take the mark away. Returns the orb's name, or nil and a reason.
local function do_keep(self, ref)
  local o, err = M.find(self.state, ref)
  if not o then return nil, err end
  local out, e = orbs_api(self, M.keep_argv(o.name))
  if not out then return nil, e end
  look_soon(self)
  return { name = o.name, marked = false }
end

local function do_mark(self, ref, length)
  local o, err = M.find(self.state, ref)
  if not o then return nil, err end
  if not M.valid_duration(length) then return nil, string.format("%q is not a duration, like 30m or 2h", tostring(length)) end
  local out, e = orbs_api(self, M.mark_argv(o.name, length))
  if not out then return nil, e end
  look_soon(self)
  return { name = o.name, marked = true, ["in"] = (length and M.trim(length) ~= "") and M.trim(length) or "default" }
end

local function ref_of_cursor(self)
  local o = M.at_cursor(self.state)
  return o and { name = o.name } or nil
end

function M.declare()
  rex.block_type{
    name = M.FLAVOR,
    title = "Orbs GC board",
    description = "A live board of every orb with its GC countdown (when it will be deleted), state and priority, marked orbs first. Use it to watch what is about to be deleted before the confirm popup, and to keep an orb (take its mark away) or mark one. It never creates or destroys orbs.",
    options = { title = "string?", poll = "number?", orbs = "string?" },

    create = function(self)
      -- create runs again when a block is restored: keep what was saved.
      if type(self.state.orbs) ~= "table" then M.init(self.state, self.options) end
      self.cache.closed = false
      blocks[self.id] = self
      look_soon(self)
      if not self.cache.ticking then
        self.cache.ticking = true
        -- The countdown moves every second: change the state so the pane redraws.
        self:every(1, function() self.state.tick = ((self.state.tick or 0) + 1) % 1000000 end)
      end
      ensure_loop()
    end,

    close = function(self)
      self.cache.closed = true
      blocks[self.id] = nil
    end,

    draw = draw,

    keys = {
      j = move_cursor(1), down = move_cursor(1),
      k = move_cursor(-1), up = move_cursor(-1),
      g = function(self) self.state.cursor = 1 end,
      ["shift+g"] = function(self) self.state.cursor = #self.state.orbs; M.clamp_cursor(self.state) end,
      r = function(self) look_soon(self) end,
      p = function(self)
        local ref = ref_of_cursor(self)
        if not ref then return end
        local r, err = do_keep(self, ref)
        if not r then M.set_error(self.state, err) end
      end,
      m = function(self)
        local ref = ref_of_cursor(self)
        if not ref then return end
        local length = self:input{ title = "Delete " .. ref.name .. " in (30m, 2h; empty is 1h)", value = "1h" }
        if length == nil then return end
        local r, err = do_mark(self, ref, length)
        if not r then M.set_error(self.state, err) end
      end,
    },

    methods = {
      get = {
        description = "Return the title, poll interval, the last error (nil when the last look worked), when it last looked (fetched_at, a unix time), counts (total, marked, kept, running, stopped, other) and every orb with its index, name, state, priority, marked, gc_left (seconds until deletion, 0 when not marked, counting down) and urgency (soon: 60s or less, close: 10m or less, later, kept).",
        run = function(self) return M.snapshot(self.state, os.time()) end,
      },
      refresh = {
        description = "Look at the orbs now, without waiting for the next poll, and return the same as get.",
        run = function(self)
          look(self)
          self.cache.due = os.time() + self.state.poll
          return M.snapshot(self.state, os.time())
        end,
      },
      keep = {
        description = "Take the GC mark away from an orb, so it is not deleted. Name it with name (with or without orb-, or a unique prefix) or index.",
        args = { name = "string?", index = "integer?" },
        run = function(self, a)
          local r, err = do_keep(self, a or {})
          if not r then error(err, 0) end
          return r
        end,
      },
      mark = {
        description = "Mark an orb to be deleted after in (like 30m or 2h; 1h when left out). It waits until no terminal in the orb was used for a while. Name it with name or index.",
        args = { name = "string?", index = "integer?", ["in"] = "string?" },
        run = function(self, a)
          a = a or {}
          local r, err = do_mark(self, a, a["in"])
          if not r then error(err, 0) end
          return r
        end,
      },
    },

    events = {
      changed = { total = "integer", marked = "integer" },
    },
  }
end

M.draw = draw
if rex and rex.block_type then M.declare() end

return M
