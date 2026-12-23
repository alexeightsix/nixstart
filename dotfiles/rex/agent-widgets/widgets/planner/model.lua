-- Project planner model: PROJECT.md parsing and line-preserving edits, the
-- agent session log, and item identity across reloads. Pure functions with no
-- Rex calls, so tests/model_test.lua can run them anywhere Lua 5.1 runs.
--
-- The item list in the state has the same shape as the checklist's
-- ({ id, text, status, done } plus file positions), so the checklist model's
-- lookup, counting, filter and cursor functions work on it unchanged. They are
-- re-exported from here.
--
-- PROJECT.md format (see README.md):
--   # Title                 first level-1 heading: the plan's title
--   ## Section              any other heading: a section
--   - [ ] todo item         GitHub task-list items; * and + bullets and
--   - [~] doing item        "1." numbers work too, at any indent
--   - [!] blocked item
--   - [x] done item         (X too)
-- Everything else (prose, code blocks, tables) is kept as it is and ignored.

-- The checklist model sits in ../checklist, whatever prefix this repo is
-- loaded under (widgets.* here, agentwidgets.widgets.* when installed).
-- require passes our module name as `...`, so use it. Our source path is
-- absolute when installed, which loses the prefix.
local name = select(1, ...)
local cl_name
if type(name) == "string" and name:match("planner%.model$") then
  cl_name = name:gsub("planner%.model$", "checklist.model")
else
  cl_name = "widgets.checklist.model"
end
local CL = require(cl_name)

local M = {}

M.STATUSES = { "todo", "doing", "blocked", "done" }
M.MARK_STATUS = { [" "] = "todo", ["~"] = "doing", ["!"] = "blocked", ["x"] = "done", ["X"] = "done" }
M.STATUS_MARK = { todo = " ", doing = "~", blocked = "!", done = "x" }

-- Reused from the checklist model: they only need state.items, state.statuses,
-- state.filter and state.cursor.
for _, name in ipairs({ "find", "counts", "status_counts", "visible", "at_cursor", "clamp_cursor",
                        "set_filter", "cycle_filter", "done_status", "trim" }) do
  M[name] = CL[name]
end
local trim = CL.trim

---------------------------------------------------------------------------
-- Parsing
---------------------------------------------------------------------------

local function split_lines(text)
  local lines = {}
  local trailing = text:sub(-1) == "\n"
  local body = trailing and text:sub(1, -2) or text
  if body == "" and not trailing then return lines, false end
  local start = 1
  while true do
    local nl = body:find("\n", start, true)
    if not nl then lines[#lines + 1] = body:sub(start) break end
    lines[#lines + 1] = body:sub(start, nl - 1)
    start = nl + 1
  end
  return lines, trailing
end

-- Match a task-list line. Returns indent, mark position, mark, text start,
-- text (without trailing spaces or \r); or nil.
local function match_task(line)
  local indent, bullet, sp, mark, sp2 = line:match("^(%s*)([-*+])(%s+)%[([ xX~!])%]()")
  if not indent then
    indent, bullet, sp, mark, sp2 = line:match("^(%s*)(%d+[.)])(%s+)%[([ xX~!])%]()")
  end
  if not indent then return nil end
  local mark_pos = #indent + #bullet + #sp + 2
  local rest = line:sub(sp2)
  local gap = rest:match("^%s+")
  if not gap then
    if rest:gsub("\r$", "") ~= "" then return nil end   -- "- [x]foo" isn't a task
    gap = ""
  end
  local text_start = sp2 + #gap
  local text = line:sub(text_start):gsub("%s+$", "")
  return indent, mark_pos, mark, text_start, text
end
M.match_task = match_task

local function heading(line)
  local hashes, title = line:match("^(#+)%s+(.-)%s*$")
  if not hashes or #hashes > 6 then return nil end
  title = title:gsub("%s+#+$", "")
  return #hashes, title
end

-- Parse PROJECT.md text into a doc:
--   { lines, trailing_newline, title, sections = { { title, level, line } },
--     items = { { line, indent, depth, mark_pos, text_start, text, status, done, section } } }
function M.parse(text)
  text = text or ""
  local lines, trailing = split_lines(text)
  local doc = { lines = lines, trailing_newline = trailing, sections = {}, items = {} }
  local fence, section = nil, nil
  local indents = {}
  for n, line in ipairs(lines) do
    local f = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if fence then
      if f and f:sub(1, 1) == fence:sub(1, 1) and #f >= #fence then fence = nil end
    elseif f then
      fence = f
    else
      local level, title = heading(line)
      if level then
        if level == 1 and doc.title == nil and #doc.items == 0 and #doc.sections == 0 then
          doc.title = title
          doc.title_line = n
        else
          section = title
          doc.sections[#doc.sections + 1] = { title = title, level = level, line = n }
        end
      else
        local indent, mark_pos, mark, text_start, t = match_task(line)
        if indent and t ~= "" then
          local status = M.MARK_STATUS[mark]
          indents[#indent] = true
          doc.items[#doc.items + 1] = {
            line = n, indent = indent, mark_pos = mark_pos, text_start = text_start,
            text = t, status = status, done = status == "done", section = section or "",
          }
        end
      end
    end
  end
  -- depth: the rank of each item's indent width among the indents used.
  local widths = {}
  for w in pairs(indents) do widths[#widths + 1] = w end
  table.sort(widths)
  local rank = {}
  for i, w in ipairs(widths) do rank[w] = i - 1 end
  for _, it in ipairs(doc.items) do it.depth = rank[#it.indent] or 0 end
  return doc
end

function M.serialize(doc)
  local s = table.concat(doc.lines, "\n")
  if doc.trailing_newline then s = s .. "\n" end
  return s
end

---------------------------------------------------------------------------
-- Edits: each changes doc.lines and touches only the lines it must.
-- Callers re-parse afterwards.
---------------------------------------------------------------------------

function M.edit_status(doc, item, status)
  local mark = M.STATUS_MARK[status]
  if not mark then return nil, "unknown status " .. string.format("%q", tostring(status)) .. "; use one of: " .. table.concat(M.STATUSES, ", ") end
  local line = doc.lines[item.line]
  local cur = line:sub(item.mark_pos, item.mark_pos)
  -- Keep an existing "X" when the status stays done.
  if not (status == "done" and (cur == "x" or cur == "X")) then
    doc.lines[item.line] = line:sub(1, item.mark_pos - 1) .. mark .. line:sub(item.mark_pos + 1)
  end
  return true
end

function M.edit_text(doc, item, text)
  text = trim((tostring(text or ""):gsub("[\r\n]+", " ")))
  if text == "" then return nil, "edit needs new_text" end
  local line = doc.lines[item.line]
  local cr = line:sub(-1) == "\r" and "\r" or ""
  doc.lines[item.line] = line:sub(1, item.text_start - 1) .. text .. cr
  return true
end

function M.remove_line(doc, item)
  table.remove(doc.lines, item.line)
  return true
end

-- Find a section by its exact name (surrounding spaces ignored). No prefix
-- or case-insensitive matching: `add` with a name that isn't there creates
-- that section, rather than putting the task in a section that only looks
-- similar ("Build" must not land in "Build tooling").
function M.find_section(doc, name)
  local want = trim(name)
  for i, s in ipairs(doc.sections) do if s.title == want then return i, s end end
  return nil, "no section " .. string.format("%q", want)
end

-- The line a section ends on (the line before the next heading of the same or
-- a higher level, or the last line).
local function section_end(doc, idx)
  local s = doc.sections[idx]
  for k = idx + 1, #doc.sections do
    if doc.sections[k].level <= s.level then return doc.sections[k].line - 1 end
  end
  return #doc.lines
end

-- The line a section's own text ends on: the line before the next heading of
-- any level, so its subsections are left out.
local function section_own_end(doc, idx)
  local nxt = doc.sections[idx + 1]
  return nxt and nxt.line - 1 or #doc.lines
end

-- Is this line part of a list item block (an item, or its indented continuation)?
local function list_continues(line)
  return line ~= nil and (line:match("^%s*[-*+]%s") or line:match("^%s*%d+[.)]%s") or line:match("^%s+%S"))
end

-- Add an item. args: text, status (default todo), section (name; created at
-- the end if missing), after (an item: insert right after it, at its indent).
-- With no section or after, it goes after the last item of the last section
-- that has items, or at the end. Returns the new line number.
function M.insert_item(doc, args)
  local text = trim((tostring(args.text or ""):gsub("[\r\n]+", " ")))
  if text == "" then return nil, "an item needs non-empty text" end
  local status = args.status or "todo"
  local mark = M.STATUS_MARK[status]
  if not mark then return nil, "unknown status " .. string.format("%q", tostring(status)) .. "; use one of: " .. table.concat(M.STATUSES, ", ") end
  local cr = (doc.lines[1] or ""):sub(-1) == "\r" and "\r" or ""
  local function line_for(indent, bullet)
    return (indent or "") .. (bullet or "-") .. " [" .. mark .. "] " .. text .. cr
  end
  -- The bullet for a new item next to `it`: the same "-", "*" or "+", or for
  -- a numbered list the next number after `last` (default `it`), with the
  -- same "." or ")".
  local function bullet_of(it, last)
    local line = doc.lines[it.line]
    local b = line:match("^%s*([-*+])")
    if b then return b end
    local delim = line:match("^%s*%d+([.)])")
    if delim then
      local n = tonumber(doc.lines[(last or it).line]:match("^%s*(%d+)[.)]")) or 0
      return tostring(n + 1) .. delim
    end
    return "-"
  end

  -- After a given item, skipping its nested children.
  if args.after then
    local it = args.after
    local at = it.line
    while doc.lines[at + 1] and doc.lines[at + 1]:match("^(%s*)") ~= nil and
          #doc.lines[at + 1]:match("^(%s*)") > #it.indent and doc.lines[at + 1]:match("%S") do
      at = at + 1
    end
    table.insert(doc.lines, at + 1, line_for(it.indent, bullet_of(it)))
    return at + 1
  end

  local sec_idx
  if args.section and trim(args.section) ~= "" then
    local i, err = M.find_section(doc, args.section)
    if not i then
      -- A new section at the end of the file.
      local level = (doc.sections[1] and doc.sections[1].level) or 2
      if #doc.lines > 0 and trim(doc.lines[#doc.lines]) ~= "" then doc.lines[#doc.lines + 1] = cr end
      doc.lines[#doc.lines + 1] = string.rep("#", level) .. " " .. trim(args.section) .. cr
      doc.lines[#doc.lines + 1] = cr
      doc.lines[#doc.lines + 1] = line_for("", "-")
      doc.trailing_newline = true
      return #doc.lines
    end
    sec_idx = i
  end

  -- Items in the target scope: a section's own lines, or the whole file.
  local first, last
  if sec_idx then
    -- Only the section's own items: a task added to "## Build" must not land
    -- under its "### Backend" subsection.
    first, last = doc.sections[sec_idx].line, section_own_end(doc, sec_idx)
  else
    -- Default: the section of the last item, else the end of the file.
    local lastit = doc.items[#doc.items]
    if lastit then
      first, last = 1, #doc.lines
      for k, s in ipairs(doc.sections) do
        if s.line < lastit.line then first, last = s.line, section_end(doc, k) end
      end
    end
  end

  if first then
    local top
    for _, it in ipairs(doc.items) do
      if it.line > first and it.line <= last then
        if not top or #it.indent < #top.indent then top = it end
      end
    end
    local lastline, last_top
    for _, it in ipairs(doc.items) do
      if it.line > first and it.line <= last then
        lastline = it.line
        if #it.indent == #top.indent then last_top = it end
      end
    end
    if lastline then
      local at = lastline
      while at < last and list_continues(doc.lines[at + 1]) and trim(doc.lines[at + 1]) ~= "" do at = at + 1 end
      table.insert(doc.lines, at + 1, line_for(top.indent, bullet_of(top, last_top)))
      return at + 1
    end
    if sec_idx then
      -- An empty section: right below its heading and any prose/blank lines,
      -- before the next heading.
      local at = first
      while at < last and trim(doc.lines[at + 1]) ~= "" do at = at + 1 end
      if at == first then
        table.insert(doc.lines, at + 1, cr)
        at = at + 1
      end
      table.insert(doc.lines, at + 1, line_for("", "-"))
      return at + 1
    end
  end

  -- No items and no section: append at the end of the file.
  if #doc.lines > 0 and trim(doc.lines[#doc.lines]) ~= "" and not match_task(doc.lines[#doc.lines]) then
    doc.lines[#doc.lines + 1] = cr
  end
  doc.lines[#doc.lines + 1] = line_for("", "-")
  doc.trailing_newline = true
  return #doc.lines
end

---------------------------------------------------------------------------
-- State: items with stable ids across reloads
---------------------------------------------------------------------------

-- Copy a parsed doc into the state, keeping each item's id when the same item
-- is still there: matched first by section and text, then by text, then by
-- line. New items get new ids.
function M.apply(state, doc)
  local old = state.items or {}
  local used = {}
  local function take(pred)
    for k, o in ipairs(old) do
      if not used[k] and pred(o) then used[k] = true return o.id end
    end
  end
  state.next_id = state.next_id or 1
  local items = {}
  local pending = {}
  for i, it in ipairs(doc.items) do
    local id = take(function(o) return o.text == it.text and o.section == it.section end)
    items[i] = {
      id = id, text = it.text, status = it.status, done = it.done, line = it.line,
      section = it.section, depth = it.depth,
    }
    if not id then pending[#pending + 1] = i end
  end
  local rest = {}
  for _, i in ipairs(pending) do
    local it = items[i]
    it.id = take(function(o) return o.text == it.text end)
    if not it.id then rest[#rest + 1] = i end
  end
  for _, i in ipairs(rest) do
    local it = items[i]
    it.id = take(function(o) return o.line == it.line end)
    if not it.id then
      it.id = state.next_id
      state.next_id = state.next_id + 1
    end
  end
  state.items = items
  state.statuses = { "todo", "doing", "blocked", "done" }
  state.title = doc.title or state.default_title or "PROJECT.md"
  local secs = {}
  for i, s in ipairs(doc.sections) do secs[i] = s.title end
  state.sections = secs
  state.cursor = state.cursor or 1
  CL.clamp_cursor(state)
  return state
end

function M.snapshot(state)
  local done, total = CL.counts(state)
  local items = {}
  for i, it in ipairs(state.items) do
    items[i] = { id = it.id, index = i, text = it.text, status = it.status, done = it.done,
                 section = it.section, line = it.line, depth = it.depth }
  end
  local secs = {}
  for i, s in ipairs(state.sections or {}) do secs[i] = s end
  return {
    path = state.path, title = state.title, done = done, total = total, items = items,
    sections = secs, statuses = { "todo", "doing", "blocked", "done" },
    counts = CL.status_counts(state), filter = state.filter or "all",
    error = state.error,
  }
end

---------------------------------------------------------------------------
-- Agent session log (.project-log.jsonl beside the plan)
---------------------------------------------------------------------------

M.LOG_NAME = ".project-log.jsonl"
M.AGENTS = { claude = "Claude Code", codex = "Codex", gemini = "Gemini" }

function M.log_path(plan_path)
  local dir = plan_path:match("^(.*)/[^/]*$") or "."
  return dir .. "/" .. M.LOG_NAME
end

-- Parse JSON lines with `decode` (rex.json.decode), newest first, at most
-- `limit` entries. Bad lines are skipped.
function M.parse_log(text, decode, limit)
  local out = {}
  for line in (text or ""):gmatch("[^\n]+") do
    if line:match("%S") then
      local ok, e = pcall(decode, line)
      if ok and type(e) == "table" and type(e.session_id) == "string" then
        out[#out + 1] = {
          time = e.time, ts = tonumber(e.ts), agent = e.agent or "claude", session_id = e.session_id,
          session_name = e.session_name or "", parent = e.parent or "user", cwd = e.cwd or "",
          event = e.event or "started", transcript = e.transcript,
        }
      end
    end
  end
  local rev = {}
  for i = #out, 1, -1 do
    rev[#rev + 1] = out[i]
    if limit and #rev >= limit then break end
  end
  return rev
end

-- "12s", "5m", "3h", "2d" ago.
function M.ago(ts, now)
  if not ts then return "?" end
  local d = math.max(0, math.floor(now - ts))
  if d < 60 then return d .. "s" end
  if d < 3600 then return math.floor(d / 60) .. "m" end
  if d < 86400 then return math.floor(d / 3600) .. "h" end
  return math.floor(d / 86400) .. "d"
end

function M.short_id(id)
  return (id or ""):sub(1, 8)
end

-- Session ids go into a shell command line and into find/grep argv, so allow
-- only safe characters, and no leading "-" (it would be read as a flag, e.g.
-- "claude --resume --dangerously-skip-permissions").
function M.safe_id(id)
  return type(id) == "string" and id:match("^[%w][%w%-_.]*$") ~= nil
end

-- How to resume a logged session: { argv for a shell -c, cwd } or nil, err.
function M.resume_command(entry)
  if not M.safe_id(entry.session_id) then return nil, "bad session id" end
  local id = entry.session_id
  local cmd
  if entry.agent == "claude" then cmd = "claude --resume " .. id
  elseif entry.agent == "codex" then cmd = "codex resume " .. id
  elseif entry.agent == "gemini" then cmd = "gemini --resume " .. id
  else return nil, "can't resume a " .. tostring(entry.agent) .. " session" end
  return { command = cmd, cwd = entry.cwd ~= "" and entry.cwd or nil }
end

-- Where a session's file may be: a direct path (the logged transcript) and a
-- `find` invocation to search for it.
-- The logged transcript counts only if its path names the session id, so a
-- doctored log can't point "exists" at any file.
function M.session_locator(entry, home)
  local id = entry.session_id
  if not M.safe_id(id) then return nil, nil end
  local transcript = entry.transcript
  if type(transcript) ~= "string" or not transcript:find(id, 1, true) then transcript = nil end
  if entry.agent == "claude" then
    return transcript, { "find", home .. "/.claude/projects", "-maxdepth", "2", "-name", id .. ".jsonl", "-print", "-quit" }
  elseif entry.agent == "codex" then
    return transcript, { "find", home .. "/.codex/sessions", "-name", "*" .. id .. "*.jsonl", "-print", "-quit" }
  elseif entry.agent == "gemini" then
    return transcript, { "grep", "-rlF", "--include=*.json", id, home .. "/.gemini/tmp" }
  end
  return nil, nil
end

M.trim = trim
return M
