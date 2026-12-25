-- Bookmarks: a Rex block that lists places you bookmarked in terminals, such
-- as something a coding agent said, and jumps back to them.
--
-- Flavor:  com.agentwidgets.bookmarks.bookmarks
-- Options: { query = "string?", view = "string?", id = "string?" }
--          view "context" with id opens straight into one bookmark's context
--          (the jump uses it beside a resumed agent session).
-- Methods: add, list, get, jump, remove, edit, set_filter, show, open_agentsview
-- Events:  changed { count }, jumped { id, mode }
--
-- Bookmarks are global: they live in ~/.local/state/agentwidgets/bookmarks.jsonl
-- (see store.lua), so every bookmarks pane in every session shows the same list.
-- See widgets/bookmarks/README.md (people) and widgets/bookmarks/AGENTS.md (agents).

local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/bookmarks"):gsub("/", ".")
local M = require(here .. ".model")
local S = require(here .. ".store")
local T = require(here .. ".transcripts")
local C = require(here .. ".capture")
local J = require(here .. ".jump")
local A = require(here .. ".agentsview")
local F = require(here:gsub("widgets%.bookmarks$", "") .. "scripts.lib.find_program")

math.randomseed(os.time())

-- Remember the last text the user selected in each terminal, for the bookmark
-- key (keys.lua). Rex sends selection_copied when a mouse selection ends; the
-- event carries the text, or an id to read a large selection with blob_read.
-- This must live in the plugin: rex.on in init.lua does nothing in this Rex.
if rex and rex.on then
  rex.on("com.superlogical.terminal.selection_copied", function(ctx, ev)
    local text = ev.text
    if (not text or text == "") and ev.id then
      local b = rex.block(ctx.block_id)
      local r = b and b:call("blob_read", { id = ev.id })
      if r then text = r.data or r.content end
    end
    if text and text ~= "" then S.save_selection(ctx.block_id, text, os.time()) end
  end)
end

---------------------------------------------------------------------------
-- Loading the shared file
---------------------------------------------------------------------------

-- self.cache.list holds every bookmark, newest first. It is reloaded when the
-- file changes; self.state.rev is bumped so the block redraws.
local function reload(self, force)
  local sig = S.signature()
  if not force and self.cache.sig == sig then return false end
  local list, bad = S.load()
  self.cache.list, self.cache.bad, self.cache.sig = M.sort(list), bad, sig
  self.state.rev = (self.state.rev or 0) + 1
  return true
end

local function all(self)
  if not self.cache.list then reload(self, true) end
  return self.cache.list
end

local function visible(self)
  return M.filter(all(self), self.state.query or "")
end

local function selected(self)
  local vis = visible(self)
  M.clamp_cursor(self.state, #vis)
  return vis[self.state.cursor], vis
end

-- Change the file by id: S.update reads it again under its lock, so a
-- bookmark someone else just added survives. fn(list) gets the file's list
-- and returns a result, or nil and an error. Returns the same.
local function change(self, fn)
  local result, err = S.update(fn)
  reload(self, true)
  if result ~= nil then self:emit("changed", { count = #self.cache.list }) end
  return result, err
end

local function say(self, msg) self.state.message = msg end

-- Load the bookmark's transcript neighbours for the detail view.
local function load_context(self, bm)
  self.cache.context_for = bm and bm.id
  self.cache.context = nil
  if bm then
    local ok, ctx = pcall(T.context, bm, 2)
    if ok then self.cache.context = ctx end
  end
end

local function open_detail(self, bm)
  self.state.view = "detail"
  self.state.focus_id = bm.id
  load_context(self, bm)
end

local function select_id(self, id)
  for i, bm in ipairs(visible(self)) do
    if bm.id == id then self.state.cursor = i return true end
  end
end

---------------------------------------------------------------------------
-- View
---------------------------------------------------------------------------

local tui = rex and rex.tui
local ST = tui and {
  title = tui.style{ bold = true },
  dim = tui.style{ dim = true },
  bold = tui.style{ bold = true },
  selected = tui.style{ reverse = true },
  filter = tui.style{ fg = "magenta", bold = true },
  tag = tui.style{ fg = "cyan" },
  note = tui.style{ fg = "yellow" },
  ok = tui.style{ fg = "green" },
  warn = tui.style{ fg = "yellow" },
  claude = tui.style{ fg = "yellow", bold = true },
  codex = tui.style{ fg = "green", bold = true },
  gemini = tui.style{ fg = "blue", bold = true },
  none = tui.style{ dim = true },
  you = tui.style{ fg = "cyan", bold = true },
  agent_role = tui.style{ fg = "magenta", bold = true },
  rule = tui.style{ dim = true },
} or {}

local function agent_style(a) return ST[a or "none"] or ST.none end

-- UTF-8 aware, in model.lua (and unit-tested there).
local cut, wrap = M.cut, M.wrap

local function where_line(bm)
  local parts = {}
  local agent = bm.agent and (M.AGENT_NAMES[bm.agent] or bm.agent) or "terminal"
  parts[#parts + 1] = agent
  if bm.session_label then parts[#parts + 1] = "session " .. bm.session_label end
  if bm.window_label and not bm.window_label:find("^Window %x+$") then parts[#parts + 1] = bm.window_label end
  if bm.repo or bm.cwd then parts[#parts + 1] = M.basename(bm.repo or bm.cwd) end
  return table.concat(parts, " · ")
end

local function draw_meta(frame, y, bm, now)
  local right = M.ago(bm.created_at, now) .. " ago  #" .. bm.id
  frame:print(1, y, agent_style(bm.agent)("● "), ST.bold(cut(where_line(bm), frame.width - #right - 4)))
  frame:print_right(y, ST.dim(right))
  y = y + 1
  local tags = {}
  for _, t in ipairs(bm.tags or {}) do tags[#tags + 1] = ST.tag("#" .. t) tags[#tags + 1] = " " end
  if bm.note then tags[#tags + 1] = ST.note(bm.note) end
  if #tags > 0 then frame:print(1, y, (table.unpack or unpack)(tags)) y = y + 1 end
  return y
end

local function draw_list(self, frame, now)
  local header, rest = frame:cut_top(1)
  local body, footer = rest:cut_bottom(1)
  local list = all(self)
  local vis = visible(self)
  local q = self.state.query or ""
  header:print(1, 1, ST.title("Bookmarks"), q ~= "" and ST.filter("  /" .. q) or "")
  header:print_right(1, ST.dim(q ~= "" and (#vis .. " of " .. #list) or tostring(#list)))

  -- The last message, or else the first missing program (list has them all).
  local msg = self.state.message or (self.cache.problems or {})[1]
  local main, msgrow = body, nil
  if msg then main, msgrow = body:cut_bottom(1) end
  if msgrow then msgrow:print(1, 1, ST.warn(cut(msg, msgrow.width))) end

  if #list == 0 then
    main:print(2, 2, ST.dim("No bookmarks yet."))
    main:print(2, 3, ST.dim("Select text in a terminal and press ctrl+shift+b,"))
    main:print(2, 4, ST.dim("or run scripts/bookmark.sh in the pane."))
  elseif #vis == 0 then
    main:print(2, 2, ST.dim("No bookmarks match. Press / to change the filter."))
  else
    M.clamp_cursor(self.state, #vis)
    local preview_h = main.height >= 14 and 6 or (main.height >= 9 and 4 or 0)
    local listf, prev = main, nil
    if preview_h > 0 then listf, prev = main:cut_bottom(preview_h) end
    local rows = {}
    for i, bm in ipairs(vis) do
      rows[i] = {
        ST.dim(M.ago(bm.created_at, now)),
        agent_style(bm.agent)(bm.agent or "term"),
        ST.dim(cut(M.basename(bm.repo or bm.cwd or ""), 14)),
        M.headline(bm),
      }
    end
    listf:list{ items = rows, columns = { 4, 6, { max_width = 14 }, "auto" }, selected = self.state.cursor, selected_style = ST.selected }
    if prev then
      local bm = vis[self.state.cursor]
      prev:print(1, 1, ST.rule(string.rep("─", prev.width)))
      local y = draw_meta(prev, 2, bm, now)
      for _, l in ipairs(wrap(bm.text, prev.width - 2, prev.height - y + 1)) do
        prev:print(2, y, l)
        y = y + 1
      end
    end
  end
  footer:hints{
    { key = "enter", label = "jump" },
    { key = "space", label = "view" },
    { key = "/", label = "filter" },
    { key = "e", label = "note" },
    { key = "t", label = "tags" },
    { key = "y", label = "copy" },
    { key = "d", label = "del" },
    self.cache.av_up and { key = "o", label = "agentsview" } or nil,
  }
end

local function draw_detail(self, frame, now)
  local bm = M.find(all(self), self.state.focus_id or "")
  local header, rest = frame:cut_top(1)
  local body, footer = rest:cut_bottom(1)
  header:print(1, 1, ST.title("Bookmark"), ST.dim("  #" .. tostring(self.state.focus_id)))
  footer:hints{
    { key = "enter", label = "jump" },
    { key = "esc", label = "back" },
    { key = "e", label = "note" },
    { key = "t", label = "tags" },
    { key = "y", label = "copy" },
    self.cache.av_up and { key = "o", label = "agentsview" } or nil,
  }
  if not bm then
    body:print(2, 2, ST.dim("This bookmark was deleted."))
    return
  end
  local y = 1
  if self.state.message then
    body:print(1, y, ST.warn(cut(self.state.message, body.width))) y = y + 1
  end
  y = draw_meta(body, y, bm, now)
  local w = body.width - 2
  local ctx = self.cache.context_for == bm.id and self.cache.context or nil
  if ctx then
    body:print(1, y, ST.rule("── from the transcript " .. string.rep("─", math.max(0, body.width - 23)))) y = y + 1
    for _, m in ipairs(ctx) do
      if y > body.height then break end
      local who = m.role == "user" and ST.you("you") or ST.agent_role(bm.agent or "agent")
      body:print(1, y, m.current and ST.bold("▶ ") or "  ", who)
      y = y + 1
      local max = m.current and math.max(3, body.height - y - 2) or 2
      for _, l in ipairs(wrap(m.text, w - 2, max)) do
        if y > body.height then break end
        body:print(4, y, m.current and l or ST.dim(l))
        y = y + 1
      end
    end
  else
    body:print(1, y, ST.rule("── saved text " .. string.rep("─", math.max(0, body.width - 14)))) y = y + 1
    local c = bm.context or {}
    for _, l in ipairs(c.before or {}) do
      if y > body.height then break end
      body:print(2, y, ST.dim(cut(l, w))) y = y + 1
    end
    for _, l in ipairs(wrap(bm.text, w, math.max(1, body.height - y + 1 - #(c.after or {})))) do
      if y > body.height then break end
      body:print(2, y, ST.bold(l)) y = y + 1
    end
    for _, l in ipairs(c.after or {}) do
      if y > body.height then break end
      body:print(2, y, ST.dim(cut(l, w))) y = y + 1
    end
  end
end

---------------------------------------------------------------------------
-- Actions shared by keys and methods
---------------------------------------------------------------------------

local function own_session(self)
  if self.cache.session_id == nil then
    local w = C.locate(self.id)
    self.cache.session_id = w and w.session_id or false
  end
  return self.cache.session_id or nil
end

local MODE_MESSAGES = {
  pane = "Jumped to the pane.",
  resumed = "The pane was closed, so the agent session was resumed in a new tab.",
  gone = "The session is gone. This is the saved text.",
}

local function do_jump(self, bm)
  local r = J.jump(bm, { from_session = own_session(self) })
  local msg = MODE_MESSAGES[r.mode] or ("Jump failed: " .. tostring(r.reason))
  if r.mode == "pane" and not r.scrolled then
    if r.reason then msg = msg .. " It can't scroll to the line: " .. r.reason .. "."
    elseif r.line then msg = msg .. " No Rex app is showing it, so nothing was scrolled."
    else msg = msg .. " The text is no longer in its scrollback." end
  elseif r.mode == "gone" and r.reason then
    msg = "The session is gone (" .. r.reason .. "). This is the saved text."
  end
  say(self, msg)
  if r.mode ~= "pane" then open_detail(self, bm) end
  self:emit("jumped", { id = bm.id, mode = r.mode })
  return r
end

-- Whether agentsview answers, for the "o" hint. Checked from a timer and from
-- the key, never from draw; a change redraws the block.
-- Also checks the programs the widget runs (found by absolute path: the Rex
-- service's PATH can be bare), so a missing one is said in the pane and in
-- list's problems instead of failing quietly.
local function check_programs(self)
  local p = {}
  if not A.find("curl") then p[#p + 1] = F.message("curl") .. ": agentsview can't be reached" end
  if self.cache.av_up and not A.find("xdg-open") then
    p[#p + 1] = F.message("xdg-open") .. ": o can't open agentsview in a browser"
  end
  if not F.find("sh") then p[#p + 1] = F.message("sh") .. ": transcript lookup is off (context still reads transcript files)" end
  if not F.find("git") then p[#p + 1] = F.message("git") .. ": new bookmarks don't record their repo" end
  if table.concat(p, "\n") ~= table.concat(self.cache.problems or {}, "\n") then
    self.cache.problems = p
    self.state.rev = (self.state.rev or 0) + 1
  end
  return p
end

local function check_agentsview(self)
  local base = A.base_url()
  local up = base and A.alive(base) or false
  if up ~= self.cache.av_up then
    self.cache.av_up = up
    self.state.rev = (self.state.rev or 0) + 1
  end
  check_programs(self)
  return up
end

-- Open a bookmark in agentsview: its session, at the bookmarked message.
-- Returns { url, session_id, ordinal? }, or nil and an error.
local function open_agentsview(self, bm)
  local base, err = A.base_url()
  if not base then return nil, err end
  local _, serr = A.session_id(bm)
  if serr then return nil, serr end
  if not A.find("curl") then return nil, F.message("curl") .. ", so agentsview can't be reached" end
  if not check_agentsview(self) then return nil, "agentsview isn't running at " .. base end
  local link, lerr = A.link(bm, { base = base })
  if not link then return nil, lerr end
  local ok, oerr = A.open(link.url)
  if not ok then return nil, oerr end
  return { url = link.url, session_id = link.session_id, ordinal = link.ordinal }
end

local function find_or_error(self, ref)
  reload(self)
  -- "#N" is the Nth bookmark of the last list result; anything else is an id.
  local bm, err = M.find(all(self), ref, S.last_list())
  if not bm then error(err, 0) end
  return bm
end

-- Copy text to the user's clipboard: a short-lived hidden terminal prints it
-- as an OSC 52 sequence, which the Rex app puts on its clipboard.
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(s)
  return ((s:gsub(".", function(x)
    local r, b = "", x:byte()
    for i = 8, 1, -1 do r = r .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and "1" or "0") end
    return r
  end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
    if #x < 6 then return "" end
    local c = 0
    for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0) end
    return B64:sub(c + 1, c + 1)
  end) .. ({ "", "==", "=" })[#s % 3 + 1])
end
local function copy_text(self, text)
  local session = own_session(self)
  if not session then return false, "this pane's session was not found" end
  -- No shell = "none": the terminal runs this through $SHELL -c, and sh by
  -- absolute path when it can be found (the Rex service's PATH can be bare).
  local ok, err = rex.call("session.new_split", {
    session_id = session, anchor_id = self.id, direction = "vertical", side = "after", ratio = 0.95, focus = false,
    layout = { block = { flavor = "com.superlogical.terminal.shell",
      options = { command = { F.find("sh") or "sh", "-c", 'printf "\\033]52;c;%s\\007" "$1"; sleep 1', "sh", base64(text) } } } },
  })
  if ok then return true end
  return false, err
end

---------------------------------------------------------------------------
-- Block type
---------------------------------------------------------------------------

local function move(delta)
  return function(self)
    self.state.cursor = (self.state.cursor or 1) + delta
    M.clamp_cursor(self.state, #visible(self))
    self.state.message = nil
  end
end

local function current(self)
  if self.state.view == "detail" then return (M.find(all(self), self.state.focus_id or "")) end
  return (selected(self))
end

local function edit_key(field)
  return function(self)
    local bm = current(self)
    if not bm then return end
    local value = field == "note" and (bm.note or "") or table.concat(bm.tags or {}, " ")
    local text = self:input{ title = field == "note" and "Note" or "Tags (space separated)", value = value }
    if text == nil then return end
    local _, err = change(self, function(list) return M.edit(list, bm.id, { [field] = text }) end)
    if err then say(self, "Not saved: " .. err) end
  end
end

function M.declare()
  rex.block_type{
    name = "com.agentwidgets.bookmarks.bookmarks",
    title = "Bookmarks",
    description = "Bookmarks of places in terminals, such as something a coding agent (Claude Code, Codex, Gemini) said, shared by every session. Use it to save a passage the user or you will want to come back to, and to jump back to it later: the pane if it is still open, or a resumed agent session if it was closed. To read a whole Claude Code session or search across sessions, open the bookmark in agentsview (open_agentsview).",
    options = { query = "string?", view = "string?", id = "string?" },

    create = function(self)
      -- create runs again on restore; the list itself is in the shared file.
      self.state.query = self.state.query or self.options.query or ""
      self.state.cursor = self.state.cursor or 1
      self.state.view = self.state.view or "list"
      if self.options.view == "context" and self.options.id and not self.state.opened then
        self.state.opened = true
        self.state.view = "detail"
        self.state.focus_id = self.options.id
      end
      reload(self, true)
      if self.state.view == "detail" then
        local bm = M.find(all(self), self.state.focus_id or "")
        load_context(self, bm)
      end
      local function tick() reload(self) end
      if self.every then self:every(1, tick) end
      -- The "o" hint shows only while agentsview answers.
      local function av() check_agentsview(self) end
      if self.after then self:after(0.2, av) end
      if self.every then self:every(15, av) end
    end,

    draw = function(self, frame)
      local now = os.time()
      if self.state.view == "detail" then draw_detail(self, frame, now) else draw_list(self, frame, now) end
    end,

    keys = {
      j = move(1), down = move(1),
      k = move(-1), up = move(-1),
      g = function(self) self.state.cursor = 1 end,
      ["shift+g"] = function(self) self.state.cursor = #visible(self) end,
      r = function(self) reload(self, true) say(self, "Reloaded.") end,
      enter = function(self)
        local bm = current(self)
        if not bm then return end
        do_jump(self, bm)
      end,
      space = function(self)
        if self.state.view == "detail" then self.state.view = "list" self.state.message = nil return end
        local bm = selected(self)
        if bm then open_detail(self, bm) end
      end,
      v = function(self)
        if self.state.view == "detail" then self.state.view = "list" return end
        local bm = selected(self)
        if bm then open_detail(self, bm) end
      end,
      escape = function(self)
        self.state.message = nil
        if self.state.view == "detail" then
          self.state.view = "list"
          if self.state.focus_id then select_id(self, self.state.focus_id) end
        elseif (self.state.query or "") ~= "" then
          self.state.query = ""
        end
      end,
      ["/"] = function(self)
        local q = self:input{ title = "Filter (words, tag:x, agent:x, repo:x)", value = self.state.query or "" }
        if q == nil then return end
        self.state.query = M.trim(q)
        self.state.cursor = 1
        self.state.view = "list"
      end,
      e = edit_key("note"),
      t = edit_key("tags"),
      d = function(self)
        local bm = current(self)
        if not bm then return end
        local a = self:input{ title = "Delete this bookmark? Type y" }
        if a and a:lower():sub(1, 1) == "y" then
          local _, err = change(self, function(list) return M.remove(list, bm.id) end)
          self.state.view = "list"
          say(self, err and ("Not deleted: " .. err) or ("Deleted #" .. bm.id .. "."))
        end
      end,
      o = function(self)
        local bm = current(self)
        if not bm then return end
        local r, err = open_agentsview(self, bm)
        if not r then say(self, err)
        elseif r.ordinal then say(self, "Opened in agentsview at message " .. r.ordinal .. ".")
        else say(self, "Opened the session in agentsview. It doesn't have this message, so it opens at the top.") end
      end,
      y = function(self)
        local bm = current(self)
        if not bm then return end
        local ok, err = copy_text(self, bm.text)
        if ok then say(self, "Copied the text to the clipboard.")
        else say(self, "Could not copy: " .. tostring(err)) end
      end,
    },

    methods = {
      add = {
        description = "Bookmark a terminal: the given text (or, without text, the bottom of its screen), with where it is and which coding agent session runs there. block_id is the terminal, such as $REX_BLOCK. Returns the bookmark with its id.",
        args = { block_id = "string", text = "string?", note = "string?", tags = "any?", lines = "integer?" },
        run = function(self, a)
          local bm = C.add{ block_id = a.block_id, text = a.text, note = a.note, tags = a.tags, lines = a.lines,
            source = a.text and "agent" or nil }
          reload(self, true)
          self.state.query = ""
          select_id(self, bm.id)
          self:emit("changed", { count = #all(self) })
          return bm
        end,
      },
      list = {
        description = "List bookmarks, newest first, optionally filtered by query (words match text, note, tags, labels and folder; tag:x, agent:x and repo:x narrow by field). Returns { count, bookmarks }, each with its index. After a list, #N names its Nth bookmark in get, jump, edit and remove.",
        args = { query = "string?", limit = "integer?" },
        run = function(self, a)
          reload(self)
          local vis = M.filter(all(self), a.query or "")
          local out, ids = {}, {}
          for i, bm in ipairs(vis) do
            if a.limit and i > a.limit then break end
            out[#out + 1] = M.public(bm, i)
            ids[#ids + 1] = bm.id
          end
          S.save_last_list(ids)
          return { count = #vis, bookmarks = out, problems = check_programs(self), programs = A.programs() }
        end,
      },
      get = {
        description = "Return one bookmark (id: its id, a unique id prefix, or #N from the last list), with its transcript context when the agent's transcript is on disk.",
        args = { id = "string" },
        run = function(self, a)
          local bm = M.public(find_or_error(self, a.id))
          local ok, ctx = pcall(T.context, bm, 2)
          if ok then bm.transcript_context = ctx end
          return bm
        end,
      },
      jump = {
        description = "Jump to a bookmark (id, or #N from the last list): focus its pane, or resume its agent session in a new tab if the pane is closed. Returns { mode = pane | resumed | gone, ... }.",
        args = { id = "string" },
        run = function(self, a)
          local bm = find_or_error(self, a.id)
          return do_jump(self, bm)
        end,
      },
      remove = {
        description = "Delete a bookmark (id, or #N from the last list). Returns the deleted bookmark.",
        args = { id = "string" },
        run = function(self, a)
          local bm = find_or_error(self, a.id)
          local r, err = change(self, function(list) return M.remove(list, bm.id) end)
          if r == nil then error(err, 0) end
          return r
        end,
      },
      edit = {
        description = "Change a bookmark's (id, or #N from the last list) note and/or tags (a list, or words separated by spaces or commas). Returns the bookmark.",
        args = { id = "string", note = "string?", tags = "any?" },
        run = function(self, a)
          local bm = find_or_error(self, a.id)
          local r, err = change(self, function(list) return M.edit(list, bm.id, { note = a.note, tags = a.tags }) end)
          if r == nil then error(err, 0) end
          return r
        end,
      },
      set_filter = {
        description = "Filter the list the user sees (empty shows all). Changes only the view.",
        args = { query = "string?" },
        run = function(self, a)
          self.state.query = M.trim(a.query or "")
          self.state.cursor = 1
          self.state.view = "list"
          return { query = self.state.query, count = #visible(self) }
        end,
      },
      open_agentsview = {
        description = "Open a Claude Code bookmark (id, or #N from the last list) in agentsview, the local web UI for reading and searching agent sessions: its session, scrolled to the bookmarked message. Fails when agentsview isn't running. Returns { url, session_id, ordinal? }.",
        args = { id = "string" },
        run = function(self, a)
          local bm = find_or_error(self, a.id)
          local r, err = open_agentsview(self, bm)
          if not r then error(err, 0) end
          return r
        end,
      },
      show = {
        description = "Open one bookmark (id, or #N from the last list) in the pane, with its saved text or transcript context; without id, go back to the list.",
        args = { id = "string?" },
        run = function(self, a)
          if not a.id then self.state.view = "list" return { view = "list" } end
          local bm = find_or_error(self, a.id)
          open_detail(self, bm)
          return { view = "detail", id = bm.id }
        end,
      },
    },

    events = {
      changed = { count = "integer" },
      jumped = { id = "string", mode = "string" },
    },
  }
end

if rex and rex.block_type then M.declare() end

return M
