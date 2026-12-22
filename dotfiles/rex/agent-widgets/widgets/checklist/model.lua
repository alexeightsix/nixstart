-- Checklist model: pure functions over a state table, with no Rex calls, so
-- they can be unit-tested anywhere Lua 5.1 runs (see tests/model_test.lua).
--
-- state = { title, statuses = { "todo", ... }, filter = nil | status,
--           items = { { id, text, status, done } }, cursor, next_id }
--
-- Every item has a status from state.statuses. `done` is derived and kept in
-- sync: an item is done when its status is the done status ("done" if the set
-- has it, otherwise the last status). The first status is the open one, which
-- new and unchecked items get. `cursor` indexes the visible (filtered) items.

local M = {}

M.DEFAULT_STATUSES = { "todo", "doing", "blocked", "done" }

local function trim(s)
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function copy(list)
  local out = {}
  for i, v in ipairs(list) do out[i] = v end
  return out
end

local function has(list, v)
  for _, x in ipairs(list) do
    if x == v then return true end
  end
  return false
end

function M.done_status(state)
  if has(state.statuses, "done") then return "done" end
  return state.statuses[#state.statuses]
end

function M.open_status(state)
  return state.statuses[1]
end

-- Check a status list: at least two unique, non-empty names.
local function check_statuses(list)
  if type(list) ~= "table" then return nil, "statuses must be a list of names" end
  local out, seen = {}, {}
  for _, v in ipairs(list) do
    local s = trim(v)
    if s == "" then return nil, "a status needs a non-empty name" end
    if seen[s] then return nil, "status " .. string.format("%q", s) .. " is listed twice" end
    seen[s] = true
    out[#out + 1] = s
  end
  if #out < 2 then return nil, "give at least two statuses" end
  return out
end

local function valid_status(state, s)
  s = trim(s)
  if has(state.statuses, s) then return s end
  return nil, "unknown status " .. string.format("%q", s) .. "; use one of: " .. table.concat(state.statuses, ", ")
end

local function set_item_status(state, it, s)
  it.status = s
  it.done = s == M.done_status(state)
end

-- Normalize one item given as a string or a table into { id, text, status, done }.
local function new_item(state, v, default_status)
  local text, status
  if type(v) == "table" then
    text = v.text
    if v.status ~= nil then
      local s, err = valid_status(state, v.status)
      if not s then return nil, err end
      status = s
    elseif v.done == true then
      status = M.done_status(state)
    end
  else
    text = v
  end
  text = trim(text or "")
  if text == "" then return nil, "an item needs non-empty text" end
  state.next_id = (state.next_id or 1)
  local item = { id = state.next_id, text = text }
  set_item_status(state, item, status or default_status or M.open_status(state))
  state.next_id = state.next_id + 1
  return item
end

function M.init(state, opts)
  opts = opts or {}
  state.title = opts.title or state.title or "Checklist"
  local statuses = opts.statuses and check_statuses(opts.statuses)
  state.statuses = statuses or copy(state.statuses or M.DEFAULT_STATUSES)
  state.filter = nil
  state.items = {}
  state.cursor = 1
  state.next_id = 1
  for _, v in ipairs(opts.items or {}) do
    local item = new_item(state, v)
    if item then state.items[#state.items + 1] = item end
  end
  return state
end

-- Bring state saved by an older version (items with only `done`) up to date.
function M.upgrade(state)
  if type(state.statuses) ~= "table" or #state.statuses < 2 then
    state.statuses = copy(M.DEFAULT_STATUSES)
  end
  if state.filter ~= nil and not has(state.statuses, state.filter) then state.filter = nil end
  for _, it in ipairs(state.items or {}) do
    if not has(state.statuses, it.status) then
      set_item_status(state, it, it.done and M.done_status(state) or M.open_status(state))
    else
      set_item_status(state, it, it.status)
    end
  end
  return state
end

function M.counts(state)
  local done = 0
  for _, it in ipairs(state.items) do
    if it.done then done = done + 1 end
  end
  return done, #state.items
end

-- Number of items in each status, as { [status] = n } with every status present.
function M.status_counts(state)
  local c = {}
  for _, s in ipairs(state.statuses) do c[s] = 0 end
  for _, it in ipairs(state.items) do c[it.status] = (c[it.status] or 0) + 1 end
  return c
end

-- The items the filter lets through, as a list of indexes into state.items.
function M.visible(state)
  local out = {}
  for i, it in ipairs(state.items) do
    if state.filter == nil or it.status == state.filter then out[#out + 1] = i end
  end
  return out
end

-- Find an item by args.id, args.index (1-based) or args.text (exact, then
-- case-insensitive prefix). Returns index, item or nil, error.
function M.find(state, args)
  args = args or {}
  if args.id ~= nil then
    for i, it in ipairs(state.items) do
      if it.id == tonumber(args.id) then return i, it end
    end
    return nil, "no item with id " .. tostring(args.id)
  end
  if args.index ~= nil then
    local i = tonumber(args.index)
    if i and state.items[i] then return i, state.items[i] end
    return nil, "no item at index " .. tostring(args.index)
  end
  if args.text ~= nil then
    local want = trim(args.text)
    for i, it in ipairs(state.items) do
      if it.text == want then return i, it end
    end
    local lw = want:lower()
    local hit
    for i, it in ipairs(state.items) do
      if it.text:lower():sub(1, #lw) == lw then
        if hit then return nil, "more than one item starts with " .. string.format("%q", want) end
        hit = i
      end
    end
    if hit then return hit, state.items[hit] end
    return nil, "no item matches " .. string.format("%q", want)
  end
  return nil, "name the item with id, index or text"
end

-- Keep the cursor on a visible item.
local function clamp_cursor(state)
  local n = #M.visible(state)
  if n == 0 then state.cursor = 1 return end
  if (state.cursor or 1) < 1 then state.cursor = 1 end
  if state.cursor > n then state.cursor = n end
end

-- The item under the cursor: index into state.items, item; or nil.
function M.at_cursor(state)
  local vis = M.visible(state)
  local i = vis[state.cursor or 1]
  if i then return i, state.items[i] end
  return nil
end

function M.add(state, args)
  local list = args.items or { args.text and { text = args.text, done = args.done, status = args.status } or nil }
  if #list == 0 then return nil, "add needs text or items" end
  local added = {}
  local at = tonumber(args.index)
  for _, v in ipairs(list) do
    local item, err = new_item(state, v, args.default_status)
    if not item then return nil, err end
    if at and at >= 1 and at <= #state.items + 1 then
      table.insert(state.items, at, item)
      at = at + 1
    else
      state.items[#state.items + 1] = item
    end
    added[#added + 1] = item
  end
  return added
end

-- value true: done status; false: open status; nil: flip between the two.
function M.set_done(state, args, value)
  local i, it = M.find(state, args)
  if not i then return nil, it end
  if value == nil then value = not it.done end
  set_item_status(state, it, value and M.done_status(state) or M.open_status(state))
  return it
end

function M.set_status(state, args)
  local i, it = M.find(state, args)
  if not i then return nil, it end
  if args.status == nil then return nil, "set_status needs status" end
  local s, err = valid_status(state, args.status)
  if not s then return nil, err end
  set_item_status(state, it, s)
  return it
end

-- Move an item to the next (step 1) or previous (step -1) status, wrapping.
function M.cycle_status(state, args, step)
  local i, it = M.find(state, args)
  if not i then return nil, it end
  local n, at = #state.statuses, 1
  for k, s in ipairs(state.statuses) do
    if s == it.status then at = k end
  end
  set_item_status(state, it, state.statuses[(at - 1 + (step or 1)) % n + 1])
  return it
end

-- Replace the status set. Items whose status is gone get the open status.
function M.set_statuses(state, args)
  local list, err = check_statuses(args.statuses)
  if not list then return nil, err end
  state.statuses = list
  if state.filter ~= nil and not has(list, state.filter) then state.filter = nil end
  for _, it in ipairs(state.items) do
    set_item_status(state, it, has(list, it.status) and it.status or M.open_status(state))
  end
  clamp_cursor(state)
  return copy(list)
end

-- Show only items with args.status; nil, "" or "all" shows every item.
function M.set_filter(state, args)
  local want = args and args.status
  if want == nil or trim(want) == "" or trim(want) == "all" then
    state.filter = nil
  else
    local s, err = valid_status(state, want)
    if not s then return nil, err end
    state.filter = s
  end
  state.cursor = 1
  return { filter = state.filter or "all" }
end

-- all → first status → … → last status → all.
function M.cycle_filter(state)
  local next_filter
  if state.filter == nil then
    next_filter = state.statuses[1]
  else
    for k, s in ipairs(state.statuses) do
      if s == state.filter then next_filter = state.statuses[k + 1] end
    end
  end
  state.filter = next_filter
  state.cursor = 1
  return state.filter
end

function M.edit(state, args)
  local i, it = M.find(state, args)
  if not i then return nil, it end
  local text = trim(args.new_text or "")
  if text == "" then return nil, "edit needs new_text" end
  it.text = text
  return it
end

function M.remove(state, args)
  local i, it = M.find(state, args)
  if not i then return nil, it end
  table.remove(state.items, i)
  clamp_cursor(state)
  return it
end

function M.move(state, args)
  local i, it = M.find(state, args)
  if not i then return nil, it end
  local to = tonumber(args.to)
  if not to then return nil, "move needs to (a 1-based index)" end
  if to < 1 then to = 1 end
  if to > #state.items then to = #state.items end
  table.remove(state.items, i)
  table.insert(state.items, to, it)
  return it, to
end

function M.clear(state, args)
  local kept, removed = {}, 0
  local all = args and args.all == true
  for _, it in ipairs(state.items) do
    if all or it.done then removed = removed + 1 else kept[#kept + 1] = it end
  end
  state.items = kept
  clamp_cursor(state)
  return removed
end

function M.snapshot(state)
  local done, total = M.counts(state)
  local items = {}
  for i, it in ipairs(state.items) do
    items[i] = { id = it.id, index = i, text = it.text, status = it.status, done = it.done }
  end
  return {
    title = state.title, done = done, total = total, items = items,
    statuses = copy(state.statuses), counts = M.status_counts(state),
    filter = state.filter or "all",
  }
end

M.trim = trim
M.clamp_cursor = clamp_cursor

return M
