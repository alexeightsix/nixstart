-- Bookmarks store: one JSON object per line in a file in the home folder.
--
-- The file is global, not per repo: bookmarks point into any session, so they
-- live beside the user's other state, at
--   $AGENTWIDGETS_BOOKMARKS, or
--   $XDG_STATE_HOME/agentwidgets/bookmarks.jsonl, or
--   ~/.local/state/agentwidgets/bookmarks.jsonl
-- New bookmarks are appended, so the key binding, the CLI helper and any open
-- widget can add at the same time. Edits and deletes rewrite the file through
-- a temporary file and a rename.
--
-- Runs wherever Rex runs Lua (init.lua, plugins, rex do): it needs io, os and
-- rex.json.

local S = {}

function S.path()
  local p = os.getenv("AGENTWIDGETS_BOOKMARKS")
  if p and p ~= "" then return p end
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then base = (os.getenv("HOME") or "") .. "/.local/state" end
  return base .. "/agentwidgets/bookmarks.jsonl"
end

local function dir_of(path) return path:match("^(.*)/[^/]*$") or "." end

-- The folder is private (0700): bookmarks hold terminal text and agent
-- transcript snippets, and selections.json whatever the user selected,
-- either of which can contain secrets. `-m` applies only to a folder mkdir
-- creates, so an existing one (say $HOME, for a custom path) is left alone.
local function mkdir_p(dir)
  if rex and rex.exec then
    rex.exec{ "mkdir", "-p", "-m", "700", dir }
  else
    os.execute("mkdir -p -m 700 '" .. dir:gsub("'", "'\\''") .. "'")
  end
end

-- Every bookmark in the file, in file order. Lines that don't parse are kept
-- aside so a rewrite doesn't lose them.
function S.load(path)
  path = path or S.path()
  local f = io.open(path, "r")
  if not f then return {}, {} end
  local list, bad = {}, {}
  for line in f:lines() do
    if line:find("%S") then
      local ok, bm = pcall(rex.json.decode, line)
      if ok and type(bm) == "table" and bm.id then list[#list + 1] = bm else bad[#bad + 1] = line end
    end
  end
  f:close()
  return list, bad
end

-- A cheap signature of the file, to notice when someone else changed it.
function S.signature(path)
  path = path or S.path()
  local f = io.open(path, "r")
  if not f then return "none" end
  local size = f:seek("end")
  local tail = ""
  if size and size > 0 then
    f:seek("set", math.max(0, size - 64))
    tail = f:read("*a") or ""
  end
  f:close()
  return tostring(size) .. ":" .. tail
end

function S.append(bm, path)
  path = path or S.path()
  mkdir_p(dir_of(path))
  local f = assert(io.open(path, "a"))
  f:write(rex.json.encode(bm), "\n")
  f:close()
  return bm
end

function S.save(list, path, bad)
  path = path or S.path()
  mkdir_p(dir_of(path))
  local tmp = path .. ".tmp" .. tostring(os.time())
  local f = assert(io.open(tmp, "w"))
  for _, line in ipairs(bad or {}) do f:write(line, "\n") end
  -- Oldest first, the order append() leaves.
  for i = #list, 1, -1 do f:write(rex.json.encode(list[i]), "\n") end
  f:close()
  assert(os.rename(tmp, path))
end

-- The last text the user selected in each terminal. The plugin records it
-- (rex.on works only in plugins in this Rex) and the bookmark key reads it
-- (only init.lua can bind keys). It lives in the runtime folder, which is
-- private to the user and cleared at logout, since it holds whatever was
-- selected.
function S.selections_path()
  local p = os.getenv("AGENTWIDGETS_SELECTIONS")
  if p and p ~= "" then return p end
  local run = os.getenv("XDG_RUNTIME_DIR")
  if run and run ~= "" then return run .. "/agentwidgets/selections.json" end
  return dir_of(S.path()) .. "/selections.json"
end

local function read_selections(path)
  local f = io.open(path, "r")
  if not f then return {} end
  local ok, t = pcall(rex.json.decode, f:read("*a"))
  f:close()
  return ok and type(t) == "table" and t or {}
end

-- Remember text selected in block_id at time now, keeping the 50 newest.
function S.save_selection(block_id, text, now, path)
  path = path or S.selections_path()
  local all = read_selections(path)
  all[block_id] = { text = text, at = now }
  local keys = {}
  for k in pairs(all) do keys[#keys + 1] = k end
  if #keys > 50 then
    table.sort(keys, function(a, b) return (all[a].at or 0) > (all[b].at or 0) end)
    for i = 51, #keys do all[keys[i]] = nil end
  end
  mkdir_p(dir_of(path))
  local tmp = path .. ".tmp"
  local f = assert(io.open(tmp, "w"))
  f:write(rex.json.encode(all))
  f:close()
  assert(os.rename(tmp, path))
end

-- The text selected in block_id within ttl seconds of now, or nil.
function S.last_selection(block_id, now, ttl, path)
  local s = read_selections(path or S.selections_path())[block_id]
  if s and s.text and s.text ~= "" and now - (s.at or 0) <= (ttl or 600) then return s.text end
end

function S.forget_selection(block_id, path)
  path = path or S.selections_path()
  local all = read_selections(path)
  if all[block_id] then
    all[block_id] = nil
    local f = io.open(path, "w")
    if f then f:write(rex.json.encode(all)) f:close() end
  end
end

return S
