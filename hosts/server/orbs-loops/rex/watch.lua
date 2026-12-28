-- Keeps a tab in Rex for every orb: rex do watch.lua --all, always on.
-- A closed tab does not end its orb: the orb gets a tab in the session "Deletes in 30 days", and
-- is stopped and marked to be destroyed in 30 days. When 7 days and then 1 day are left, its tab
-- moves to the session for that. Dragging a tab from any of them back to Orbs takes the mark
-- away and starts the orb: it is active again. Closing a tab there destroys the orb at once. Renaming a tab renames its orb, and the other way round.
-- This is the only thing that opens the tabs, and it does one thing at a time, so there
-- is never a second one. Run it once.
-- A new tab that someone opens in the session, with + or a key, becomes a new orb. When a
-- session with other tabs in it gets the name, those move to a session with the old name.
-- The session always has a tab Dashboard (once Resources) too: what the orbs of this machine use. The same
-- numbers, from the same API, go to each orb's own tab, where Rex shows them on hover.
-- It also runs the hooks in orbs-hooks.lua, see hooks.lua.
local orbs = "@orbs@"
local session = "Orbs" -- also in orbs.lua and open
-- The sessions of the orbs whose tab was closed, by how long they have left. A tab moves from
-- one to the next as its time runs down.
local buckets = { "Deletes in 30 days", "Deletes in 7 days", "Deletes in 1 day" }
local is_bucket = {}
for _, label in ipairs(buckets) do is_bucket[label] = true end
local function bucket(seconds)
  seconds = seconds or 0
  if seconds > 0 and seconds <= 86400 then return buckets[3] end
  if seconds > 0 and seconds <= 7 * 86400 then return buckets[2] end
  return buckets[1]
end
local gc_in = "720h" -- 30 days
local every = 2 -- seconds

local here = debug.getinfo(1, "S").source:match("^@?(.-)[^/]*$")
if here:sub(1, 1) ~= "/" then here = os.getenv("PWD") .. "/" .. here end

-- ---- Projects (projects.lua): each project is a session, and "Orbs" is where orbs are made. A tab
-- that moves there is still the orb's tab, so look() finds it in those sessions too: without that,
-- a moved tab would look like a closed one, and the orb would be stopped and marked.
local P = dofile(here .. "projects.lua")
local home = os.getenv("HOME")
local projects_path = home .. "/.local/state/orbs/rex-projects.json"
local claim_dirs = { home .. "/.local/state/orbs/rex-project-claims", home .. "/.cache/orbs/projects/claims" }
local publish_path = home .. "/.cache/orbs/projects/list.json"
local config_home = os.getenv("XDG_CONFIG_HOME") or home .. "/.config"
-- ~/.config/rex/orbs-no-projects: no new claims, defaults or moves (tabs in projects still count as
-- tabs). orbs-projects-restore: every tab goes back to "Orbs", and goes again when that file is gone.
local function flag(name)
  local f = io.open(config_home .. "/rex/" .. name)
  if f then f:close() return true end
  return false
end
local function plog(what, err) rex.log("warn", what .. ": " .. tostring(err)) end
local reg, reg_dirty, reg_published
local function write_atomic(file, text)
  rex.exec{ "mkdir", "-p", (file:gsub("/[^/]*$", "")) }
  local tmp = file .. ".tmp"
  local out = io.open(tmp, "w")
  if not out then return false end
  out:write(text)
  out:close()
  return os.rename(tmp, file)
end
local function save_projects()
  if reg and reg_dirty and write_atomic(projects_path, rex.json.encode(reg)) then reg_dirty = false end
end
-- The registry; at the very first look the orbs that exist have no project, and keep none until
-- someone says so (the baseline). Answers nil when this is switched off.
local function load_projects(found)
  if flag("orbs-no-projects") and not reg then return nil end
  if reg then return reg end
  local f = io.open(projects_path)
  if f then
    local ok, data = pcall(rex.json.decode, f:read("*a"))
    f:close()
    reg = P.normalize(ok and data or nil, os.time())
  else
    reg = P.new(os.time())
    local all = {}
    for _, o in ipairs(found) do if o.id ~= "" then all[#all + 1] = o.id end end
    P.set_baseline(reg, all)
    reg_dirty = true
    save_projects()
  end
  return reg
end

-- Claims: files that say which project an orb is in (projects.lua). Read and removed here, and
-- only here, so the registry has one writer.
local function intake_claims(found)
  local by_name = {}
  for _, o in ipairs(found) do by_name[o.name] = o.id end
  for _, dir in ipairs(claim_dirs) do
    local r = rex.exec({ "find", dir, "-maxdepth", "1", "-type", "f", "-name", "orb-*.json" }, { timeout = 5 })
    for file in ((r and r.ok and r.stdout) or ""):gmatch("[^\n]+") do
      local f = io.open(file)
      local text = f and f:read(1024) or ""
      if f then f:close() end
      local orb, want = P.parse_claim(text, rex.json.decode, file:match("[^/]*$"))
      if orb then
        local project, why = P.claim(reg, by_name[orb], want, "claim")
        if project then reg_dirty = true else plog("claim " .. orb, why) end
      else
        plog("claim " .. file:match("[^/]*$"), want)
      end
      os.remove(file)
    end
  end
end

-- What the orbs may read: the projects, and which orb is in which (by name).
local function publish_projects(found)
  local name_of = {}
  for _, o in ipairs(found) do name_of[o.id] = o.name end
  local text = rex.json.encode(P.public(reg, name_of))
  if text ~= reg_published and write_atomic(publish_path, text) then reg_published = text end
end

-- The orbs' names at the last look, by ID, kept so that a rename is noticed even if this
-- wasn't running at the time.
local path = os.getenv("HOME") .. "/.local/state/orbs/rex-names.json"
local names = {}
local file = io.open(path)
if file then
  names = rex.json.decode(file:read("*a")) or {}
  file:close()
end

-- The orbs that are inactive, by ID: kept so that a restart doesn't make them active.
local idle_path = os.getenv("HOME") .. "/.local/state/orbs/rex-inactive.json"
local idle = {}
do
  local f = io.open(idle_path)
  if f then
    idle = rex.json.decode(f:read("*a")) or {}
    f:close()
  end
end
local function save_idle()
  local out = io.open(idle_path, "w")
  if out then out:write(rex.json.encode(idle)) out:close() end
end
local had = {} -- orb name -> true while it has had a tab in Orbs
local in_inactive = {} -- orb name -> true once its tab was seen in Inactive
local gone = {} -- orb name -> how many looks in a row its tab in Inactive was missing
local shown_in = {} -- tab block -> the label that Inactive shows

local usable = { running = true, creating = true, updating = true, login = true }
local seen = {} -- when each orb last had a tab

local function log(what, err) rex.log("warn", what .. ": " .. tostring(err)) end

local down
local function list()
  local r, err = rex.exec({ orbs, "api", "GET", "/v1/orbs" }, { timeout = 25 })
  if r and r.ok then
    down = nil
    return rex.json.decode(r.stdout)
  end
  err = err or r.stderr
  if err ~= down then log("orbs api GET /v1/orbs", err) end
  down = err
end

-- A plain shell, a few seconds old. The time is in the ID (UUIDv7), so a pane that is moved
-- here, or that was here before this started, is never taken for a new one.
local tried = {}
local function is_new(b)
  if b.label ~= "shell" or tried[b.block_id] then return false end
  local ms = tonumber((b.block_id:gsub("^block:", ""):gsub("-", ""):sub(1, 12)), 16)
  return ms ~= nil and math.abs(os.time() - ms / 1000) < 10
end

local current -- the session's ID at the last look: another one may get the same name
local labels = {} -- every session's name then
local function find(all)
  local id, renamed -- from what
  for _, s in ipairs(all) do
    if s.label == session and (not id or s.session_id == current) then id = s.session_id end
  end
  renamed = id and labels[id] ~= session and labels[id] or nil
  current, labels = id, {}
  for _, s in ipairs(all) do labels[s.session_id] = s.label end
  return id, renamed
end

-- The session's ID, and its tabs by the orb they are for. The label of the pane says
-- which one that is; the tab's own label is what someone may have changed.
-- Then the tabs that are to become an orb, and what is to move out.
local function look()
  local all = rex.call("session.list")
  if not all then rex.stop(1) end -- the server went away
  local id, renamed = find(all.sessions or {})
  if not id then return nil, {} end
  -- Calls about a session only work once attached to it.
  local a, err = rex.session.attach{ session_id = id }
  if not a then
    if renamed then labels[id] = renamed end -- for the next look
    return nil, nil, err
  end
  local tabs, fresh, others = {}, {}, {}
  for _, w in ipairs(a.view.windows or {}) do
    local blocks = {}
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do blocks[#blocks + 1] = b end
    end
    local has_orb = false
    for _, b in ipairs(blocks) do
      if b.flavor == "dev.orbs.orbs" then has_orb, tabs.resources = true, true end
      tabs[b.label] = { window = w.window_id, label = w.label, block = b.block_id, orb = b.label, session = id }
      if b.label:match("^orb%-") then has_orb = true end
    end
    if renamed and not has_orb then
      others[#others + 1] = { window = w.window_id, label = w.label, blocks = blocks }
      for _, b in ipairs(blocks) do tried[b.block_id] = true end
    elseif #blocks == 1 and is_new(blocks[1]) then
      fresh[#fresh + 1] = tabs[blocks[1].label]
    end
  end
  -- The tabs of the orbs that are in a project. When one of those sessions can't be read, nothing is
  -- decided at this look (an orb whose tab can't be seen would look like one whose tab was closed).
  if reg then
    local live = {}
    for _, s in ipairs(all.sessions or {}) do live[s.session_id] = true end
    for project, p in pairs(reg.projects) do
      if p.session and live[p.session] then
        local pa, perr = rex.session.attach{ session_id = p.session }
        if not pa then return nil, nil, "project " .. project .. ": " .. tostring(perr) end
        for _, w in ipairs(pa.view.windows or {}) do
          for _, layer in ipairs(w.layers or {}) do
            for _, b in ipairs(layer.blocks or {}) do
              if b.label:match("^orb%-") and not tabs[b.label] then
                tabs[b.label] = { window = w.window_id, label = w.label, block = b.block_id, orb = b.label, session = p.session, project = project }
              end
            end
          end
        end
      end
    end
  end
  return id, tabs, nil, fresh, #others > 0 and { from = renamed, windows = others } or nil
end

-- The sessions of the inactive orbs: their IDs by name, and the tabs in them by orb name.
-- Answers nil, not an empty list, when it can't tell: then nothing is decided from it. The
-- second answer says that it could.
local inactive_ids = {}
local function look_inactive()
  local all = rex.call("session.list")
  if not all then return nil end
  inactive_ids = {}
  for _, s in ipairs(all.sessions or {}) do
    if is_bucket[s.label] and not inactive_ids[s.label] then inactive_ids[s.label] = s.session_id end
  end
  local tabs = {}
  for label, sid in pairs(inactive_ids) do
    local a = rex.session.attach{ session_id = sid }
    if not a then return nil end
    for _, w in ipairs(a.view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.label:match("^orb%-") then
            tabs[b.label] = { window = w.window_id, block = b.block_id, session = sid, bucket = label }
          end
        end
      end
    end
  end
  return tabs, true
end

-- Marks an orb to be destroyed in 30 days, or (without in) takes the mark away.
local function mark(name, set)
  local r, err
  if set then
    r, err = rex.exec({ orbs, "api", "POST", "/v1/orbs/" .. name .. "/gc", rex.json.encode{ ["in"] = gc_in } }, { timeout = 25 })
  else
    r, err = rex.exec({ orbs, "api", "DELETE", "/v1/orbs/" .. name .. "/gc" }, { timeout = 25 })
  end
  if r and r.ok then return true end
  log("gc of " .. name, err or r.stderr)
  return false
end

-- Does something to an orb through the API. Says whether it worked.
local function call(method, name, query)
  local r, err = rex.exec({ orbs, "api", method, "/v1/orbs/" .. name .. (query or "") }, { timeout = 60 })
  if r and r.ok then return true end
  log(method .. " " .. name, err or r.stderr)
  return false
end

-- "29d 23h", "5h 10m", "3m": how long until the mark.
local function left(seconds)
  local d = math.floor(seconds / 86400)
  local h = math.floor(seconds % 86400 / 3600)
  local m = math.floor(seconds % 3600 / 60)
  if d > 0 then return d .. "d " .. h .. "h" end
  if h > 0 then return h .. "h " .. m .. "m" end
  return math.max(m, 1) .. "m"
end

local function open(id, name, into)
  into = into or session
  local layout = { block = {
    flavor = "com.superlogical.terminal.shell",
    label = name,
    options = { command = is_bucket[into] and { here .. "tab", name, "inactive" } or { here .. "tab", name } },
  } }
  local ok, err
  if id then
    ok, err = rex.call("session.new_window", { session_id = id, window_label = name, focus = false, layout = layout })
  else
    ok, err = rex.call("session.create", { label = into, initial_windows = { { window_label = name, layout = layout } } })
    id = ok and ok.session_id
    if id then rex.session.attach{ session_id = id } end
  end
  if not ok then log("tab for " .. name, err) end
  return id
end

-- The tab with what all orbs here use, before the others. Says whether it is there.
local tried_resources = 0
local function show_resources(id, tabs)
  if tabs.resources then return true end
  if os.time() - tried_resources < 10 then return false end
  tried_resources = os.time()
  local w, err = rex.call("session.new_window", { session_id = id, window_label = "Dashboard", focus = false,
    layout = { block = { flavor = "dev.orbs.orbs", label = "Dashboard" } } })
  if not w then
    log("tab Dashboard", err)
    return false
  end
  local view = rex.call("session.view", { session_id = id })
  local windows = view and (view.view or view).windows or {}
  local mine = windows[#windows]
  for _, one in ipairs(windows) do
    if one.label == "Dashboard" then mine = one end
  end
  if #windows > 1 and windows[1].window_id ~= mine.window_id then
    rex.call("session.move_window", { session_id = id, window_id = mine.window_id, before_window_id = windows[1].window_id })
  end
  tabs.resources = true
  return true
end

-- The titles agents gave their tabs (block.lua, method title), by orb ID: a rename keeps them.
local ids = {} -- orb name -> ID, from the last list
local titles_path = os.getenv("HOME") .. "/.local/state/orbs/rex-titles.json"
local titles = {}
local function write_json(path, value)
  local tmp = path .. ".tmp"
  local out = io.open(tmp, "w")
  if not out then return end
  out:write(rex.json.encode(value))
  out:close()
  os.rename(tmp, path)
end
local function read_json(path)
  local f = io.open(path)
  local all = f and rex.json.decode(f:read("*a")) or {}
  if f then f:close() end
  return type(all) == "table" and all or {}
end
local function load_titles()
  titles = read_json(titles_path)
end
-- Agents write the titles file (block.lua, set_title), and this watcher only changes what it must,
-- onto what the file has now, so that a title set a moment ago is not put back: pending[id] is "set"
-- (the entry of a manual title) or "drop". Entries of orbs that are gone go too.
local pending = {}
local function save_titles(live)
  local touched = next(pending) ~= nil
  local all = read_json(titles_path)
  for id in pairs(all) do
    if live and not live[id] then all[id], touched = nil, true end
  end
  for id, how in pairs(pending) do
    all[id] = how == "set" and titles[id] or nil
  end
  pending = {}
  if touched then write_json(titles_path, all) end
end
-- What only this watcher knows, in a file of its own that block.lua does not write, so that this
-- works with a block.lua that is older: by orb ID, `applied` is the label that it last put on
-- the tab, and `manual` is a title that someone typed that is not a name an orb can have.
local state_path = os.getenv("HOME") .. "/.local/state/orbs/rex-tab-state.json"
local state, state_dirty = read_json(state_path), false
local function save_state(live)
  for id in pairs(state) do
    if live and not live[id] then state[id], state_dirty = nil, true end
  end
  if state_dirty then write_json(state_path, state) end
  state_dirty = false
end
local function set_state(id, key, value)
  local s = state[id]
  if (s and s[key]) == value then return end
  if not s and value == nil then return end
  s = s or {}
  s[key] = value
  state[id] = next(s) and s or nil
  state_dirty = true
end
-- The title that the tab should have: the one someone typed, else the agent's. Nil if none.
local function title_of(id)
  local s, t = state[id], titles[id]
  if s and s.manual then return s.manual end
  return t and t.title ~= "" and t.title or nil
end
-- What the tab says: the title if there is one. The block keeps the orb's name.
local function shown(name)
  return title_of(ids[name]) or name
end

-- What to do about a tab whose label is `label`, for the orb `name`: "keep" it, "relabel" it to
-- what it should say, "clear" a manual title, or "rename": someone typed it. `title` is the agent's
-- (nil if none, "" if cleared), `manual` the one someone typed, `applied` what the watcher put on
-- the tab last: a title that an agent has changed since is not taken for something typed. Typing
-- the orb's name on a tab with a manual title puts the agents' back.
local function judge(label, name, title, manual, applied)
  local want = manual or (title ~= nil and title ~= "" and title) or name
  if label == want then return "keep" end
  if manual and label == name then return "clear" end
  if label == name then return "relabel" end -- a new title
  if not manual and title == "" then return "relabel" end -- cleared
  if applied == label then return "relabel" end -- a newer title
  return "rename"
end
if ORBS_WATCH_TEST then ORBS_WATCH_TEST.judge = judge end

local function relabel(id, tab, name)
  id = tab.session or id -- the tab may be in a project's session
  rex.call("session.set_block_label", { session_id = id, block_id = tab.block, label = name })
  rex.call("session.set_window_label", { session_id = id, window_id = tab.window, label = shown(name) })
end

-- ---- Putting a tab in its project's session ("Orbs" is where it was made). Every call is a move
-- of a window with what runs in it: nothing is closed, stopped or marked here.
local function project_session(project)
  local p = reg.projects[project]
  if not p then return nil end
  local all = rex.call("session.list")
  for _, s in ipairs(all and all.sessions or {}) do
    if p.session and s.session_id == p.session then return p.session end
  end
  -- Made here, never taken over: a session that someone else made with this label is not it. It starts
  -- with a shell of its own, as a session ends with its last tab.
  local made, err = rex.call("session.create", { label = project, initial_windows = { { window_label = "shell",
    layout = { block = { flavor = "com.superlogical.terminal.shell", label = "shell" } } } } })
  if not (made and made.session_id) then
    plog("session for project " .. project, err)
    return nil
  end
  p.session = made.session_id
  reg_dirty = true
  rex.session.attach{ session_id = made.session_id }
  return made.session_id
end

-- Where the tab should be, if that is not where it is. `to` is a project, or false for "Orbs".
local function move_tab(id, o, tab, to)
  local sid = id
  if to then
    sid = project_session(to)
    if not sid then return end
  end
  if sid == tab.session then
    P.moved(reg, o.id, to or nil)
    reg_dirty = true
    return
  end
  local ok, err = rex.call("session.transfer_window", { session_id = tab.session, window_id = tab.window, to_session_id = sid })
  if not ok then return plog("move " .. o.name, err) end
  tab.session, tab.project = sid, to or nil
  P.moved(reg, o.id, to or nil)
  reg_dirty = true
end

-- BEGIN host guard (cut out and tested by rex/guard_test.lua)
-- Before an orb is taken for one whose tab was closed, or for one that has none: is a tab with its name
-- in any other session of THIS host? An orb's name is only unique on its own host, and a Rex server can
-- show tabs that run on other hosts, so a block counts only when its host_id is this server's own.
-- Fails closed: answers true (nothing is decided: no close, no stop, no mark, no second tab) when the
-- server's own host is not known, a session can't be read, or a block of that name has no host_id.
-- Otherwise the label of the session that has the tab, or nil. sessions: {session_id, label}...;
-- blocks_of(session_id) gives its blocks or nil; skip: the session read elsewhere, and the labels read
-- elsewhere (look() reads Orbs and the projects, look_inactive() the Deletes-in sessions).
local function find_tab_elsewhere(sessions, blocks_of, own_host, name, skip_id, skip_label)
  if type(own_host) ~= "string" or own_host == "" then return true end
  for _, s in ipairs(sessions or {}) do
    if s.session_id ~= skip_id and not skip_label(s.label) then
      local blocks = blocks_of(s.session_id)
      if type(blocks) ~= "table" then return true end
      for _, b in ipairs(blocks) do
        if b.label == name then
          if type(b.host_id) ~= "string" or b.host_id == "" then return true end
          if b.host_id == own_host then return s.label or s.session_id end
        end
      end
    end
  end
  return nil
end
-- END host guard

local told_elsewhere = {}
local own_host
local function tab_elsewhere(id, name)
  local all = rex.call("session.list")
  if not all then return true end
  if not own_host then
    local status = rex.call("server.status")
    own_host = status and status.host_id
  end
  return find_tab_elsewhere(all.sessions, function(sid)
    local listed = rex.call("session.list_blocks", { session_id = sid })
    return listed and (listed.blocks or {})
  end, own_host, name, id, function(label) return is_bucket[label] end)
end

-- Decides for one orb's tab. In "Orbs" (tab.project nil) or in a project's session (tab.project).
local function place(id, o, tab)
  if not reg or flag("orbs-no-projects") then return end
  if flag("orbs-projects-restore") then
    -- Every tab back to "Orbs", and it will go again when this is switched off.
    if tab.project then
      local e = reg.orbs[o.id]
      if e then e.pending, e.placed = true, nil end
      move_tab(id, o, tab, false)
      if e then e.pending, e.placed = true, nil end
    end
    return
  end
  local before = rex.json.encode(reg.orbs[o.id] or {}) .. tostring(reg.seen[o.id])
  local act = P.reconcile(reg, o.id, tab.project, os.time())
  if act then move_tab(id, o, tab, act.transfer) end
  if rex.json.encode(reg.orbs[o.id] or {}) .. tostring(reg.seen[o.id]) ~= before then reg_dirty = true end
end

-- The shell in the tab becomes the orb's, so the tab stays where it is and in front.
local function make(id, tab)
  tried[tab.block] = true
  local r, err = rex.exec({ orbs, "api", "POST", "/v1/orbs", "{}" }, { timeout = 25 })
  if not (r and r.ok) then return log("orb for a new tab", err or r.stderr) end
  local name = rex.json.decode(r.stdout).name
  relabel(id, tab, name)
  seen[name] = os.time()
  local ok, why = rex.call("block.method", {
    session_id = id,
    block_id = tab.block,
    method = "write",
    args = { data = "\21 clear; exec '" .. here .. "tab' " .. name .. "\r" },
  })
  if not ok then log("tab for " .. name, why) end
end

-- What a tab is called, as far as one can tell.
local function describe(id, w)
  local b = w.blocks[1]
  if not b then return "a tab" end
  local function get(method)
    return rex.call("block.method", { session_id = id, block_id = b.block_id, method = method, args = {} }) or {}
  end
  local p, title = get("process"), get("title").title
  local label = w.label and not w.label:match("^Window %x+$") and w.label
  local name = label or title and title ~= "" and title or p.foreground and p.foreground.name or b.label
  return name, p.child and p.child.pid
end

-- Shows a notification from a pane's own terminal (OSC 777), so a click on it goes there.
local function tell(pid, title, text)
  local function clean(s) return (s:gsub("%c", " ")) end
  local r, err = rex.exec({ "sh", "-c", [[tty=$(ps -o tty= -p "$1" | tr -d ' ')
case $tty in '' | \?*) echo "no terminal" >&2; exit 1 ;; esac
printf '\033]777;notify;%s;%s\033\\' "$2" "$3" >"/dev/$tty"]], "--", tostring(pid), (clean(title):gsub(";", ",")), clean(text) }, { timeout = 5 })
  if not (r and r.ok) then log("notification", err or r.stderr) end
end

-- Moves the tabs that aren't orbs to a session of their own, with what runs in them.
local function move_out(id, others)
  local name, n = others.from, 1
  local taken = {}
  for _, label in pairs(labels) do taken[label] = true end
  while taken[name] do
    n = n + 1
    name = others.from .. " " .. n
  end
  local s, err = rex.call("session.create", { label = name })
  if not s then
    labels[id] = others.from -- again at the next look
    return log("session " .. name, err)
  end
  labels[s.session_id] = name
  rex.session.attach{ session_id = s.session_id }
  local moved, pid = {}, nil
  for _, w in ipairs(others.windows) do
    local what, its = describe(id, w)
    local ok, why = rex.call("session.transfer_window", { session_id = id, window_id = w.window, to_session_id = s.session_id })
    if ok then
      moved[#moved + 1], pid = what, pid or its
    else
      log("moving " .. what, why)
    end
  end
  if #moved == 0 then return end
  local count = #moved == 1 and "1 tab" or #moved .. " tabs"
  if pid then
    tell(pid, count .. " moved to " .. name, "The session " .. session .. " is only for orbs. Still running, in "
      .. name .. ": " .. table.concat(moved, ", "))
  end
end

local function rename(name, new)
  local body = rex.json.encode{ name = new }
  local r, err = rex.exec({ orbs, "api", "PATCH", "/v1/orbs/" .. name, body }, { timeout = 25 })
  if r and r.ok then return rex.json.decode(r.stdout).name end
  log("rename " .. name, err or r.stderr)
  return name -- not a name an orb can have, or taken
end

local latest -- the orbs' tabs at the last look

-- Tells each orb's tab what the orb uses: a line of its own beside what the agent says
-- (OSC 7501), so it changes nothing about that. Only what is new, as an agent draws there too.
local told = {}
local function report()
  if not latest or not latest.id or not next(latest.tabs) then return end
  local r = rex.exec({ orbs, "api", "GET", "/v1/pool" }, { timeout = 25 })
  local pool = r and r.ok and rex.json.decode(r.stdout)
  if type(pool) ~= "table" then return end
  local now, args = {}, {}
  for name, tab in pairs(latest.tabs) do
    local m = (pool.machines or {})[name]
    if m then
      local text = ("CPU %.1f of %g cores · Memory %.1f of %.1f GB · Load %.1f"):format(
        m.cores, m.max_cores, m.memory / 1024, m.max_memory / 1024, m.load or 0)
      local t = titles[ids[name]] or {}
      local task = (t.title or "") .. "\n" .. (t.details or "")
      local old = told[tab.block]
      if old and old.text == text and old.task == task and os.time() - old.at < 60 then
        now[tab.block] = old
      else
        local p = rex.call("block.method", { session_id = tab.session or latest.id, block_id = tab.block, method = "process", args = {} })
        if p and p.child then
          args[#args + 1], args[#args + 2] = tostring(p.child.pid), text
          args[#args + 1], args[#args + 2] = t.title or "", t.details or ""
          now[tab.block] = { text = text, task = task, at = os.time() }
        end
      end
    end
  end
  told = now
  if #args == 0 then return end
  local done, err = rex.exec({ "sh", "-c", [[b() { printf %s "$1" | base64 | tr -d '\n'; }
while [ $# -gt 3 ]; do
  tty=$(ps -o tty= -p "$1" | tr -d ' ')
  case $tty in '' | \?*) ;; *) printf '\033]7501;state=idle:id=orb:title=%s:msg=%s\033\\' "$(b Resources)" "$(b "$2")" >"/dev/$tty"
    if [ -n "$3" ]; then printf '\033]7501;state=idle:id=task:title=%s:msg=%s\033\\' "$(b "$3")" "$(b "${4:-$3}")" >"/dev/$tty"; fi ;; esac
  shift 4
done]], "--", unpack(args) }, { timeout = 10 })
  if not (done and done.ok) then log("resources in the tabs", err or done.stderr) end
end

local function keep_tabs(found)
  load_projects(found)
  local id, tabs, err, fresh, others = look()
  if err then return log("session " .. session, err) end
  if others then
    -- A session ends with its last tab, so it gets its own first.
    local stays = show_resources(id, tabs)
    for name in pairs(tabs) do stays = stays or name:match("^orb%-") ~= nil end
    for _, o in ipairs(found) do
      if usable[o.state] and not tabs[o.name] then
        open(id, o.name)
        seen[o.name], stays = os.time(), true
      end
    end
    if not stays then
      labels[id] = others.from -- again at the next look
      return
    end
    move_out(id, others)
    return -- what was found is from before
  end
  if fresh and #fresh > 0 then
    for _, tab in ipairs(fresh) do make(id, tab) end
    return -- what was found is from before them
  end

  if id then show_resources(id, tabs) end
  latest = { id = id, tabs = {} }
  for name, tab in pairs(tabs) do
    if name:match("^orb%-") then latest.tabs[name] = tab end
  end

  local itabs, known = look_inactive()
  itabs = itabs or {}
  load_titles()
  local live = {}
  ids = {}
  for _, o in ipairs(found) do live[o.id], ids[o.name] = true, o.id end
  for id in pairs(idle) do
    if not live[id] then idle[id] = nil end
  end
  local now, before = {}, names
  local function handle(o)
    local tab = tabs[before[o.id] or o.name] or tabs[o.name]
    local itab = itabs[o.name]
    if not usable[o.state] then had[o.name] = nil end
    if tab and idle[o.id] then
      -- Dragged back from Inactive: its label has the countdown, which is not a new name.
      tabs[tab.orb] = nil
      if mark(o.name, false) then
        idle[o.id], in_inactive[o.name], gone[o.name] = nil, nil, nil
        save_idle()
        if o.state == "stopped" then call("POST", o.name, "/start") end
      end
      relabel(id, tab, o.name)
      seen[o.name], had[o.name] = os.time(), true
    elseif tab then
      tabs[tab.orb] = nil -- a new orb may have this one's old name
      gone[o.name] = nil
      if tab.orb ~= o.name then
        relabel(id, tab, o.name)
      else
        local s = state[o.id] or {}
        local t = titles[o.id]
        local verdict = judge(tab.label, o.name, t and t.title, s.manual, s.applied)
        if verdict == "clear" then
          -- Someone typed the orb's name over a manual title. Saved before the tab says so: an agent
          -- that sees the name may call set_title at once.
          set_state(o.id, "manual", nil)
          pending[o.id] = "drop"
          save_titles()
          save_state()
          relabel(id, tab, o.name)
        elseif verdict == "relabel" then
          relabel(id, tab, o.name) -- a new or cleared title
        elseif verdict == "rename" then
          -- Someone renamed the tab. A name the orb can have is its new name. Anything else (a
          -- running orb can't be renamed, and a name has no spaces) is a title that stays, and that
          -- agents leave alone, until the tab says the orb's name again.
          local label = tab.label
          local new = rename(o.name, label)
          if new == label then
            set_state(o.id, "manual", nil)
            set_state(o.id, "applied", nil)
            pending[o.id] = "drop"
            o.name = new
          else
            set_state(o.id, "manual", label)
            titles[o.id] = { title = label, details = t and t.details or "", manual = true }
            pending[o.id] = "set"
            save_titles() -- agents are refused from now on, by a block.lua that knows
          end
          save_state()
          relabel(id, tab, o.name)
        elseif s.manual and not (t and t.manual and t.title == s.manual) then
          -- An agent wrote its title over the manual one, with a block.lua that does not know.
          titles[o.id] = { title = s.manual, details = t and t.details or "", manual = true }
          pending[o.id] = "set"
        end
        -- What is on the tab now, for the next look.
        set_state(o.id, "applied", title_of(o.id))
      end
      if titles[o.id] and titles[o.id].title == "" then titles[o.id], pending[o.id] = nil, "drop" end
      seen[o.name] = os.time()
      had[o.name] = true
    elseif itab then
      -- A tab in Inactive, put there by a close or by hand: marked and stopped, once.
      if not idle[o.id] and mark(o.name, true) then
        idle[o.id] = true
        save_idle()
        call("POST", o.name, "/stop")
      end
      in_inactive[o.name], gone[o.name], had[o.name] = true, nil, nil
      local text = o.name .. " · " .. ((o.gc_left or 0) > 0 and "deleted in " .. left(o.gc_left) or "inactive")
      -- On to the session for the time that is left.
      local want = bucket(o.gc_left)
      if itab.bucket ~= want then
        local to = inactive_ids[want]
        if not to then
          local made = rex.call("session.create", { label = want })
          to = made and made.session_id
          if to then
            inactive_ids[want] = to
            rex.session.attach{ session_id = to }
          end
        end
        if to and rex.call("session.transfer_window", { session_id = itab.session, window_id = itab.window, to_session_id = to }) then
          itab.session, itab.bucket = to, want
        end
      end
      if shown_in[itab.block] ~= text then
        shown_in[itab.block] = text
        rex.call("session.set_window_label", { session_id = itab.session, window_id = itab.window, label = text })
      end
    elseif in_inactive[o.name] and idle[o.id] then
      -- Its tab in Inactive is gone, and it is not in Orbs: it was closed, so it goes. Twice in a
      -- row, so that a tab on its way from one session to the other is not taken for that.
      if known then
        gone[o.name] = (gone[o.name] or 0) + 1
        if gone[o.name] >= 2 and call("DELETE", o.name, "?force=true") then
          idle[o.id], in_inactive[o.name], gone[o.name] = nil, nil, nil
          save_idle()
        end
      end
    elseif (usable[o.state] or idle[o.id] and o.state == "stopped") and os.time() - (seen[o.name] or 0) > 3 then
      -- Not at once, or a shell that can't start would open tabs without end.
      seen[o.name] = os.time()
      local elsewhere = tab_elsewhere(id, o.name)
      if elsewhere then
        -- A tab that is somewhere else, in any session on this host, is not a closed tab, and not a
        -- missing one either: no mark, no stop, no second tab. Said once per orb and place.
        if told_elsewhere[o.name] ~= elsewhere then
          told_elsewhere[o.name] = elsewhere
          plog(o.name, elsewhere == true and "can't tell where its tab is: left alone, not closed and not reopened"
            or ("its tab is in the session " .. tostring(elsewhere) .. ", which is not one that this knows: left alone"))
        end
      elseif had[o.name] or idle[o.id] then
        -- Its tab was closed: the orb goes on, in Inactive, and is marked.
        if idle[o.id] or mark(o.name, true) then
          if not idle[o.id] then
            idle[o.id] = true
            save_idle()
            call("POST", o.name, "/stop") -- before the tab, which waits for it
          end
          local into = bucket(o.gc_left)
          inactive_ids[into] = open(inactive_ids[into], o.name, into) or inactive_ids[into]
          had[o.name] = nil
        end
      else
        id = open(id, o.name)
      end
    end
    if tab and not idle[o.id] and tab.orb == o.name then place(id, o, tab) end
    if o.id ~= "" then now[o.id] = o.name end
  end
  if reg and not flag("orbs-no-projects") then intake_claims(found) end
  for _, o in ipairs(found) do if before[o.id] then handle(o) end end
  for _, o in ipairs(found) do if not before[o.id] then handle(o) end end
  if reg then
    save_projects()
    publish_projects(found)
  end

  save_titles(live)
  save_state(live)
  names = now
  local text = rex.json.encode(now)
  if text ~= rex.json.encode(before) then
    rex.exec{ "mkdir", "-p", (path:gsub("/[^/]*$", "")) }
    local out, why = io.open(path, "w")
    if not out then return log(path, why) end
    out:write(text)
    out:close()
  end
end

local hooks = dofile(here .. "hooks.lua")(orbs, log)

local function sync()
  local found = list()
  if not found then return end
  keep_tabs(found)
  hooks(found)
end

sync()
rex.every(every, sync)
rex.every(10, report)

-- Loops (orb-loops): each 30 seconds start the runs that are due, and take in loops asked for from an orb.
-- Off with the file ~/.config/rex/orbs-no-loops. The runs are children of their own (setsid), not of this watcher.
local loops_bin = os.getenv("ORB_LOOPS_BIN") or "orb-loops"
rex.every(30, function()
  if flag("orbs-no-loops") then return end
  local r = rex.exec({ loops_bin, "tick" }, { timeout = 20 })
  if r and not r.ok and (r.stderr or "") ~= "" and not (r.stderr or ""):match("not found") then log("loops tick", r.stderr) end
end)
