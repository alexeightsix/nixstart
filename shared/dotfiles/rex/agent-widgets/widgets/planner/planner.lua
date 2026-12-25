-- Project planner: a Rex block that shows one PROJECT.md plan file, live.
--
-- Flavor:  com.agentwidgets.planner.planner
-- Options: { path = "string", title = "string?" }   path: the PROJECT.md (absolute)
-- Methods: get, add, check, uncheck, toggle, set_status, edit, remove, set_filter,
--          reload, get_log, resume
-- Events:  changed { done, total, source }, completed { total }, resumed { session_id, agent }
--
-- The file is the source of truth. Every change from a key or a method reads
-- the file again, edits only the lines it must, and writes it back; a timer
-- polls the file once a second, so edits made on disk show up at once. The
-- sidebar lists the agent sessions that have worked on the plan, from
-- .project-log.jsonl beside it (written by scripts/project-hook.sh), and
-- Enter on one resumes it in a new Rex tab.
--
-- See widgets/planner/README.md (people) and widgets/planner/AGENTS.md (agents).
--
-- TODO(v2): show a plan even when the Rex server has no planner flavor.
--   Today scripts/project-hook.sh only says "the planner pane shows them live"
--   when `rex block types` lists com.agentwidgets.planner.planner. In v2, when
--   the repo's widgets.json declares plan file(s) (or any widget) whose flavor
--   the server lacks, the brief tells the agent to make the pane itself,
--   trying in this order:
--   1. The server has Lua block types (`rex block types` lists any
--      com.agentwidgets.* flavor, or `rex version`/`rex server status` is
--      1.1.0-preview.2+) but not this plugin: register it. Find the source in
--      the repo or in nixstart (shared/dotfiles/rex/agent-widgets), run
--      scripts/install.sh --rex (it links ~/.config/rex/agentwidgets, adds the
--      require line to ~/.config/rex/init.lua, and runs `rex config reload`,
--      which starts the plugin without restarting the server or touching other
--      blocks), wait for the flavor to appear in `rex block types`, then run
--      scripts/widgets-open.sh --file PATH.
--   2. Otherwise, if the checklist flavor (com.agentwidgets.checklist.checklist)
--      is listed: open a checklist seeded from the file, one per PROJECT.md:
--      title = the file's "# " heading, items = its task lines with status
--      from the marks ([ ] todo, [~] doing, [!] blocked, [x] done), and prefix
--      each item's text with its section ("Build: Write the parser") so the
--      grouping survives. The agent then syncs by hand: after each change to
--      the file it calls the checklist's methods (set_status/check/add), and
--      before each change it calls `get` and copies changes the user made in
--      the pane back into the file. The file stays the source of truth.
--   3. If the server has no widget support at all (no block types, or no
--      Rex): carry on with only the file, as the brief already asks.
--   Goal: the plan still shows in a pane even though the server doesn't have
--   the planner yet. The same TODO sits next to the injection code in
--   scripts/widgets-brief.sh.

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/planner"):gsub("/", ".")
local M = require(here .. ".model")
-- Programs by absolute path: the Rex service's PATH can be bare (git isn't on
-- it). See scripts/lib/find_program.lua.
local F = require(here:gsub("widgets%.planner$", "") .. "scripts.lib.find_program")
local trim, clamp_cursor = M.trim, M.clamp_cursor

local FLAVOR = "com.agentwidgets.planner.planner"
local LOG_LIMIT = 100

---------------------------------------------------------------------------
-- Files
---------------------------------------------------------------------------

local function read_file(path)
  local f, err = io.open(path, "r")
  if not f then return nil, err end
  local s = f:read("*a")
  f:close()
  return s
end

-- Write in place, so the file keeps its inode, mode and links.
local function write_file(path, text)
  local f, err = io.open(path, "w")
  if not f then return nil, err end
  f:write(text)
  f:close()
  return true
end

local function file_exists(path)
  if not path or path == "" then return false end
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

local function now()
  return os.time()
end

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local tui = rex and rex.tui
local S = tui and {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  done = tui.style{ dim = true, strikethrough = true },
  bar = tui.style{ fg = "green" },
  bar_bg = tui.style{ dim = true },
  all_done = tui.style{ fg = "green", bold = true },
  selected = tui.style{ reverse = true },
  filter = tui.style{ fg = "magenta", bold = true },
  section = tui.style{ fg = "cyan", bold = true },
  pane_on = tui.style{ bold = true, reverse = true },
  pane_off = tui.style{ dim = true },
  message = tui.style{ fg = "yellow", bold = true },
  err = tui.style{ fg = "red", bold = true },
  todo = tui.style{ dim = true },
  doing = tui.style{ fg = "yellow" },
  blocked = tui.style{ fg = "red" },
  ok = tui.style{ fg = "green" },
  claude = tui.style{ fg = "magenta", bold = true },
  codex = tui.style{ fg = "blue", bold = true },
  gemini = tui.style{ fg = "cyan", bold = true },
} or {}

local MARK_CELL = { todo = "[ ]", doing = "[~]", blocked = "[!]", done = "[✓]" }

local function status_style(s)
  if s == "done" then return S.ok end
  return S[s] or S.dim
end

local function bar(width, done, total)
  if width < 1 then return "", "" end
  local filled = total > 0 and math.floor(width * done / total + 0.5) or 0
  return string.rep("█", filled), string.rep("░", width - filled)
end

-- Cut a string to n display cells (counting UTF-8 characters).
local function fit(s, n)
  s = tostring(s or "")
  if n <= 0 then return "" end
  local count, out = 0, {}
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    count = count + 1
    if count > n then
      out[#out] = "…"
      return table.concat(out)
    end
    out[#out + 1] = ch
  end
  return s
end

local function pad(s, n)
  local len = 0
  for _ in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do len = len + 1 end
  if len >= n then return s end
  return s .. string.rep(" ", n - len)
end

local function draw_plan(state, f, focused)
  local vis = M.visible(state)
  if state.error then
    f:print(2, 1, S.err("Can't read the plan: "))
    f:print(2, 2, S.dim(fit(state.error, f.width - 2)))
    return
  end
  local total = #state.items
  if total == 0 then
    f:print(2, 1, S.dim(fit("No tasks yet. Press a to add one,", f.width - 2)))
    f:print(2, 2, S.dim(fit("or write - [ ] lines in the file.", f.width - 2)))
    return
  end
  if #vis == 0 then
    f:print(2, 1, S.dim(fit("No items are " .. state.filter .. ". Press f.", f.width - 2)))
    return
  end
  -- Rows: a heading row whenever the section changes, then the item.
  local rows, sel_row = {}, 1
  local last_section = nil
  for r, i in ipairs(vis) do
    local it = state.items[i]
    if it.section ~= last_section then
      if it.section ~= "" then rows[#rows + 1] = { heading = it.section } end
      last_section = it.section
    end
    rows[#rows + 1] = { item = it, visible_index = r }
    if r == state.cursor then sel_row = #rows end
  end
  local h = f.height
  local top = 1
  if sel_row > h then top = sel_row - h + 1 end
  -- Show the heading above the selected item when there is room.
  if top > 1 and rows[top - 1] and rows[top - 1].heading and sel_row - top + 2 <= h then top = top - 1 end
  for y = 1, h do
    local row = rows[top + y - 1]
    if not row then break end
    if row.heading then
      f:print(1, y, S.section(fit(row.heading, f.width)))
    else
      local it = row.item
      local indent = string.rep("  ", it.depth or 0)
      local mark = MARK_CELL[it.status] or "[ ]"
      local tag = pad(it.status, 7)
      local text_w = f.width - 1 - 3 - 1 - 7 - 1 - #indent
      local text = fit(it.text, text_w)
      if row.visible_index == state.cursor and focused then
        f:print(1, y, S.selected(pad(" " .. indent .. mark .. " " .. tag .. " " .. text, f.width)))
      else
        local x = f:print(1, y, " " .. indent)
        x = f:print(x, y, status_style(it.status)(mark), " ", status_style(it.status)(tag), " ")
        f:print(x, y, it.done and S.done(text) or text)
        if row.visible_index == state.cursor then f:print(1, y, S.dim("›")) end
      end
    end
  end
end

-- Each log entry takes two rows: who, then what.
local function draw_log(state, f, focused, t)
  local log = state.log or {}
  if #log == 0 then
    f:print(2, 1, S.dim(fit("No agent sessions yet.", f.width - 2)))
    return
  end
  local per = 2
  local fits = math.max(1, math.floor(f.height / per))
  local cur = state.log_cursor or 1
  local top = 1
  if cur > fits then top = cur - fits + 1 end
  for k = top, math.min(#log, top + fits - 1) do
    local e = log[k]
    local y = (k - top) * per + 1
    local agent = M.AGENTS[e.agent] or e.agent
    local name = e.session_name ~= "" and e.session_name or M.short_id(e.session_id)
    local ago = M.ago(e.ts, t)
    local line1 = fit(agent .. "  " .. name, f.width - #ago - 2)
    local line2 = fit("  " .. e.event .. " · " .. M.short_id(e.session_id) .. " · by " .. e.parent, f.width)
    if k == cur and focused then
      f:print(1, y, S.selected(pad(line1, f.width - #ago - 1) .. " " .. ago))
      f:print(1, y + 1, S.selected(pad(line2, f.width)))
    else
      local x = f:print(1, y, (S[e.agent] or S.title)(fit(agent, f.width)))
      f:print(x, y, "  " .. fit(name, f.width - x - #ago - 3))
      f:print_right(y, S.dim(ago))
      f:print(1, y + 1, S.dim(line2))
    end
  end
end

function M.draw(state, frame)
  local t = state.clock or now()
  local done, total = M.counts(state)
  local header, rest = frame:cut_top(3)
  local body, footer = rest:cut_bottom(1)
  local msgbar
  if state.message and state.message ~= "" then
    body, msgbar = body:cut_bottom(1)
  end

  local summary = total == 0 and "empty" or string.format("%d/%d", done, total)
  if total > 0 and done == total then
    header:print_right(1, S.all_done("✓ all done  " .. summary))
  else
    header:print_right(1, S.dim(summary))
  end
  header:print(1, 1, S.title(fit(state.title or "PROJECT.md", header.width - #summary - 12)))
  local on, off = bar(header.width, done, total)
  header:print(1, 2, S.bar(on), S.bar_bg(off))

  local counts = M.status_counts(state)
  local parts = {}
  local tabs = { { name = "all", n = total, active = state.filter == nil } }
  for _, st in ipairs(state.statuses) do tabs[#tabs + 1] = { name = st, n = counts[st] or 0, active = state.filter == st } end
  for k, tab in ipairs(tabs) do
    if k > 1 then parts[#parts + 1] = " " end
    local label = tab.name .. " " .. tab.n
    if tab.active then parts[#parts + 1] = S.filter("[" .. label .. "]")
    elseif tab.name == "all" then parts[#parts + 1] = S.dim(" " .. label .. " ")
    else parts[#parts + 1] = status_style(tab.name)(" " .. label .. " ") end
  end
  header:print(1, 3, (table.unpack or unpack)(parts))

  -- Plan on the left and sessions on the right when there is room; else the
  -- sessions below the plan.
  local plan_f, log_f, log_title
  local focus_log = state.focus == "log"
  if body.width >= 80 then
    local w = math.max(30, math.floor(body.width * 0.36))
    plan_f, log_f = body:cut_right(w + 2)
    local _, inner = log_f:cut_left(2)
    for y = 1, log_f.height do log_f:print(1, y, S.dim("│")) end
    log_title, log_f = inner:cut_top(1)
  else
    -- The plan gets the rows it needs (title, headings, items); the sessions
    -- get the rest, at least 3 rows and at most what they need.
    local need = 1 + #M.visible(state)
    local seen = {}
    for _, i in ipairs(M.visible(state)) do
      local s = state.items[i].section
      if s ~= "" and not seen[s] then seen[s] = true; need = need + 1 end
    end
    local want = 1 + 2 * math.max(1, #(state.log or {}))
    local h = math.min(want, math.max(3, body.height - need), math.max(3, body.height - 3))
    plan_f, log_f = body:cut_bottom(h)
    log_title, log_f = log_f:cut_top(1)
  end
  local plan_title
  plan_title, plan_f = plan_f:cut_top(1)
  local name = (state.path or ""):match("([^/]+/[^/]+)$") or state.path or ""
  plan_title:print(1, 1, (focus_log and S.pane_off or S.pane_on)(" PLAN "), S.dim(" " .. fit(name, plan_title.width - 8)))
  log_title:print(1, 1, (focus_log and S.pane_on or S.pane_off)(" SESSIONS "),
    S.dim(" " .. #(state.log or {}) .. (focus_log and "  ⏎ resume" or "  tab")))

  draw_plan(state, plan_f, not focus_log)
  draw_log(state, log_f, focus_log, t)

  if msgbar then msgbar:print(1, 1, S.message(fit(state.message, msgbar.width))) end

  if focus_log then
    footer:hints{
      { key = "enter", label = "resume session" },
      { key = "j/k", label = "move" },
      { key = "tab", label = "plan" },
      { key = "r", label = "reload" },
    }
  else
    footer:hints{
      { key = "space", label = "done" },
      { key = "s", label = "status" },
      { key = "f", label = "filter" },
      { key = "a", label = "add" },
      { key = "e", label = "edit" },
      { key = "d", label = "del" },
      { key = "tab", label = "sessions" },
    }
  end
end

---------------------------------------------------------------------------
-- Loading and saving
---------------------------------------------------------------------------

-- Read the plan and the log when they changed on disk. Returns true when the
-- plan's items changed.
local function refresh(self, force)
  local st, cache = self.state, self.cache
  local changed = false
  local text, err = read_file(st.path)
  if not text then
    if st.error ~= tostring(err) then st.error = tostring(err) end
    cache.text = nil
  else
    if st.error then st.error = nil end
    if force or text ~= cache.text then
      cache.text = text
      M.apply(st, M.parse(text))
      changed = true
    end
  end
  local log = read_file(M.log_path(st.path)) or ""
  if force or log ~= cache.log then
    cache.log = log
    st.log = M.parse_log(log, rex.json.decode, LOG_LIMIT)
    if (st.log_cursor or 1) > #st.log then st.log_cursor = math.max(1, #st.log) end
  end
  -- Relative times: redraw every 5 seconds.
  local tick = math.floor(now() / 5) * 5
  if st.clock ~= tick then st.clock = tick end
  return changed
end

local function is_complete(state)
  local done, total = M.counts(state)
  return total > 0 and done == total
end

local function changed(self, was_complete, source)
  local done, total = M.counts(self.state)
  self:emit("changed", { done = done, total = total, source = source })
  if total > 0 and done == total and not was_complete then
    self:emit("completed", { total = total })
  end
end

-- refresh() and announce an outside edit it picked up. Every caller outside
-- create must use this: a refresh that swallows the change leaves the 1s
-- poll nothing to report, and the changed/completed events are lost.
local function sync(self, force)
  local was = is_complete(self.state)
  if refresh(self, force) then changed(self, was, "file") end
end

local function flash(self, msg)
  self.state.message = msg
  self.cache.flash = (self.cache.flash or 0) + 1
  local n = self.cache.flash
  self:after(6, function()
    if self.cache.flash == n then self.state.message = nil end
  end)
end

-- Where the plan really is must stay inside its repo, at every write, not
-- just when the pane opened: a later `git pull` (or anyone) can turn
-- PROJECT.md into a symlink to a file elsewhere, and the pane must not write
-- through it. guard() resolves the path with realpath and checks it against
-- the repo root (the git toplevel of the plan's folder, found once and
-- saved; else the folder). It calls rex.exec, which can't run inside pcall,
-- so methods and key handlers call it first, outside pcall, and mutate()
-- writes only when the check passed for this very call.
local function first_line(argv)
  local r = F.exec(argv)
  if not r or r.code ~= 0 then return nil end
  local line = (r.stdout or ""):match("^([^\n]+)")
  return line
end

local function inside(path, root)
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

local function guard(self)
  local st = self.state
  local dir = st.path:match("^(.*)/[^/]*$") or "/"
  if not st.root then
    local top = first_line{ "git", "-C", dir, "rev-parse", "--show-toplevel" } or dir
    st.root = first_line{ "realpath", "-e", "--", top }
  end
  local real = first_line{ "realpath", "-e", "--", st.path }
  local ok, err = true, nil
  if not st.root then
    ok, err = false, "can't resolve the plan's folder " .. dir .. "; not writing"
  elseif not real then
    ok, err = false, "can't resolve " .. st.path .. " (gone, or no realpath); not writing"
  elseif not inside(real, st.root) then
    ok, err = false, st.path .. " now points outside its repo (to " .. real .. "); not writing"
  end
  self.cache.guard = { ok = ok, err = err }
  return ok, err
end

-- Read the file fresh, run fn(doc) to edit its lines, write it back and
-- reload. fn returns a result (or nil, err). Errors are raised. Writes only
-- after guard() passed in this call.
local function mutate(self, fn)
  local st = self.state
  local g = self.cache.guard
  self.cache.guard = nil
  if not (g and g.ok) then error((g and g.err) or "the write check didn't run; not writing", 0) end
  local text, err = read_file(st.path)
  if not text then error("can't read " .. st.path .. ": " .. tostring(err), 0) end
  local doc = M.parse(text)
  M.apply(st, doc)
  self.cache.text = text
  local was = is_complete(st)
  local result, ferr = fn(doc)
  if result == nil then error(ferr, 0) end
  local out = M.serialize(doc)
  if out ~= text then
    local ok, werr = write_file(st.path, out)
    if not ok then error("can't write " .. st.path .. ": " .. tostring(werr), 0) end
    self.cache.text = out
    M.apply(st, M.parse(out))
  end
  changed(self, was, "pane")
  return result
end

-- Find an item in the state; return it with its parsed twin in doc.
local function locate(st, doc, args)
  local i, it = M.find(st, args)
  if not i then return nil, it end
  return it, doc.items[i]
end

local function item_by_line(st, line)
  for i, it in ipairs(st.items) do
    if it.line == line then return it, i end
  end
end

local function public(it)
  return { id = it.id, text = it.text, status = it.status, done = it.done, section = it.section, line = it.line }
end

local function op_status(self, args, status_of)
  return mutate(self, function(doc)
    local it, d = locate(self.state, doc, args)
    if not it then return nil, d end
    local s = status_of(it)
    local ok, err = M.edit_status(doc, d, s)
    if not ok then return nil, err end
    return { id = it.id, line = d.line, status = s }
  end)
end

local function add_items(self, list, defaults, after_ref)
  return mutate(self, function(doc)
    local lines = {}
    local after
    if after_ref then
      local _, d = locate(self.state, doc, after_ref)
      after = d
    end
    for _, v in ipairs(list) do
      local a = type(v) == "table" and v or { text = v }
      local line, err = M.insert_item(doc, {
        text = a.text, status = a.status or defaults.status, section = a.section or defaults.section, after = after,
      })
      if not line then return nil, err end
      -- Later lines shift down; re-parse so the next insert sees this one.
      local fresh = M.parse(M.serialize(doc))
      doc.items, doc.sections = fresh.items, fresh.sections
      if after then
        for _, d in ipairs(doc.items) do if d.line == line then after = d end end
      end
      for k, l in ipairs(lines) do if l >= line then lines[k] = l + 1 end end
      lines[#lines + 1] = line
    end
    return lines
  end)
end

---------------------------------------------------------------------------
-- Resuming sessions from the log
---------------------------------------------------------------------------

local function session_exists(e)
  local direct, finder = M.session_locator(e, os.getenv("HOME") or "")
  if file_exists(direct) then return true end
  if not finder then return false end
  local r = F.exec(finder)
  return r and r.stdout and r.stdout:match("%S") ~= nil
end

-- Open a new Rex tab that resumes the session in its working directory.
local function resume(self, e, focus)
  local agent = M.AGENTS[e.agent] or tostring(e.agent)
  local cmd, err = M.resume_command(e)
  if not cmd then return nil, err end
  if not session_exists(e) then
    return nil, agent .. " session " .. M.short_id(e.session_id) .. " no longer exists on disk; it can't be resumed"
  end
  local cwd = cmd.cwd
  if cwd and not file_exists(cwd .. "/.") then
    return nil, "the session's directory " .. cwd .. " is gone"
  end
  local shell = os.getenv("SHELL") or "/bin/sh"
  -- Through a login shell so PATH finds the agent (a login shell sets up the
  -- user's PATH, which the Rex service's bare one lacks; checked on NixOS);
  -- stay in a shell after it exits.
  local w, werr = rex.session.new_window{
    focus = focus,
    layout = rex.layout.block{
      flavor = "com.superlogical.terminal.shell",
      options = { command = { shell, "-lc", cmd.command .. '; exec "$SHELL" -l' }, cwd = cwd },
    },
  }
  if not w then return nil, "couldn't open a tab: " .. tostring(werr) end
  self:emit("resumed", { session_id = e.session_id, agent = e.agent })
  return { window_id = w.window_id, block_id = w.block_ids and w.block_ids[1], command = cmd.command, cwd = cwd }
end

local function find_log_entry(st, args)
  local log = st.log or {}
  if args.session_id then
    for _, e in ipairs(log) do
      if e.session_id == args.session_id or e.session_id:sub(1, #args.session_id) == args.session_id then return e end
    end
    return nil, "no logged session " .. string.format("%q", args.session_id)
  end
  local k = tonumber(args.index or 1)
  if log[k] then return log[k] end
  return nil, "no log entry at index " .. tostring(args.index or 1)
end

---------------------------------------------------------------------------
-- Block type
---------------------------------------------------------------------------

local function item_ref(extra)
  local t = { id = "integer?", index = "integer?", text = "string?" }
  for k, v in pairs(extra or {}) do t[k] = v end
  return t
end

local function method(description, args, fn)
  return { description = description, args = args, run = function(self, a)
    guard(self)
    local r = fn(self, a or {})
    self.cache.guard = nil
    return r
  end }
end

local function cursor_ref(self)
  local _, it = M.at_cursor(self.state)
  return it and { id = it.id } or nil
end

-- Key handlers report errors on the screen instead of raising. Only for
-- handlers that touch files: Rex API calls that wait (rex.exec,
-- rex.session.new_window) fail inside pcall.
local function key(fn)
  return function(self)
    guard(self)   -- outside pcall: it runs realpath
    local ok, err = pcall(fn, self)
    self.cache.guard = nil
    if not ok then flash(self, tostring(err)) end
  end
end

local function on_plan(fn)
  return function(self)
    if self.state.focus == "log" then return end
    local a = cursor_ref(self)
    if not a then return end
    fn(self, a)
  end
end

local function move_cursor(delta)
  return function(self)
    local st = self.state
    if st.focus == "log" then
      st.log_cursor = math.max(1, math.min(#(st.log or {}), (st.log_cursor or 1) + delta))
    else
      st.cursor = (st.cursor or 1) + delta
      clamp_cursor(st)
    end
  end
end

local function select_line(st, line)
  for r, i in ipairs(M.visible(st)) do
    if st.items[i].line == line then st.cursor = r return end
  end
end

local function resume_selected(self)
  local st = self.state
  local e = (st.log or {})[st.log_cursor or 1]
  if not e then return end
  local r, err = resume(self, e, true)
  if r then flash(self, "Resuming " .. (M.AGENTS[e.agent] or e.agent) .. " " .. M.short_id(e.session_id) .. " in a new tab")
  else flash(self, err) end
end

function M.declare()
  rex.block_type{
    name = FLAVOR,
    title = "Project planner",
    description = "Shows a PROJECT.md plan file live, grouped by its headings, with each task's status (todo, doing, blocked, done), and the agent sessions that worked on it. Use it whenever a repo has a PROJECT.md: open one per file with scripts/widgets-open.sh --file PATH (or scripts/widgets-open.sh for the plans widgets.json declares), and keep the file updated as you work; checking items in the pane writes the file.",
    options = { path = "string", title = "string?" },

    create = function(self)
      local st = self.state
      if st.path == nil then
        local p = self.options.path
        if type(p) ~= "string" or p:sub(1, 1) ~= "/" then
          error("path must be the absolute path of a PROJECT.md", 0)
        end
        st.path = p
        st.default_title = self.options.title
        st.items, st.statuses, st.cursor, st.next_id = {}, M.STATUSES, 1, 1
        st.focus, st.log, st.log_cursor = "plan", {}, 1
      end
      st.message = nil
      refresh(self, true)
      -- Poll the plan and its log once a second. A pane's own writes update
      -- cache.text, so they don't count as outside changes.
      self:every(1, function()
        local was = is_complete(self.state)
        if refresh(self) then changed(self, was, "file") end
      end)
    end,

    draw = function(self, frame)
      M.draw(self.state, frame)
    end,

    keys = {
      j = move_cursor(1), down = move_cursor(1),
      k = move_cursor(-1), up = move_cursor(-1),
      g = function(self) if self.state.focus == "log" then self.state.log_cursor = 1 else self.state.cursor = 1 end end,
      ["shift+g"] = function(self)
        local st = self.state
        if st.focus == "log" then st.log_cursor = math.max(1, #(st.log or {}))
        else st.cursor = #M.visible(st); clamp_cursor(st) end
      end,
      tab = function(self) self.state.focus = self.state.focus == "log" and "plan" or "log" end,
      f = function(self) if self.state.focus ~= "log" then M.cycle_filter(self.state) end end,
      r = key(function(self) sync(self, true); flash(self, "Reloaded " .. self.state.path) end),
      space = key(on_plan(function(self, a) op_status(self, a, function(it) return it.done and "todo" or "done" end) end)),
      x = key(on_plan(function(self, a) op_status(self, a, function(it) return it.done and "todo" or "done" end) end)),
      -- Resuming calls rex.exec and opens a window, which Rex refuses inside
      -- pcall, so it runs outside key(); resume() returns errors instead.
      enter = function(self)
        if self.state.focus == "log" then return resume_selected(self) end
        key(function(s)
          local a = cursor_ref(s)
          if a then op_status(s, a, function(it) return it.done and "todo" or "done" end) end
        end)(self)
      end,
      o = function(self) if self.state.focus == "log" then resume_selected(self) end end,
      s = key(on_plan(function(self, a)
        op_status(self, a, function(it)
          local n = { todo = "doing", doing = "blocked", blocked = "done", done = "todo" }
          return n[it.status] or "todo"
        end)
      end)),
      ["shift+s"] = key(on_plan(function(self, a)
        op_status(self, a, function(it)
          local p = { todo = "done", doing = "todo", blocked = "doing", done = "blocked" }
          return p[it.status] or "todo"
        end)
      end)),
      d = key(on_plan(function(self, a)
        mutate(self, function(doc)
          local it, d = locate(self.state, doc, a)
          if not it then return nil, d end
          return M.remove_line(doc, d)
        end)
        clamp_cursor(self.state)
      end)),
      -- self:input waits too, so prompt first and only wrap the file edit.
      a = function(self)
        if self.state.focus == "log" then return end
        local text = self:input{ title = "New task" }
        if not text or trim(text) == "" then return end
        key(function(s)
          local lines = add_items(s, { text }, { status = s.state.filter }, cursor_ref(s))
          select_line(s.state, lines[1])
        end)(self)
      end,
      e = on_plan(function(self, a)
        local _, it = M.find(self.state, a)
        if not it then return end
        local text = self:input{ title = "Edit task", value = it.text }
        if not text or trim(text) == "" then return end
        key(function(s)
          mutate(s, function(doc)
            local found, d = locate(s.state, doc, a)
            if not found then return nil, d end
            return M.edit_text(doc, d, text)
          end)
        end)(self)
      end),
    },

    methods = {
      get = method("Return the plan: path, title, sections, counts (done, total, per status), and every item with its id, index, text, status, done, section and line. Reads the file first.",
        {}, function(self)
          sync(self)
          return M.snapshot(self.state)
        end),
      add = method("Add a task (text, optional status and section) or several (items: strings or {text, status, section}). A missing section is created at the end of the file. With no section, it goes after the last task. Writes PROJECT.md. Returns the new items.",
        { text = "string?", status = "string?", section = "string?", items = "array?" },
        function(self, a)
          local list = a.items or (a.text and { a.text } or {})
          if #list == 0 then error("add needs text or items", 0) end
          local lines = add_items(self, list, { status = a.status, section = a.section })
          local out = {}
          for k, line in ipairs(lines) do
            local it = item_by_line(self.state, line)
            out[k] = it and public(it) or { line = line }
          end
          return out
        end),
      check = method("Mark a task done ([x]). Name it with id, index or text (exact or unique prefix). Writes PROJECT.md.",
        item_ref(), function(self, a) return op_status(self, a, function() return "done" end) end),
      uncheck = method("Mark a task todo ([ ]). Name it with id, index or text. Writes PROJECT.md.",
        item_ref(), function(self, a) return op_status(self, a, function() return "todo" end) end),
      toggle = method("Flip a task between done and todo. Name it with id, index or text. Writes PROJECT.md.",
        item_ref(), function(self, a) return op_status(self, a, function(it) return it.done and "todo" or "done" end) end),
      set_status = method("Set a task's status: todo ([ ]), doing ([~]), blocked ([!]) or done ([x]). Name it with id, index or text. Writes PROJECT.md.",
        item_ref{ status = "string" }, function(self, a)
          if a.status == nil then error("set_status needs status", 0) end
          return op_status(self, a, function() return trim(a.status) end)
        end),
      edit = method("Change a task's text to new_text. Name it with id, index or text. Writes PROJECT.md.",
        item_ref{ new_text = "string" }, function(self, a)
          return mutate(self, function(doc)
            local it, d = locate(self.state, doc, a)
            if not it then return nil, d end
            local ok, err = M.edit_text(doc, d, a.new_text)
            if not ok then return nil, err end
            return { id = it.id, line = d.line, text = trim(a.new_text) }
          end)
        end),
      remove = method("Delete a task's line from PROJECT.md. Name it with id, index or text.",
        item_ref(), function(self, a)
          return mutate(self, function(doc)
            local it, d = locate(self.state, doc, a)
            if not it then return nil, d end
            M.remove_line(doc, d)
            return public(it)
          end)
        end),
      set_filter = method("Show only tasks with this status in the pane (\"all\" or omitted shows every task). Changes only the view.",
        { status = "string?" }, function(self, a)
          local r, err = M.set_filter(self.state, a)
          if not r then error(err, 0) end
          return r
        end),
      reload = method("Read PROJECT.md and the session log again now (the pane also polls them every second).",
        {}, function(self)
          sync(self, true)
          return M.snapshot(self.state)
        end),
      get_log = method("Return the agent sessions that have worked on this plan, newest first: time, ts, agent (claude, codex, gemini), session_id, session_name, parent, cwd, event (started, resumed, read). limit caps the count (default 20).",
        { limit = "integer?" }, function(self, a)
          sync(self)
          local out = {}
          for k, e in ipairs(self.state.log or {}) do
            if k > (tonumber(a.limit) or 20) then break end
            out[k] = e
          end
          return { path = M.log_path(self.state.path), entries = out }
        end),
      resume = method("Open a new Rex tab that resumes a logged session (session_id or its prefix, or index in get_log; default the newest) in its working directory. Fails if the session no longer exists on disk. focus defaults to false.",
        { session_id = "string?", index = "integer?", focus = "boolean?" }, function(self, a)
          sync(self)
          local e, err = find_log_entry(self.state, a)
          if not e then error(err, 0) end
          local r, rerr = resume(self, e, a.focus == true)
          if not r then error(rerr, 0) end
          return r
        end),
    },

    events = {
      changed = { done = "integer", total = "integer", source = "string" },
      completed = { total = "integer" },
      resumed = { session_id = "string", agent = "string" },
    },
  }
end

if rex and rex.block_type then M.declare() end

return M
