-- Checklist: a Rex block that shows a list of items you (or an agent) can check off.
--
-- Flavor:  com.agentwidgets.checklist.checklist
-- Options: { title = "string?", items = "array?", statuses = "array?" }
--          items: strings or { text, status, done }; statuses default to todo, doing, blocked, done
-- Methods: get, add, check, uncheck, toggle, set_status, edit, remove, move, set_title,
--          set_items, set_statuses, set_filter, clear_done
-- Events:  changed { done, total }, completed { total }
--
-- See widgets/checklist/README.md (people) and widgets/checklist/AGENTS.md (agents).

-- Load model.lua beside this file, whatever prefix this module was loaded under
-- (widgets.checklist.checklist here, agentwidgets.widgets.checklist.checklist
-- when installed).
local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/checklist"):gsub("/", ".")
local M = require(here .. ".model")
local trim, clamp_cursor = M.trim, M.clamp_cursor


---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local tui = rex and rex.tui
local S = tui and {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  done = tui.style{ dim = true, strikethrough = true },
  check = tui.style{ fg = "green", bold = true },
  box = tui.style{ fg = "cyan" },
  bar = tui.style{ fg = "green" },
  bar_bg = tui.style{ dim = true },
  all_done = tui.style{ fg = "green", bold = true },
  selected = tui.style{ reverse = true },
  filter = tui.style{ fg = "magenta", bold = true },
  tab = tui.style{ dim = true },
} or {}

-- Colors for well-known status names; any other status gets one from PALETTE
-- by its position in the set, so custom sets ("x y z") are colored too.
local KNOWN = {
  todo = "dim", open = "dim", backlog = "dim",
  doing = "yellow", ["in progress"] = "yellow", active = "yellow", wip = "yellow",
  blocked = "red", failed = "red", stuck = "red",
  review = "magenta", waiting = "blue",
  done = "green", passed = "green", shipped = "green",
}
local PALETTE = { "cyan", "yellow", "magenta", "blue", "red", "green" }
local status_styles = {}

local function status_style(state, s)
  if not tui then return function(x) return x end end
  local color = KNOWN[s:lower()]
  if not color then
    for k, name in ipairs(state.statuses) do
      if name == s then color = PALETTE[(k - 1) % #PALETTE + 1] end
    end
  end
  color = color or "cyan"
  if not status_styles[color] then
    status_styles[color] = color == "dim" and tui.style{ dim = true } or tui.style{ fg = color }
  end
  return status_styles[color]
end

local function bar(width, done, total)
  if width < 1 then return "", "" end
  local filled = total > 0 and math.floor(width * done / total + 0.5) or 0
  return string.rep("█", filled), string.rep("░", width - filled)
end

local HEADER = 3 -- rows above the items

-- Returns the list it drew, which knows how far it is scrolled, or nil without items.
function M.draw(state, frame)
  local list
  local done, total = M.counts(state)
  local header, rest = frame:cut_top(HEADER)
  local body, footer = rest:cut_bottom(1)
  local vis = M.visible(state)

  -- Header: title (and the filter) on the left, n/m on the right, progress bar below.
  local summary = total == 0 and "empty" or string.format("%d/%d", done, total)
  if total > 0 and done == total then
    header:print_right(1, S.all_done("✓ all done  " .. summary))
  else
    header:print_right(1, S.dim(summary))
  end
  header:print(1, 1, S.title(state.title))
  local on, off = bar(header.width, done, total)
  header:print(1, 2, S.bar(on), S.bar_bg(off))

  -- Filter bar: every status with its count; the active one in [brackets].
  -- f cycles through them.
  local counts = M.status_counts(state)
  local tabs = { { name = "all", n = total, active = state.filter == nil } }
  for _, st in ipairs(state.statuses) do
    tabs[#tabs + 1] = { name = st, n = counts[st] or 0, active = state.filter == st }
  end
  local parts = {}
  for k, tab in ipairs(tabs) do
    if k > 1 then parts[#parts + 1] = " " end
    local label = tab.name .. " " .. tab.n
    if tab.active then
      parts[#parts + 1] = S.filter("[" .. label .. "]")
    elseif tab.name == "all" then
      parts[#parts + 1] = S.tab(" " .. label .. " ")
    else
      parts[#parts + 1] = status_style(state, tab.name)(" " .. label .. " ")
    end
  end
  header:print(1, 3, (table.unpack or unpack)(parts))

  -- Body: the visible items, or a hint when there are none.
  if total == 0 then
    body:print(2, 2, S.dim("Nothing here yet. Press a to add an item."))
  elseif #vis == 0 then
    body:print(2, 2, S.dim("No items are " .. state.filter .. ". Press f to change the filter."))
  else
    local width = 0
    for _, s in ipairs(state.statuses) do
      if #s > width then width = #s end
    end
    if width > 12 then width = 12 end
    local rows = {}
    for r, i in ipairs(vis) do
      local it = state.items[i]
      local tag = status_style(state, it.status)(it.status:sub(1, width))
      local rank = S.dim(string.format("%" .. #tostring(total) .. "d", i))
      if it.done then
        rows[r] = { S.check("[✓]"), rank, tag, S.done(it.text) }
      else
        rows[r] = { S.box("[ ]"), rank, tag, it.text }
      end
    end
    clamp_cursor(state)
    list = body:list{
      items = rows,
      columns = { 3, #tostring(total), width, "auto" },
      selected = state.cursor,
      selected_style = S.selected,
    }
  end

  footer:hints{
    { key = "space", label = "done" },
    { key = "drag J/K t", label = "prioritize" },
    { key = "s", label = "status" },
    { key = "f", label = "filter" },
    { key = "a", label = "add" },
    { key = "e", label = "edit" },
    { key = "dd", label = "delete" },
    { key = "u", label = "undo" },
    { key = "c", label = "clear" },
  }
  return list
end

---------------------------------------------------------------------------
-- Block type
---------------------------------------------------------------------------

-- What an undo brings back. The filter and the cursor stay as they are.
local function snapshot(state)
  local s = { title = state.title, next_id = state.next_id, statuses = {}, items = {} }
  for i, name in ipairs(state.statuses) do s.statuses[i] = name end
  for i, it in ipairs(state.items) do
    s.items[i] = {}
    for k, v in pairs(it) do s.items[i][k] = v end
  end
  return s
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local HISTORY = 100 -- steps; they end when Rex restarts

local function history(self)
  local h = self.cache.history
  if not h then
    h = { now = snapshot(self.state), undo = {}, redo = {} }
    self.cache.history = h
  end
  return h
end

-- Remember the list as it was before this change, whoever made it: a person or an agent.
local function remember(self)
  local h, now = history(self), snapshot(self.state)
  if same(h.now, now) then return end
  h.undo[#h.undo + 1] = h.now
  if #h.undo > HISTORY then table.remove(h.undo, 1) end
  h.now, h.redo = now, {}
end

-- Tell watchers what changed: always `changed`, and `completed` the moment
-- the last open item is checked.
local function changed(self, was_complete)
  remember(self)
  local done, total = M.counts(self.state)
  self:emit("changed", { done = done, total = total })
  local now_complete = total > 0 and done == total
  if now_complete and not was_complete then
    self:emit("completed", { total = total })
  end
end

local function is_complete(state)
  local done, total = M.counts(state)
  return total > 0 and done == total
end

-- Go one step through the history: from is "undo" or "redo", to is the other one.
local function step(from, to)
  return function(self)
    local h = history(self)
    local target = table.remove(h[from])
    if not target then return end
    local state, was = self.state, is_complete(self.state)
    h[to][#h[to] + 1] = h.now
    h.now = target
    local fresh = snapshot(target)
    state.title, state.next_id = fresh.title, fresh.next_id
    state.statuses, state.items = fresh.statuses, fresh.items
    M.upgrade(state) -- drops a filter whose status is gone
    self.cache.drag = nil
    clamp_cursor(state)
    changed(self, was)
  end
end

-- Wrap a model operation as a method: run it, report changes, raise errors.
local function op(description, args, fn)
  return {
    description = description,
    args = args,
    run = function(self, a)
      local was = is_complete(self.state)
      local result, err = fn(self.state, a or {})
      if result == nil then error(err, 0) end
      changed(self, was)
      return result
    end,
  }
end

local function item_ref(extra)
  local t = { id = "integer?", index = "integer?", text = "string?" }
  for k, v in pairs(extra or {}) do t[k] = v end
  return t
end

local function cursor_args(self)
  local _, it = M.at_cursor(self.state)
  return it and { id = it.id } or nil
end

local function key_op(fn)
  return function(self)
    local a = cursor_args(self)
    if not a then return end
    local was = is_complete(self.state)
    if fn(self, a) ~= nil then changed(self, was) end
  end
end

local function move_cursor(delta)
  return function(self)
    self.state.cursor = (self.state.cursor or 1) + delta
    clamp_cursor(self.state)
  end
end

local remove_selected = key_op(function(self, a) return M.remove(self.state, a) end)

-- dd, as in vim: the second d deletes, if it comes soon and nothing else was pressed.
local function remove_on_second(self)
  local first, a = self.cache.d, cursor_args(self)
  if first and a and first.id == a.id and os.time() - first.at <= 2 then
    self.cache.d = nil
    remove_selected(self)
  else
    self.cache.d = a and { id = a.id, at = os.time() }
  end
end

-- Every other key ends a dd that was begun.
local function ending_dd(keys)
  for name, run in pairs(keys) do
    if name ~= "d" then
      keys[name] = function(self) self.cache.d = nil return run(self) end
    end
  end
  return keys
end

-- Swap the selected item with its visible neighbour, so J/K work while filtered.
local function reorder(delta)
  return key_op(function(self, a)
    local vis = M.visible(self.state)
    local target = vis[self.state.cursor + delta]
    if not target then return nil end
    local _, to = M.move(self.state, { id = a.id, to = target })
    if to then self.state.cursor = self.state.cursor + delta end
    return to
  end)
end

-- The visible row under the mouse. Above or below the items it is the next one that is
-- scrolled out, so a drag past the edge goes on; nil when there are no items.
local function row_at(self, y)
  local list, n = self.cache.list, #M.visible(self.state)
  if not list or n == 0 then return nil end
  local row = list.top + math.max(-1, math.min(y - HEADER - 1, list.height))
  return math.max(1, math.min(row, n)), y > HEADER and row <= n and y - HEADER <= list.height
end

-- Drag an item to give it another place. A click selects it, and on its box checks it.
local function mouse(self, e)
  local state, cache = self.state, self.cache
  cache.d = nil
  if e.kind == "wheel" then
    state.cursor = (state.cursor or 1) + e.dy
    clamp_cursor(state)
  elseif e.kind == "press" and e.button == "left" then
    local row, inside = row_at(self, e.y)
    cache.drag = nil
    if inside then
      state.cursor = row
      cache.drag = { id = state.items[M.visible(state)[row]].id, box = e.x <= 3 }
    end
  elseif e.kind == "move" and cache.drag then
    local row = row_at(self, e.y)
    if row and row ~= state.cursor and M.find(state, { id = cache.drag.id }) then
      M.move(state, { id = cache.drag.id, to = M.visible(state)[row] })
      state.cursor = row
      cache.drag.moved = true
    end
  elseif e.kind == "release" and cache.drag then
    local drag, was = cache.drag, is_complete(state)
    cache.drag = nil
    if drag.box and not drag.moved then M.set_done(state, { id = drag.id }) end
    if drag.box or drag.moved then changed(self, was) end
    clamp_cursor(state)
  end
end

-- Put the cursor on the item with this id, if it is visible.
local function select_id(state, id)
  for r, i in ipairs(M.visible(state)) do
    if state.items[i].id == id then state.cursor = r return end
  end
end

function M.declare()
  rex.block_type{
    name = "com.agentwidgets.checklist.checklist",
    title = "Checklist",
    description = "A checklist that people and agents can add to and check off. Use it for a project or task checklist: the steps of a task you are working through, or things the user must do. Check each item off as it is done.",
    options = { title = "string?", items = "array?", statuses = "array?" },

    create = function(self)
      -- create also runs when a block is restored; keep saved state.
      if type(self.state.items) ~= "table" then
        M.init(self.state, self.options)
      else
        M.upgrade(self.state)
      end
      history(self)
    end,

    draw = function(self, frame)
      self.cache.list = M.draw(self.state, frame)
    end,

    on = { mouse = mouse },

    keys = ending_dd{
      j = move_cursor(1), down = move_cursor(1),
      k = move_cursor(-1), up = move_cursor(-1),
      g = function(self) self.state.cursor = 1 end,
      ["shift+g"] = function(self) self.state.cursor = #M.visible(self.state); clamp_cursor(self.state) end,
      s = key_op(function(self, a) return M.cycle_status(self.state, a, 1) end),
      ["shift+s"] = key_op(function(self, a) return M.cycle_status(self.state, a, -1) end),
      f = function(self) M.cycle_filter(self.state) end,
      space = key_op(function(self, a) return M.set_done(self.state, a) end),
      enter = key_op(function(self, a) return M.set_done(self.state, a) end),
      x = key_op(function(self, a) return M.set_done(self.state, a) end),
      ["shift+j"] = reorder(1),
      ["shift+k"] = reorder(-1),
      ["shift+down"] = reorder(1),
      ["shift+up"] = reorder(-1),
      t = key_op(function(self, a)
        local _, to = M.move(self.state, { id = a.id, to = M.visible(self.state)[1] })
        self.state.cursor = 1
        return to
      end),
      d = remove_on_second,
      u = step("undo", "redo"),
      ["ctrl+r"] = step("redo", "undo"),
      delete = remove_selected, backspace = remove_selected, -- a Mac's delete key is backspace
      c = function(self)
        local was = is_complete(self.state)
        if M.clear(self.state) > 0 then changed(self, was) end
      end,
      a = function(self)
        local text = self:input{ title = "New item" }
        if text and trim(text) ~= "" then
          local was = is_complete(self.state)
          -- After the selected item; while filtered, the new item gets the filter's status.
          local i = M.at_cursor(self.state)
          local at = i and i + 1 or #self.state.items + 1
          local added = M.add(self.state, { text = text, index = at, default_status = self.state.filter })
          if added then
            select_id(self.state, added[1].id)
            changed(self, was)
          end
        end
      end,
      e = function(self)
        local a = cursor_args(self)
        if not a then return end
        local _, it = M.find(self.state, a)
        local text = self:input{ title = "Edit item", value = it.text }
        if text and trim(text) ~= "" then
          M.edit(self.state, { id = a.id, new_text = text })
          changed(self, is_complete(self.state))
        end
      end,
    },

    methods = {
      get = {
        description = "Return the title, statuses, filter, counts (done, total, and per status) and every item with its id, index, text, status and done.",
        run = function(self) return M.snapshot(self.state) end,
      },
      add = op("Add one item (text, optional status) or several (items: strings or {text, status}). index inserts at a 1-based position. Returns the new items with their ids.",
        { text = "string?", status = "string?", done = "boolean?", items = "array?", index = "integer?" },
        function(state, a) return M.add(state, a) end),
      check = op("Mark an item done. Name it with id, index or text (exact or unique prefix).",
        item_ref(), function(state, a) return M.set_done(state, a, true) end),
      uncheck = op("Mark an item not done. Name it with id, index or text.",
        item_ref(), function(state, a) return M.set_done(state, a, false) end),
      toggle = op("Flip an item between done and not done. Name it with id, index or text.",
        item_ref(), function(state, a) return M.set_done(state, a) end),
      set_status = op("Set an item's status to one of the checklist's statuses (get lists them). Name it with id, index or text.",
        item_ref{ status = "string" }, function(state, a) return M.set_status(state, a) end),
      set_statuses = op("Replace the set of statuses (at least two names, in order; the first is the open one, and \"done\", or else the last, counts as done). Items whose status is gone get the first.",
        { statuses = "array" }, function(state, a)
          local list, err = M.set_statuses(state, a)
          if not list then return nil, err end
          return { statuses = list }
        end),
      edit = op("Change an item's text to new_text. Name it with id, index or text.",
        item_ref{ new_text = "string" }, function(state, a) return M.edit(state, a) end),
      remove = op("Delete an item. Name it with id, index or text.",
        item_ref(), function(state, a) return M.remove(state, a) end),
      move = op("Move an item to the 1-based position to. Name it with id, index or text.",
        item_ref{ to = "integer" }, function(state, a)
          local it, to = M.move(state, a)
          if not it then return nil, to end
          return { id = it.id, index = to }
        end),
      set_title = op("Change the checklist's title.",
        { title = "string" }, function(state, a)
          state.title = trim(a.title)
          return { title = state.title }
        end),
      set_items = op("Replace every item (strings or {text, status}). Ids start again from 1. The statuses are kept.",
        { items = "array" }, function(state, a)
          M.init(state, { title = state.title, statuses = state.statuses, items = a.items })
          return M.snapshot(state)
        end),
      set_filter = {
        description = "Show only the items with status in the view (status = \"all\" or omitted shows every item). Changes only what the user sees.",
        args = { status = "string?" },
        run = function(self, a)
          local r, err = M.set_filter(self.state, a or {})
          if not r then error(err, 0) end
          return r
        end,
      },
      clear_done = op("Remove the done items, or every item with all = true. Returns how many were removed.",
        { all = "boolean?" }, function(state, a) return { removed = M.clear(state, a) } end),
    },

    events = {
      changed = { done = "integer", total = "integer" },
      completed = { total = "integer" },
    },
  }
end

if rex and rex.block_type then M.declare() end

return M
