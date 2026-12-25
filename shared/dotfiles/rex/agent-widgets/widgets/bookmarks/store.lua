-- Bookmarks store: one JSON object per line in a file in the home folder.
--
-- The file is global, not per repo: bookmarks point into any session, so they
-- live beside the user's other state, at
--   $AGENTWIDGETS_BOOKMARKS, or
--   $XDG_STATE_HOME/agentwidgets/bookmarks.jsonl, or
--   ~/.local/state/agentwidgets/bookmarks.jsonl
-- The key binding, the CLI helper and every open pane write to it, so every
-- write takes a lock (<file>.lock). New bookmarks are appended. Edits and
-- deletes (S.update) read the file again under the lock, change it by id and
-- write it back through a temporary file and a rename, so they never drop a
-- bookmark someone else just added.
--
-- Runs wherever Rex runs Lua (init.lua, plugins, rex do): it needs io, os,
-- rex.json, rex.exec and rex.sleep.

local here = (... or ""):match("^(.*)%.store$") or (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/bookmarks"):gsub("/", ".")
-- Programs by absolute path: the Rex service's PATH can be bare (scripts/lib/find_program.lua).
local F = require(here:gsub("widgets%.bookmarks$", "") .. "scripts.lib.find_program")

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
    F.exec{ "mkdir", "-p", "-m", "700", dir }
  else
    os.execute("mkdir -p -m 700 '" .. dir:gsub("'", "'\\''") .. "'")
  end
end

-- Every bookmark in the file, in file order (oldest first). Lines that don't
-- parse are kept aside so a rewrite doesn't lose them.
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

-- Every write bumps a generation counter in <file>.gen, under the lock, so a
-- reader notices any change, even an edit that keeps the file's size.
local function read_gen(path)
  local f = io.open(path .. ".gen", "r")
  if not f then return 0 end
  local n = tonumber(f:read("*l") or "") or 0
  f:close()
  return n
end

local function bump_gen(path)
  local n = read_gen(path) + 1 -- read before "w" empties the file
  local f = io.open(path .. ".gen", "w")
  if f then f:write(tostring(n), "\n") f:close() end
end

-- What a reader compares to notice a change: the generation and the size
-- (the size catches a writer that doesn't use this store).
function S.signature(path)
  path = path or S.path()
  local f = io.open(path, "r")
  if not f then return "none:" .. read_gen(path) end
  local size = f:seek("end")
  f:close()
  return tostring(read_gen(path)) .. ":" .. tostring(size)
end

-- A lock around every write: a folder, since making one is atomic. A lock
-- older than LOCK_STALE seconds is from a writer that died, and is broken.
local LOCK_STALE, LOCK_WAIT = 10, 5

-- How long ago a lock was taken: its "at" file, or else the folder's own time
-- (a writer between its mkdir and writing "at", or one that died there).
local function lock_age(dir)
  local f = io.open(dir .. "/at", "r")
  local at = f and tonumber(f:read("*l") or "") or nil
  if f then f:close() end
  if not at then
    local st = F.exec{ "stat", "-c", "%Y", dir }
    at = type(st) == "table" and st.code == 0 and tonumber((st.stdout or ""):match("%d+")) or nil
  end
  return at and os.time() - at or nil
end

-- Break a stale lock. Two writers can both see it stale; removing it in
-- place could then remove the fresh lock the other just took. So move it
-- aside first (a rename is atomic: only one writer gets it), then check the
-- moved lock again. If it is fresh after all, put it back.
function S._break_stale(dir)
  local moved = dir .. ".stale." .. tostring(os.time()) .. "." .. tostring(math.random(0, 0xffffff))
  if not os.rename(dir, moved) then return false end
  local age = lock_age(moved)
  if age == nil or age > LOCK_STALE then
    F.exec{ "rm", "-rf", moved }
    return true
  end
  if not os.rename(moved, dir) then F.exec{ "rm", "-rf", moved } end
  return false
end

local function lock(path)
  local dir = path .. ".lock"
  local deadline = os.time() + LOCK_WAIT
  while true do
    local r = F.exec{ "mkdir", dir }
    if type(r) == "table" and r.code == 0 then
      local f = io.open(dir .. "/at", "w")
      if f then f:write(tostring(os.time())) f:close() end
      return dir
    end
    local age = lock_age(dir)
    if age and age > LOCK_STALE then
      S._break_stale(dir)
    elseif os.time() > deadline then
      return nil, "the bookmarks file is locked by another writer (" .. dir .. ")"
    else
      rex.sleep(0.05)
    end
  end
end

local function unlock(dir) F.exec{ "rm", "-rf", dir } end

-- Write the whole file through a temporary file and a rename. Returns true,
-- or nil and an error, and leaves the file as it was on failure. It never
-- raises: S.update must release its lock whatever happens. (pcall is fine
-- here: nothing in it calls the Rex API.)
local function write_all(list, bad, path)
  local tmp = path .. ".tmp" .. tostring(os.time()) .. tostring(math.random(0, 0xffff))
  local f, err = io.open(tmp, "w")
  if not f then return nil, "can't write " .. tmp .. ": " .. tostring(err) end
  local ok, werr = pcall(function()
    for _, line in ipairs(bad or {}) do assert(f:write(line, "\n")) end
    for _, bm in ipairs(list) do assert(f:write(rex.json.encode(bm), "\n")) end
  end)
  f:close()
  if ok then ok, werr = os.rename(tmp, path) end
  if not ok then
    os.remove(tmp)
    return nil, "can't write " .. path .. ": " .. tostring(werr)
  end
  return true
end

function S.append(bm, path)
  path = path or S.path()
  mkdir_p(dir_of(path))
  local l, err = lock(path)
  if not l then error(err, 0) end
  local f = io.open(path, "a")
  if f then
    f:write(rex.json.encode(bm), "\n")
    f:close()
    bump_gen(path)
  end
  unlock(l)
  if not f then error("can't write " .. path, 0) end
  return bm
end

-- Change the file safely: take the lock, read the file from disk (so
-- bookmarks other writers appended are kept), call fn(list) with the
-- bookmarks in file order, oldest first, and write the list back if fn
-- returns a result. fn changes the list in place and returns result or nil,
-- err; it must not raise, or the lock stays until it goes stale.
function S.update(fn, path)
  path = path or S.path()
  mkdir_p(dir_of(path))
  local l, err = lock(path)
  if not l then return nil, err end
  local list, bad = S.load(path)
  local result, ferr = fn(list)
  if result ~= nil then
    local ok, werr = write_all(list, bad, path)
    if not ok then
      unlock(l)
      return nil, werr
    end
    bump_gen(path)
  end
  unlock(l)
  return result, ferr
end

-- The ids of the last `list` result, in order, so "#N" means the same thing
-- to the next call, from the pane's methods or scripts/bookmark.sh.
local function last_list_path(path)
  return path .. ".last-list"
end

function S.save_last_list(ids, path)
  path = path or S.path()
  local f = io.open(last_list_path(path), "w")
  if f then f:write(rex.json.encode(ids)) f:close() end
end

function S.last_list(path)
  local f = io.open(last_list_path(path or S.path()), "r")
  if not f then return {} end
  local ok, ids = pcall(rex.json.decode, f:read("*a"))
  f:close()
  return ok and type(ids) == "table" and ids or {}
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
