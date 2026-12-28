-- Your own Lua, run after something happened to an orb. watch.lua loads this and calls the
-- function that it returns with the orbs, after each look at them.
--
-- The hooks are in orbs-hooks.lua, in Rex's configuration folder. Without that file nothing
-- happens. A hook comes after the event: it can't stop or change a step.
--
-- The events come from the daemon (GET /v1/events), which tells each once, whoever caused it.
-- Each look asks for those after the last one that was handled, in the form that ends the
-- answer (follow=false): Rex's Lua is not known to read the output of a command while it runs.
local events = {
  "creating", "ready", "failed", "login", "started", "stopped", "renamed", "updated",
  "destroyed", "marked", "kept", "priority", "attached", "joined", "left", "shared", "busy", "free", "any",
}
local seconds = 20 -- that a hook may take

local config = os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config"
local path = config .. "/rex/orbs-hooks.lua"

local function has(list, wanted)
  for _, item in ipairs(list) do
    if item == wanted then return true end
  end
  return false
end

return function(orbs, warn)
  local hooks = {} -- the functions of each event, in the order of the file
  local source -- the text of the file at the last look, also when it had an error
  local last -- the id of the last event that was handled. nil: not known, as before the file was read

  local methods = {}
  -- Runs a command in the orb, and returns what rex.exec does.
  function methods:run(...) return rex.exec({ orbs, "exec", self.name, ... }) end
  -- Gives the agent in the orb a task, and doesn't wait for it. Claude Code has to be
  -- installed there, and logged in.
  function methods:tell(task)
    return rex.exec.start(
      { orbs, "exec", self.name, "claude", "-p", task },
      { detach = true, stdout = false, stderr = false }
    )
  end

  -- Lua can't be stopped from outside, but what a hook waits for can: the commands and
  -- sleeps of a hook end when its time is over.
  local function protected(fn, ...)
    local deadline = os.time() + seconds
    local exec, sleep = rex.exec, rex.sleep
    local function left()
      if os.time() >= deadline then error("it took more than " .. seconds .. " seconds", 0) end
      return deadline - os.time()
    end
    rex.exec = setmetatable({}, {
      __index = exec,
      __call = function(_, argv, options)
        options = options or {}
        options.timeout = math.min(options.timeout or left(), left())
        return exec(argv, options)
      end,
    })
    rex.sleep = function(time) return sleep(math.min(time, left())) end
    local ok, err = pcall(fn, ...)
    rex.exec, rex.sleep = exec, sleep
    return ok, err
  end

  local function tell(event, orb, ...)
    setmetatable(orb, { __index = methods })
    for _, hook in ipairs(hooks[event] or {}) do
      local ok, err = protected(hook, orb, ...)
      if not ok then warn("hook " .. event .. " of " .. (orb.name or "the pool"), err) end
    end
    for _, hook in ipairs(hooks.any or {}) do
      local ok, err = protected(hook, event, orb, ...)
      if not ok then warn("hook any (" .. event .. ") of " .. (orb.name or "the pool"), err) end
    end
  end

  -- The hooks that a file asks for, or nil and what is wrong with it.
  local function compile(text)
    local found = {}
    local api = {}
    -- Rex's error level 2 doesn't say the line of the file, so this does.
    local function mistake(text) error("orbs-hooks.lua:" .. debug.getinfo(3, "l").currentline .. ": " .. text, 0) end
    function api.on(event, hook)
      if not has(events, event) then
        mistake("there is no event " .. tostring(event) .. ". The events are " .. table.concat(events, ", ") .. ".")
      end
      if type(hook) ~= "function" then mistake("orbs.on(" .. event .. ", FUNCTION) needs a function.") end
      found[event] = found[event] or {}
      table.insert(found[event], hook)
    end
    local chunk, err = loadstring(text, "orbs-hooks.lua")
    if not chunk then return nil, err end
    local ok
    ok, err = protected(chunk, api)
    if not ok then return nil, err end
    return found
  end

  -- Reads the file again when it changed. Hooks that are not valid leave the old ones.
  local function reload()
    local file = io.open(path)
    local text = file and file:read("*a")
    if file then file:close() end
    if text == source then return end
    source = text
    if not text then
      hooks, last = {}, nil
      return
    end
    local found, err = compile(text)
    if not found then return warn("hooks file", err) end
    hooks = found
  end

  -- The events after the one with this id, oldest first, or the newest one if there is no id.
  -- nil when they couldn't be asked for.
  local function read_events(after)
    local query = after and ("after=" .. after .. "&follow=false") or "follow=false&limit=1"
    local r = rex.exec({ orbs, "api", "GET", "/v1/events?" .. query }, { timeout = 25 })
    if not (r and r.ok) then return end
    local found = {}
    for line in r.stdout:gmatch("[^\n]+") do
      local ok, e = pcall(rex.json.decode, line)
      if not ok or type(e) ~= "table" then break end -- cut off: the rest comes at the next look
      table.insert(found, e)
    end
    return found
  end

  -- What a hook gets after the orb: the reason, the old name, the priority, the time of a mark,
  -- or what the event says of the pool.
  local function extra_of(e)
    local data = e.data or {}
    if e.type == "failed" then return data.error
    elseif e.type == "renamed" then return data.from
    elseif e.type == "priority" then return data.priority
    elseif e.type == "marked" then return data["in"]
    elseif not e.name then return data end
  end

  return function()
    reload()
    if next(hooks) == nil then
      last = nil
      return
    end
    local found = read_events(last)
    if not found then return end
    if not last then -- what is so already is not an event
      last = found[#found] and found[#found].id or 0
      return
    end
    -- All are new. After a restart of the daemon the ids begin again: then it answers with all
    -- that it has, and their ids are lower than the last one here.
    for _, e in ipairs(found) do
      last = e.id
      tell(e.type, e.orb or { name = e.name }, extra_of(e))
    end
  end
end
