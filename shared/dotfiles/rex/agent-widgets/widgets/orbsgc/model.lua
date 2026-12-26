-- Orbs GC board: the pure logic. No rex calls, so it is unit-tested on its own.
--
-- State (saved with the block as JSON):
--   title, poll (seconds), cursor (1-based row), orbs = { { name, state, priority, gc_left,
--   uptime } ... } sorted by sort_orbs, fetched_at (os.time of the last good poll, or nil),
--   error (text, or nil), signature (what changed since the last event).

local M = {}

M.FLAVOR = "com.agentwidgets.orbsgc.orbsgc"
M.DEFAULT_POLL = 5
M.SOON = 60       -- seconds: a mark this close to its end is "soon"
M.CLOSE = 600     -- seconds: and this close is "close"

local function trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
M.trim = trim

-- "orb-x" for "x"; names always carry the prefix.
function M.full_name(name)
  name = trim(name or "")
  if name == "" then return nil end
  return name:sub(1, 4) == "orb-" and name or ("orb-" .. name)
end

-- Seconds as a short countdown: 45s, 12m, 1h05m. 0 or less is "now".
function M.format_left(seconds)
  if seconds == nil then return "-" end
  if seconds <= 0 then return "now" end
  if seconds < 90 then return string.format("%ds", seconds) end
  if seconds < 3600 then return string.format("%dm", math.floor(seconds / 60 + 0.5)) end
  local h = math.floor(seconds / 3600)
  local m = math.floor((seconds % 3600) / 60)
  return string.format("%dh%02dm", h, m)
end

-- How long an orb has left at time `now`, counting down from the last poll.
-- nil when it is not marked.
function M.left(state, o, now)
  if not o.gc_left or o.gc_left <= 0 then return nil end
  local gone = (now and state.fetched_at) and math.max(0, now - state.fetched_at) or 0
  return math.max(0, o.gc_left - gone)
end

-- "soon" (about to go), "close", "later" (marked) or "kept" (not marked).
function M.urgency(state, o, now)
  local left = M.left(state, o, now)
  if left == nil then return "kept" end
  if left <= M.SOON then return "soon" end
  if left <= M.CLOSE then return "close" end
  return "later"
end

-- Marked orbs first, the nearest deadline at the top; then the others by name.
function M.sort_orbs(list)
  table.sort(list, function(a, b)
    local am, bm = (a.gc_left or 0) > 0, (b.gc_left or 0) > 0
    if am ~= bm then return am end
    if am and a.gc_left ~= b.gc_left then return a.gc_left < b.gc_left end
    return a.name < b.name
  end)
  return list
end

function M.init(state, options)
  options = options or {}
  state.title = trim(options.title or "") ~= "" and trim(options.title) or "Orbs GC"
  state.poll = tonumber(options.poll) and math.max(1, tonumber(options.poll)) or M.DEFAULT_POLL
  state.orbs = {}
  state.cursor = 1
  state.error = nil
  state.fetched_at = nil
  state.signature = ""
  return state
end

function M.clamp_cursor(state)
  local n = #state.orbs
  if state.cursor < 1 then state.cursor = 1 end
  if state.cursor > n then state.cursor = math.max(1, n) end
end

-- What the API answered for GET /v1/orbs (a decoded array) becomes the list.
-- The cursor stays on the same orb when it is still there. Returns true if the
-- list differs from before (for the `changed` event).
function M.set_orbs(state, answer, now)
  if type(answer) ~= "table" then return nil, "the orbs API did not answer with a list" end
  local selected = state.orbs[state.cursor] and state.orbs[state.cursor].name
  local list = {}
  for _, o in ipairs(answer) do
    if type(o) == "table" and type(o.name) == "string" then
      list[#list + 1] = {
        name = o.name,
        state = tostring(o.state or "?"),
        priority = tostring(o.priority or "normal"),
        gc_left = tonumber(o.gc_left) or 0,
        uptime = tonumber(o.uptime) or 0,
      }
    end
  end
  M.sort_orbs(list)
  state.orbs = list
  state.fetched_at = now
  state.error = nil
  for i, o in ipairs(list) do
    if o.name == selected then state.cursor = i end
  end
  M.clamp_cursor(state)
  local sig = M.signature(state)
  local changed = sig ~= state.signature
  state.signature = sig
  return changed
end

-- Only what a watcher cares about: which orbs, their state, whether marked.
function M.signature(state)
  local parts = {}
  for _, o in ipairs(state.orbs) do
    parts[#parts + 1] = o.name .. ":" .. o.state .. ":" .. ((o.gc_left or 0) > 0 and "m" or "k")
  end
  return table.concat(parts, ",")
end

function M.set_error(state, message)
  state.error = trim(message or "unknown error")
  if state.error == "" then state.error = "unknown error" end
end

function M.counts(state)
  local c = { total = #state.orbs, marked = 0, kept = 0, running = 0, stopped = 0, other = 0 }
  for _, o in ipairs(state.orbs) do
    if (o.gc_left or 0) > 0 then c.marked = c.marked + 1 else c.kept = c.kept + 1 end
    if o.state == "running" then c.running = c.running + 1
    elseif o.state == "stopped" then c.stopped = c.stopped + 1
    else c.other = c.other + 1 end
  end
  return c
end

-- The orb a call names: by name (with or without "orb-", or a unique prefix) or by 1-based index.
function M.find(state, ref)
  ref = ref or {}
  if ref.index then
    local o = state.orbs[ref.index]
    if not o then return nil, string.format("there is no orb at index %s (1 to %d)", tostring(ref.index), #state.orbs) end
    return o, ref.index
  end
  local want = M.full_name(ref.name)
  if not want then return nil, "say which orb: name or index" end
  local hit, at, many
  for i, o in ipairs(state.orbs) do
    if o.name == want then return o, i end
    if o.name:sub(1, #want) == want then
      if hit then many = true end
      hit, at = o, i
    end
  end
  if many then return nil, string.format("%q matches more than one orb", ref.name) end
  if hit then return hit, at end
  return nil, string.format("no orb is called %q", ref.name)
end

-- The orb under the cursor, or nil.
function M.at_cursor(state)
  return state.orbs[state.cursor]
end

-- What `get` answers.
function M.snapshot(state, now)
  local orbs = {}
  for i, o in ipairs(state.orbs) do
    local left = M.left(state, o, now)
    orbs[i] = {
      index = i, name = o.name, state = o.state, priority = o.priority,
      marked = left ~= nil, gc_left = left or 0, urgency = M.urgency(state, o, now),
    }
  end
  return {
    title = state.title,
    poll = state.poll,
    error = state.error,
    fetched_at = state.fetched_at,
    counts = M.counts(state),
    orbs = orbs,
  }
end

-- The arguments of `orbs api` for the two actions.
function M.keep_argv(name) return { "api", "DELETE", "/v1/orbs/" .. name .. "/gc" } end

function M.mark_argv(name, length)
  local body = (length and trim(length) ~= "") and ('{"in":"' .. trim(length) .. '"}') or "{}"
  return { "api", "POST", "/v1/orbs/" .. name .. "/gc", body }
end

-- A duration like 30m, 2h, 90s or 1h30m; nil when it is not one.
function M.valid_duration(text)
  text = trim(text or "")
  if text == "" then return true end -- left out: the daemon's default
  local rest = text
  while rest ~= "" do
    local part = rest:match("^%d+%.?%d*[hms]")
    if not part then return false end
    rest = rest:sub(#part + 1)
  end
  return true
end

return M
