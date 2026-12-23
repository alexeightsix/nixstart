-- Bookmarks model: pure functions with no Rex calls and no file access, so
-- they can be unit-tested anywhere Lua 5.1 runs (see tests/model_test.lua).
--
-- A bookmark is a plain table, stored as one JSON line in the bookmarks file:
--
--   { id, created_at (unix seconds), text, context = { before = {..}, after = {..} },
--     note, tags = { .. },
--     session_id, session_label, window_id, window_label, block_id, block_label, title,
--     line (0-based row from the top of the scrollback), rows (rows when saved),
--     cwd, repo (git top-level folder, or cwd),
--     agent = "claude" | "codex" | "gemini" | nil, agent_session (its session ID),
--     resume = { "claude", "--resume", ID, ... } (the command Rex would resume it with),
--     transcript = path, message_id, message_index, source = "selection" | "screen" | "agent" }
--
-- The widget keeps the list newest first; `cursor` indexes the filtered list.

local M = {}

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end
M.trim = trim

local function lower(s) return tostring(s or ""):lower() end

-- Collapse runs of whitespace to one space and trim.
function M.squash(s)
  return trim((tostring(s or ""):gsub("%s+", " ")))
end

-- Split text into lines, keeping empty ones.
function M.lines(s)
  local out = {}
  s = tostring(s or "")
  if s == "" then return out end
  for line in (s .. "\n"):gmatch("(.-)\r?\n") do out[#out + 1] = line end
  return out
end

-- Box-drawing, block and similar decoration bytes that TUIs draw around text.
-- They are multibyte UTF-8, so strip any sequence starting with E2 94..E2 97
-- (U+2500..U+25FF) plus common bullets.
local DECOR = { "\226\148[\128-\191]", "\226\149[\128-\191]", "\226\150[\128-\191]", "\226\151[\128-\191]",
  "\226\143[\128-\191]", "\226\156[\128-\191]", "\226\157[\128-\191]", "\226\128\162", "\194\183" }
function M.undecorate(s)
  s = tostring(s or "")
  for _, p in ipairs(DECOR) do s = s:gsub(p, " ") end
  return s
end

-- Is a terminal line only decoration or space?
function M.blank(s)
  return M.squash(M.undecorate(s)) == ""
end

---------------------------------------------------------------------------
-- Finding text in a terminal's lines
---------------------------------------------------------------------------

-- The line of `text` to search for: its longest line once decoration is gone.
function M.key_line(text)
  local best = ""
  for _, l in ipairs(M.lines(text)) do
    local s = M.squash(M.undecorate(l))
    if #s > #best then best = s end
  end
  return best
end

-- Find where `text` sits in `lines` (a terminal's rows, top of scrollback first).
-- Returns the 0-based row of text's first line, or nil. Matches the last
-- occurrence, since a bookmark is usually of something recent.
function M.find_line(lines, text)
  local tl = M.lines(text)
  -- Use the first non-blank line of the text as the anchor and the key line
  -- (longest) as a fallback, so a partial first line still matches.
  local first, first_k
  for k, l in ipairs(tl) do
    local s = M.squash(M.undecorate(l))
    if s ~= "" then first, first_k = s, k break end
  end
  if not first then return nil end
  local function scan(needle, offset)
    for i = #lines, 1, -1 do
      local row = M.squash(M.undecorate(lines[i]))
      if row ~= "" and row:find(needle, 1, true) then return math.max(i - 1 - offset, 0) end
    end
  end
  local r = scan(first, 0)
  if r then return r end
  -- A selection that starts mid-line: its first line is a suffix of the row,
  -- which find() already handles. Try the key line next.
  local key = M.key_line(text)
  for k, l in ipairs(tl) do
    if M.squash(M.undecorate(l)) == key then return scan(key, k - first_k) end
  end
end

-- Lines around row `row` (0-based): up to n non-blank lines before and after.
function M.context(lines, row, height, n)
  n = n or 3
  local before, after = {}, {}
  local i = row -- 1-based index of the line just above
  while i >= 1 and #before < n do
    if not M.blank(lines[i]) then table.insert(before, 1, trim(lines[i])) end
    i = i - 1
  end
  i = row + (height or 1) + 1
  while i <= #lines and #after < n do
    if not M.blank(lines[i]) then after[#after + 1] = trim(lines[i]) end
    i = i + 1
  end
  return { before = before, after = after }
end

-- With nothing selected, bookmark the bottom of the live screen: up to n
-- non-blank lines ending at the cursor row (1-based in `screen`), or at the
-- last non-blank line. Returns text, first row (1-based within screen).
function M.screen_snippet(screen, cursor_row, n)
  n = n or 6
  local last = cursor_row or #screen
  if last > #screen then last = #screen end
  while last >= 1 and M.blank(screen[last]) do last = last - 1 end
  local out, first = {}, last
  local i = last
  while i >= 1 and #out < n do
    if not M.blank(screen[i]) then table.insert(out, 1, (screen[i]:gsub("%s+$", ""))) first = i end
    i = i - 1
  end
  if #out == 0 then return "", nil end -- a blank screen: nothing to bookmark
  return table.concat(out, "\n"), first
end

---------------------------------------------------------------------------
-- Coding agents
---------------------------------------------------------------------------

M.AGENTS = { "claude", "codex", "gemini" }
M.AGENT_NAMES = { claude = "Claude Code", codex = "Codex", gemini = "Gemini" }

local function agent_of_name(name)
  name = lower(name):gsub("^.*/", ""):gsub("^%.", ""):gsub("%-wrapped$", "")
  for _, a in ipairs(M.AGENTS) do
    if name == a or name:find("^" .. a .. "[%-_%.]") then return a end
  end
  if name:find("gemini", 1, true) then return "gemini" end
end
M.agent_of_name = agent_of_name

local function value_after(cmd, flags)
  for i, v in ipairs(cmd) do
    for _, f in ipairs(flags) do
      if v == f and cmd[i + 1] then return cmd[i + 1] end
      if v:sub(1, #f + 1) == f .. "=" then return v:sub(#f + 2) end
    end
  end
end

-- The session ID inside a resume command, per agent. Only plain IDs: they
-- are joined into transcript paths, so nothing with "/" or a leading "-".
local session_from_command
function M.session_from_command(agent, cmd)
  local id = session_from_command(agent, cmd)
  if type(id) == "string" and id:match("^[%w][%w%-_.]*$") then return id end
end
function session_from_command(agent, cmd)
  if type(cmd) ~= "table" then return nil end
  if agent == "claude" then
    return value_after(cmd, { "--resume", "-r", "--session-id" })
  elseif agent == "codex" then
    for i, v in ipairs(cmd) do
      if v == "resume" and cmd[i + 1] and cmd[i + 1]:sub(1, 1) ~= "-" then return cmd[i + 1] end
    end
  elseif agent == "gemini" then
    return value_after(cmd, { "--resume", "-r" })
  end
end

-- Work out which agent runs in a terminal from what Rex reports about it:
--   info.records  program_resume_records().records (Claude and Codex report these)
--   info.process  process() result: { foreground = { name, path, argv0, cwd }, child = ... }
-- Returns { agent, agent_session, resume, cwd } with what it could find.
function M.detect_agent(info)
  info = info or {}
  local out = {}
  local records = info.records or {}
  -- Any program in a terminal can print an OSC 7577 record, and a jump runs
  -- the recorded command. So use only records Rex marked trusted (its trust
  -- rules matched the reporting process), whose command starts with that
  -- agent: never replay what `cat evil.txt` or a script planted.
  local usable = {}
  for _, r in ipairs(records) do
    local cmd = r.command
    if r.trusted == true and type(cmd) == "table" and type(cmd[1]) == "string"
        and agent_of_name(r.program) and agent_of_name(cmd[1]) == agent_of_name(r.program) then
      usable[#usable + 1] = r
    end
  end
  local rec
  for _, r in ipairs(usable) do if r.chosen then rec = r end end
  rec = rec or usable[1]
  if rec then
    local a = agent_of_name(rec.program)
    if a then
      out.agent = a
      out.resume = rec.command
      out.agent_session = M.session_from_command(a, rec.command)
      out.cwd = rec.cwd
    end
  end
  local p = info.process or {}
  for _, proc in ipairs({ p.foreground or {}, p.child or {} }) do
    if not out.agent then
      out.agent = agent_of_name(proc.name) or agent_of_name(proc.argv0) or agent_of_name(proc.path)
      -- gemini runs under node: look at the arguments too.
      if not out.agent and type(proc.argv) == "table" then
        for _, a in ipairs(proc.argv) do
          if lower(a):find("gemini", 1, true) then out.agent = "gemini" end
        end
      end
    end
    out.cwd = out.cwd or proc.cwd
  end
  return out
end

-- The command that resumes a bookmark's agent session, or nil.
function M.resume_command(bm)
  if type(bm.resume) == "table" and #bm.resume > 0 then return bm.resume end
  local id = bm.agent_session
  if not id or id == "" then return nil end
  if bm.agent == "claude" then return { "claude", "--resume", id }
  elseif bm.agent == "codex" then return { "codex", "resume", id }
  elseif bm.agent == "gemini" then return { "gemini", "--resume", id }
  end
end

-- Claude Code keeps transcripts in ~/.claude/projects/<slug>/, where the slug
-- is the working directory with every character but letters and digits
-- turned into "-".
function M.claude_slug(cwd)
  return (tostring(cwd or ""):gsub("[^%w]", "-"))
end

---------------------------------------------------------------------------
-- Transcripts: decoded records -> messages { id, role, text, index }
---------------------------------------------------------------------------

local function content_text(c)
  if type(c) == "string" then return c end
  if type(c) ~= "table" then return "" end
  local parts = {}
  for _, p in ipairs(c) do
    if type(p) == "string" then parts[#parts + 1] = p
    elseif type(p) == "table" and type(p.text) == "string"
      and (p.type == nil or p.type == "text" or p.type == "output_text" or p.type == "input_text") then
      parts[#parts + 1] = p.text
    end
  end
  return table.concat(parts, "\n")
end
M.content_text = content_text

-- One decoded line of a Claude Code transcript (.jsonl).
function M.claude_message(rec, index)
  if type(rec) ~= "table" or (rec.type ~= "user" and rec.type ~= "assistant") then return nil end
  local msg = rec.message or {}
  local text = content_text(msg.content)
  if trim(text) == "" then return nil end
  return { id = rec.uuid, role = rec.type, text = text, index = index, session = rec.sessionId }
end

-- One decoded line of a Codex rollout (.jsonl).
function M.codex_message(rec, index)
  if type(rec) ~= "table" then return nil end
  local p = rec.payload
  if type(p) ~= "table" then return nil end
  if rec.type == "session_meta" then return nil end
  if rec.type == "response_item" and p.type == "message" and (p.role == "assistant" or p.role == "user") then
    local text = content_text(p.content)
    if trim(text) == "" or text:find("^<environment_context>") or text:find("^<user_instructions>") then return nil end
    return { id = p.id or tostring(index), role = p.role, text = text, index = index }
  end
end

-- The session ID in a Codex rollout's session_meta line.
function M.codex_session(rec)
  if type(rec) == "table" and rec.type == "session_meta" and type(rec.payload) == "table" then
    return rec.payload.id, rec.payload.cwd
  end
end

-- A decoded Gemini CLI chat file: { sessionId, messages = { { id, type, content } } },
-- or one decoded line of the .jsonl form, which holds one message each.
function M.gemini_messages(doc)
  local out = {}
  local list = type(doc) == "table" and (doc.messages or { doc }) or {}
  for i, m in ipairs(list) do
    if type(m) == "table" and (m.type == "user" or m.type == "gemini" or m.type == "model") then
      local text = content_text(m.content)
      if trim(text) ~= "" then
        out[#out + 1] = { id = m.id or tostring(i), role = m.type == "user" and "user" or "assistant", text = text, index = i }
      end
    end
  end
  return out, type(doc) == "table" and doc.sessionId or nil
end

-- Normalize text for matching a terminal snippet against a transcript:
-- drop decoration and markdown markers, squash whitespace, lowercase.
function M.norm(s)
  s = M.undecorate(s):gsub("[%*`_#>|]", " ")
  return lower(M.squash(s))
end

-- Search strings for a snippet: its lines, normalized, longest first, at
-- least 12 characters each. Terminal wrapping splits sentences across lines,
-- but each line is contiguous in the transcript.
function M.needles(text, limit)
  local seen, out = {}, {}
  for _, l in ipairs(M.lines(text)) do
    -- Strip TUI prefixes such as "⏺ ", "> " and leading markers.
    local s = M.norm(l)
    if #s >= 12 and not seen[s] then seen[s] = true out[#out + 1] = s end
  end
  if #out == 0 then
    local s = M.norm(text)
    if #s >= 4 then out[1] = s end
  end
  table.sort(out, function(a, b) return #a > #b end)
  if limit then while #out > limit do table.remove(out) end end
  return out
end

-- Short runs of the snippet that a raw (JSON-escaped) transcript line holds
-- literally: letters, digits and spaces only, at least 3 words or 15
-- characters, at most 60 characters, longest first. Markdown such as **bold**
-- in the transcript breaks some runs, so search for any of several.
function M.grep_needles(text, limit)
  local out, seen = {}, {}
  for _, n in ipairs(M.needles(text)) do
    for run in n:gmatch("[%w ]+") do
      run = trim(run)
      if #run > 60 then run = run:sub(1, 60):gsub("%s+%S*$", "") end
      local words = select(2, run:gsub("%S+", ""))
      if (words >= 3 or #run >= 15) and not seen[run] then seen[run] = true out[#out + 1] = run end
    end
  end
  table.sort(out, function(a, b) return #a > #b end)
  while #out > (limit or 6) do table.remove(out) end
  return out
end

-- Find the message that holds the snippet. Returns its position in
-- `messages` and the message, preferring the most needles matched, then the
-- latest message.
function M.match_message(messages, text)
  local needles = M.needles(text, 8)
  if #needles == 0 then return nil end
  local best, best_score
  for i = #messages, 1, -1 do
    local body = M.norm(messages[i].text)
    local score = 0
    for _, n in ipairs(needles) do
      if body:find(n, 1, true) then score = score + #n end
    end
    if score > 0 and (not best_score or score > best_score) then best, best_score = i, score end
  end
  if best then return best, messages[best] end
end

-- The messages around position i: n before and n after.
function M.neighbours(messages, i, n)
  n = n or 2
  local out = {}
  for k = math.max(1, i - n), math.min(#messages, i + n) do
    out[#out + 1] = { role = messages[k].role, text = messages[k].text, id = messages[k].id, current = k == i }
  end
  return out
end

---------------------------------------------------------------------------
-- The bookmark list
---------------------------------------------------------------------------

function M.parse_tags(s)
  local out, seen = {}, {}
  if type(s) == "table" then s = table.concat(s, " ") end
  for tag in tostring(s or ""):gmatch("[^%s,]+") do
    tag = tag:gsub("^#", "")
    if tag ~= "" and not seen[tag] then seen[tag] = true out[#out + 1] = tag end
  end
  return out
end

function M.basename(path)
  path = tostring(path or ""):gsub("/+$", "")
  return path:match("([^/]+)$") or path
end

-- A short ID: seconds and a random suffix, in hex. Unique enough for one
-- person's bookmarks, and short enough to type.
function M.new_id(now, rand)
  return string.format("%x%04x", now % 0x1000000, rand % 0x10000)
end

-- Build a bookmark from captured fields. Fields that are empty are dropped.
function M.make(fields, now, rand)
  local bm = {}
  for k, v in pairs(fields) do
    if v ~= nil and v ~= "" then bm[k] = v end
  end
  bm.id = bm.id or M.new_id(now, rand or 0)
  bm.created_at = bm.created_at or now
  bm.text = bm.text or ""
  bm.tags = M.parse_tags(bm.tags)
  if bm.note then bm.note = trim(bm.note) end
  return bm
end

-- Newest first. Bookmarks made in the same second keep the reverse of their
-- order in the list, which is file order (oldest first) after a load.
function M.sort(list)
  local pos = {}
  for i, bm in ipairs(list) do pos[bm] = i end
  table.sort(list, function(a, b)
    if (a.created_at or 0) ~= (b.created_at or 0) then return (a.created_at or 0) > (b.created_at or 0) end
    return pos[a] > pos[b]
  end)
  return list
end

local function has_tag(bm, tag)
  for _, t in ipairs(bm.tags or {}) do
    if lower(t) == tag or lower(t):find(tag, 1, true) == 1 then return true end
  end
end

-- Filter with a query: words match the text, note, tags, labels and folder;
-- tag:x, agent:x and repo:x (or #x for a tag) narrow by that field. Every
-- word must match.
function M.matches(bm, query)
  for word in lower(query):gmatch("%S+") do
    local key, val = word:match("^(%a+):(.+)$")
    if word:sub(1, 1) == "#" and #word > 1 then key, val = "tag", word:sub(2) end
    if key == "tag" then
      if not has_tag(bm, val) then return false end
    elseif key == "agent" then
      local a = lower(bm.agent or "none")
      if a:find(val, 1, true) ~= 1 and lower(M.AGENT_NAMES[bm.agent] or ""):find(val, 1, true) ~= 1 then return false end
    elseif key == "repo" then
      if not lower(M.basename(bm.repo or bm.cwd)):find(val, 1, true) then return false end
    else
      local hay = lower(table.concat({ bm.text or "", bm.note or "", table.concat(bm.tags or {}, " "),
        bm.session_label or "", bm.window_label or "", bm.block_label or "", bm.title or "",
        bm.cwd or "", bm.repo or "", bm.agent or "", bm.id or "" }, "\n"))
      if not hay:find(word, 1, true) then return false end
    end
  end
  return true
end

function M.filter(list, query)
  if trim(query) == "" then return list end
  local out = {}
  for _, bm in ipairs(list) do
    if M.matches(bm, query) then out[#out + 1] = bm end
  end
  return out
end

-- Find a bookmark. One rule for references: "#N" is position N in the last
-- `list` result (last_ids, its ids in order); anything else is an id or a
-- unique id prefix. A bare number such as "3" is an id prefix, never a position.
function M.find(list, ref, last_ids)
  if ref == nil or ref == "" then return nil, "give a bookmark id, or #N for the Nth bookmark of the last list" end
  ref = trim(tostring(ref))
  local n = ref:match("^#(%d+)$")
  if n then
    n = tonumber(n)
    last_ids = last_ids or {}
    if #last_ids == 0 then return nil, "#" .. n .. " needs a list first: call list, then use #N from its result" end
    if not last_ids[n] then return nil, "the last list has " .. #last_ids .. " bookmarks, so there is no #" .. n end
    ref = last_ids[n]
    for i, bm in ipairs(list) do
      if bm.id == ref then return bm, i end
    end
    return nil, "bookmark #" .. n .. " of the last list (id \"" .. ref .. "\") was deleted"
  end
  -- An exact id wins over prefixes, wherever it is in the list (ids vary in
  -- length, so one can be a prefix of another).
  for i, bm in ipairs(list) do
    if bm.id == ref then return bm, i end
  end
  local hit, pos
  for i, bm in ipairs(list) do
    if tostring(bm.id):sub(1, #ref) == ref then
      if hit then return nil, "bookmark id \"" .. ref .. "\" is ambiguous" end
      hit, pos = bm, i
    end
  end
  if hit then return hit, pos end
  return nil, "no bookmark has id \"" .. ref .. "\""
end

function M.remove(list, ref)
  local bm, i = M.find(list, ref)
  if not bm then return nil, i end
  table.remove(list, i)
  return bm
end

-- Change a bookmark's note and/or tags.
function M.edit(list, ref, changes)
  local bm, err = M.find(list, ref)
  if not bm then return nil, err end
  if changes.note ~= nil then bm.note = trim(changes.note) if bm.note == "" then bm.note = nil end end
  if changes.tags ~= nil then bm.tags = M.parse_tags(changes.tags) end
  return bm
end

-- UTF-8 text, counted in characters (one column each; wide CJK characters
-- are not special-cased).
function M.chars(s)
  local out = {}
  for ch in tostring(s or ""):gmatch("[\1-\127\192-\255][\128-\191]*") do out[#out + 1] = ch end
  return out
end

-- At most width columns: the text, or its first width-1 characters and "…".
function M.cut(s, width)
  s = tostring(s or "")
  if not width or width <= 0 then return "" end
  local cs = M.chars(s)
  if #cs <= width then return s end
  return table.concat(cs, "", 1, width - 1) .. "…"
end

-- Wrap text to width columns, breaking at spaces where it can and inside a
-- word only when it must, never inside a character. At most max lines.
function M.wrap(text, width, max)
  local out = {}
  if not width or width < 1 then return out end
  for _, para in ipairs(M.lines(text)) do
    local cs = M.chars((para:gsub("%s+$", "")))
    if #cs == 0 then out[#out + 1] = "" end
    local i = 1
    while i <= #cs do
      if #cs - i + 1 <= width then
        out[#out + 1] = table.concat(cs, "", i)
        break
      end
      local brk -- the last space within the next width characters
      for k = i + width, i + 1, -1 do
        if cs[k] == " " then brk = k break end
      end
      if not brk or brk - i < width / 3 then brk = i + width end
      out[#out + 1] = table.concat(cs, "", i, brk - 1)
      i = brk
      while cs[i] == " " do i = i + 1 end
    end
    if max and #out >= max then break end
  end
  if max then while #out > max do table.remove(out) end end
  return out
end

-- "5s", "3m", "2h", "4d", or a date for older ones.
function M.ago(t, now)
  local d = math.max(0, (now or t) - (t or 0))
  if d < 60 then return math.floor(d) .. "s" end
  if d < 3600 then return math.floor(d / 60) .. "m" end
  if d < 86400 then return math.floor(d / 3600) .. "h" end
  if d < 86400 * 30 then return math.floor(d / 86400) .. "d" end
  return os.date("%b %d", t)
end

-- The first non-blank line of the text, for list rows.
function M.headline(bm)
  for _, l in ipairs(M.lines(bm.text)) do
    local s = M.squash(M.undecorate(l))
    if s ~= "" then return s end
  end
  return bm.note or "(empty)"
end

-- A copy for agents: everything, plus where it is in the filtered list.
function M.public(bm, index)
  local out = {}
  for k, v in pairs(bm) do out[k] = v end
  out.index = index
  return out
end

function M.clamp_cursor(state, n)
  local c = state.cursor or 1
  if c > n then c = n end
  if c < 1 then c = 1 end
  state.cursor = c
end

return M
