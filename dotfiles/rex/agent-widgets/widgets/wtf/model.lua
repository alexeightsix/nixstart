-- WTF model: ticket filtering and search, text wrapping, and turning the
-- gathered JSON (ticket, GitHub, meetings, brief, overview) into lines to draw.
-- Pure functions with no Rex calls, so tests/model_test.lua can run them alone.
--
-- A rendered line is a list of segments { text, style }, where style is a name
-- the view maps to a rex.tui style ("title", "dim", "key", "ok", "bad", ...),
-- or nil for plain text.

local M = {}

M.TABS = { "brief", "ticket", "github", "meetings", "overview" }
M.TAB_TITLES = { brief = "Brief", ticket = "Ticket", github = "GitHub", meetings = "Meetings", overview = "Overview" }
M.SCOPES = { "open", "mine", "all" }
M.SOURCES = { "linear", "github", "fathom", "brief" }

---------------------------------------------------------------------------
-- Strings
---------------------------------------------------------------------------

function M.trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Display length of a UTF-8 string (counts code points, not bytes).
function M.len(s)
  local _, n = tostring(s):gsub("[^\128-\191]", "")
  return n
end

-- The first n code points of s.
function M.sub(s, n)
  s = tostring(s)
  if n <= 0 then return "" end
  local count, i = 0, 1
  while i <= #s do
    local c = s:byte(i)
    local w = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
    count = count + 1
    if count > n then return s:sub(1, i - 1) end
    i = i + w
  end
  return s
end

-- Cut s to width, ending in … when it was longer.
function M.fit(s, width)
  s = tostring(s or "")
  if M.len(s) <= width then return s end
  if width <= 1 then return M.sub(s, width) end
  return M.sub(s, width - 1) .. "…"
end

-- Word-wrap one paragraph or many (split on \n) to width. Words longer than
-- the width are broken. Returns a list of strings; an empty input gives {}.
function M.wrap(text, width)
  local out = {}
  width = math.max(width or 1, 1)
  text = tostring(text or ""):gsub("\r", "")
  if text == "" then return out end
  for para in (text .. "\n"):gmatch("(.-)\n") do
    local indent = para:match("^(%s*)") or ""
    if #indent >= width then indent = "" end
    local line = ""
    local any = false
    for word in para:gmatch("%S+") do
      any = true
      while M.len(word) > width - #indent do
        if line ~= "" then out[#out + 1] = line line = "" end
        local room = width - #indent
        out[#out + 1] = indent .. M.sub(word, room)
        word = word:sub(#M.sub(word, room) + 1)
      end
      if line == "" then
        line = indent .. word
      elseif M.len(line) + 1 + M.len(word) <= width then
        line = line .. " " .. word
      else
        out[#out + 1] = line
        line = indent .. word
      end
    end
    if any then out[#out + 1] = line else out[#out + 1] = "" end
  end
  return out
end

---------------------------------------------------------------------------
-- Time
---------------------------------------------------------------------------

-- Days from 1970-01-01 to y-m-d (proleptic Gregorian), for UTC math without os.time.
local function days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

-- Seconds since the epoch for an ISO 8601 UTC time ("2026-12-22T06:05:31.000Z"
-- or a bare date), or nil.
function M.epoch(iso)
  if type(iso) ~= "string" then return nil end
  local y, mo, d = iso:match("^(%d%d%d%d)-(%d%d)-(%d%d)")
  if not y then return nil end
  local h, mi, s = iso:match("T(%d%d):(%d%d):(%d%d)")
  local t = days_from_civil(tonumber(y), tonumber(mo), tonumber(d)) * 86400
    + (tonumber(h) or 0) * 3600 + (tonumber(mi) or 0) * 60 + (tonumber(s) or 0)
  local sign, oh, om = iso:match("([+-])(%d%d):?(%d%d)$")
  if sign then
    local off = tonumber(oh) * 3600 + tonumber(om) * 60
    t = sign == "+" and t - off or t + off
  end
  return t
end

-- "just now", "5m ago", "3h ago", "2d ago", "6w ago" for a time before now.
function M.ago(iso_or_epoch, now)
  local t = type(iso_or_epoch) == "number" and iso_or_epoch or M.epoch(iso_or_epoch)
  if not t or not now then return "" end
  local d = now - t
  if d < 60 then return "just now" end
  if d < 3600 then return math.floor(d / 60) .. "m ago" end
  if d < 86400 then return math.floor(d / 3600) .. "h ago" end
  if d < 86400 * 14 then return math.floor(d / 86400) .. "d ago" end
  return math.floor(d / (86400 * 7)) .. "w ago"
end

function M.date(iso)
  return type(iso) == "string" and iso:sub(1, 10) or ""
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

function M.init(state)
  state.cursor = state.cursor or 1
  state.scope = state.scope or "open"
  state.query = state.query or ""
  state.tab = state.tab or "overview"
  state.scroll = state.scroll or 0
  state.focus = state.focus or "list"
  return state
end

-- Linear's ID format, upper-cased: "acme-142" -> "ACME-142". nil when it isn't one.
function M.ticket_id(s)
  s = M.trim(s):upper()
  if s:match("^[A-Z][A-Z0-9]*%-%d+$") then return s end
  return nil
end

local function lower(s) return tostring(s or ""):lower() end

local function name_of(x)
  if type(x) == "table" then return x.name or x.displayName or x.login or "" end
  return x and tostring(x) or ""
end
M.name_of = name_of

-- A list field from Linear is a plain array or a window { page, items }.
function M.items(x)
  if type(x) ~= "table" then return {} end
  if x.items then return x.items end
  return x
end

-- Closed tickets: completed, canceled or duplicate.
function M.is_closed(t)
  local st = t.statusType
  if st then return st == "completed" or st == "canceled" or st == "duplicate" end
  local s = lower(t.status)
  return s == "done" or s == "canceled" or s == "cancelled" or s == "duplicate"
end

-- Does ticket t match every word of the query? Words match the ID, title,
-- status, assignee, creator, project, team, cycle and labels.
function M.matches(t, query)
  query = lower(M.trim(query))
  if query == "" then return true end
  local labels = {}
  for _, l in ipairs(M.items(t.labels)) do labels[#labels + 1] = name_of(l) end
  local hay = lower(table.concat({
    t.identifier or "", t.title or "", t.status or "", name_of(t.assignee), name_of(t.creator),
    name_of(t.project), name_of(t.team), (type(t.team) == "table" and t.team.key) or "",
    name_of(t.cycle), t.priority or "", table.concat(labels, " "),
  }, " "))
  for word in query:gmatch("%S+") do
    if not hay:find(word, 1, true) then return false end
  end
  return true
end

-- The tickets to show for the scope and query, in their order (newest update first).
--   scope "open": not done or canceled; "mine": assigned to me (and open);
--   "all": everything.
function M.visible(tickets, scope, query, me)
  local out = {}
  for _, t in ipairs(tickets or {}) do
    local ok = true
    if scope == "open" or scope == "mine" then ok = not M.is_closed(t) end
    if ok and scope == "mine" then
      ok = me ~= nil and me ~= "" and (name_of(t.assignee) == me or (type(t.assignee) == "table" and t.assignee.id == me))
    end
    if ok and not M.matches(t, query) then ok = false end
    if ok then out[#out + 1] = t end
  end
  return out
end

function M.next_in(list, current, delta)
  local i = 1
  for k, v in ipairs(list) do if v == current then i = k end end
  i = ((i - 1 + (delta or 1)) % #list) + 1
  return list[i]
end

function M.clamp(n, lo, hi)
  if hi < lo then return lo end
  return math.max(lo, math.min(hi, n))
end

-- Initials for the narrow assignee column: "Sam Rivera" -> "SR".
function M.initials(name)
  name = M.trim(name)
  if name == "" then return "" end
  if name:find("@") then name = name:match("^([^@]+)") end
  local out = ""
  for w in name:gmatch("[%w]+") do out = out .. w:sub(1, 1):upper() end
  return out:sub(1, 2)
end

-- Status style name for a ticket status.
function M.status_style(t)
  local st = t.statusType or ""
  if st == "completed" then return "ok" end
  if st == "canceled" or st == "duplicate" then return "dim" end
  if st == "started" then return "warn" end
  if st == "triage" then return "magenta" end
  return "plain"
end

local GLYPH = { triage = "◇", backlog = "○", unstarted = "○", started = "●", completed = "✓", canceled = "×", duplicate = "×" }
function M.status_glyph(t)
  return GLYPH[t.statusType or ""] or "○"
end

---------------------------------------------------------------------------
-- Rendering helpers
---------------------------------------------------------------------------

local Lines = {}
Lines.__index = Lines

local function new_lines(width)
  return setmetatable({ width = math.max(width, 10), list = {} }, Lines)
end

function Lines:seg(...)
  local line = {}
  local args = { ... }
  local room = self.width
  for i = 1, #args, 2 do
    local s = args[i]
    if s ~= nil and s ~= "" and room > 0 then
      s = tostring(s)
      if M.len(s) > room then s = M.fit(s, room) end
      room = room - M.len(s)
      line[#line + 1] = { s, args[i + 1] }
    end
  end
  self.list[#self.list + 1] = line
end

function Lines:blank()
  if #self.list > 0 and #self.list[#self.list] > 0 then self.list[#self.list + 1] = {} end
end

function Lines:text(s, style, indent)
  indent = indent or ""
  for _, l in ipairs(M.wrap(s, self.width - #indent)) do
    self.list[#self.list + 1] = { { indent .. l, style } }
  end
end

function Lines:heading(s)
  self:blank()
  self:seg(s, "heading")
end

-- "Label: value", wrapped under the value.
function Lines:field(label, value, style)
  value = tostring(value or "")
  if value == "" then return end
  local head = label .. ": "
  local wrapped = M.wrap(value, self.width - #head)
  for i, l in ipairs(wrapped) do
    if i == 1 then self:seg(head, "dim", l, style)
    else self:seg(string.rep(" ", #head) .. l, style) end
  end
end

-- Inline markdown to plain text: **bold** and __bold__ lose their marks,
-- [text](url) keeps the text and the url, and `code` keeps its backticks.
function M.inline(s)
  s = tostring(s or "")
  s = s:gsub("%*%*(.-)%*%*", "%1"):gsub("__(.-)__", "%1")
  s = s:gsub("%[([^%]]+)%]%((https?://[^%)]+)%)", function(text, url)
    if text == url then return url end
    return text .. " <" .. url .. ">"
  end)
  return s
end

-- Light markdown: headings, bullets and quotes keep their shape; inline marks
-- go (see M.inline).
function Lines:markdown(md)
  local in_code = false
  for raw in (tostring(md or ""):gsub("\r", "") .. "\n"):gmatch("(.-)\n") do
    if raw:match("^```") then
      in_code = not in_code
    elseif in_code then
      self:seg(M.fit("  " .. raw, self.width), "dim")
    elseif raw:match("^#+%s") then
      self:heading((raw:gsub("^#+%s*", "")))
    elseif raw:match("^%s*$") then
      self:blank()
    else
      local bullet, rest = raw:match("^(%s*[-*+]%s+)(.*)$")
      if not bullet then bullet, rest = raw:match("^(%s*%d+[.)]%s+)(.*)$") end
      if bullet then
        local pad = string.rep(" ", M.len(bullet))
        local nice = bullet:gsub("[-*+]", "•")
        for i, l in ipairs(M.wrap(M.inline(rest), self.width - #pad)) do
          self:seg((i == 1 and nice or pad) .. l, nil)
        end
      elseif raw:match("^>") then
        self:text((raw:gsub("^>%s?", "")), "dim", "│ ")
      else
        self:text(M.inline(raw))
      end
    end
  end
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------

-- The Brief tab: brief.md, or why there isn't one yet.
function M.render_brief(d, width, now)
  local L = new_lines(width)
  if d and d.brief and d.brief ~= "" then
    L:markdown(d.brief)
    if d.brief_meta then
      L:blank()
      L:seg("Written by " .. tostring(d.brief_meta.model or "claude") .. " " .. M.ago(d.brief_meta.fetched_at, now)
        .. " from the Ticket, GitHub and Meetings tabs.", "dim")
    end
  elseif d and d.running then
    L:seg("Gathering context… the brief comes last.", "dim")
  else
    L:seg("No brief yet. Press r to gather this ticket's context.", "dim")
  end
  return L.list
end

local REL = {
  blocks = "Blocks", blocked = "Blocked by", related = "Related", duplicate = "Duplicate of", similar = "Similar",
}

-- The Ticket tab: Linear's fields, links, description, history and comments.
function M.render_ticket(d, width, now)
  local L = new_lines(width)
  local t = d and d.ticket and d.ticket.issue
  if not t then
    L:seg(d and d.running and "Reading the ticket from Linear…" or "Not gathered yet. Press r.", "dim")
    return L.list
  end
  L:text((t.identifier or "") .. "  " .. (t.title or ""), "title")
  L:seg(M.fit(t.url or "", L.width), "dim")
  L:blank()
  L:field("Status", (t.status or "?") .. (t.statusType and (" (" .. t.statusType .. ")") or ""), M.status_style(t))
  L:field("Priority", t.priority)
  L:field("Assignee", name_of(t.assignee))
  L:field("Creator", name_of(t.creator))
  if t.delegate then L:field("Delegate", name_of(t.delegate)) end
  L:field("Team", name_of(t.team))
  L:field("Project", name_of(t.project))
  if t.projectMilestone then L:field("Milestone", name_of(t.projectMilestone)) end
  L:field("Cycle", name_of(t.cycle))
  local labels = {}
  for _, l in ipairs(M.items(t.labels)) do labels[#labels + 1] = name_of(l) end
  L:field("Labels", table.concat(labels, ", "))
  if t.estimate then L:field("Estimate", t.estimate) end
  if t.dueDate then L:field("Due", t.dueDate) end
  local subs = {}
  for _, s in ipairs(M.items(t.subscribers)) do subs[#subs + 1] = name_of(s) end
  L:field("Subscribers", table.concat(subs, ", "))
  L:field("Created", t.createdAt and (M.date(t.createdAt) .. " (" .. M.ago(t.createdAt, now) .. ")"))
  L:field("Updated", t.updatedAt and (M.date(t.updatedAt) .. " (" .. M.ago(t.updatedAt, now) .. ")"))
  if t.startedAt then L:field("Started", M.date(t.startedAt)) end
  if t.completedAt then L:field("Completed", M.date(t.completedAt)) end
  if t.canceledAt then L:field("Canceled", M.date(t.canceledAt)) end
  L:field("Branch", t.gitBranchName)

  -- Related work.
  local rel = {}
  if t.parentIssue then rel[#rel + 1] = { "Parent", t.parentIssue } end
  for _, s in ipairs(M.items(t.subIssues)) do rel[#rel + 1] = { "Sub-issue", s } end
  for _, r in ipairs(M.items(t.relations)) do
    local kind = REL[r.relationType] or tostring(r.relationType or "Related")
    if r.relationType == "blocks" and r.direction == "inbound" then kind = "Blocked by" end
    if r.relationType == "duplicate" and r.direction == "inbound" then kind = "Duplicated by" end
    rel[#rel + 1] = { kind, r.issue or {} }
  end
  if #rel > 0 then
    L:heading("Related issues")
    for _, r in ipairs(rel) do
      local style = (r[1] == "Blocked by") and "bad" or nil
      L:seg(M.fit(r[1] .. ": ", 14), style, M.fit((r[2].identifier or "") .. "  " .. (r[2].title or ""), L.width - 14), nil)
    end
  end
  local links = {}
  for _, p in ipairs(M.items(t.pullRequests)) do
    links[#links + 1] = { "PR #" .. tostring(p.number or "?") .. " " .. (p.title or "") .. " (" .. tostring(p.status or "") .. ")", p.url }
  end
  for _, a in ipairs(M.items(t.attachments)) do links[#links + 1] = { a.title or a.subtitle or "Attachment", a.url } end
  for _, doc in ipairs(M.items(t.documents)) do links[#links + 1] = { "Doc: " .. (doc.title or ""), doc.url } end
  if #links > 0 then
    L:heading("Links and attachments")
    for _, l in ipairs(links) do
      L:text("• " .. l[1], nil)
      if l[2] then L:seg("  " .. M.fit(l[2], L.width - 2), "dim") end
    end
  end

  L:heading("Description")
  local desc = t.description
  if type(desc) == "table" then desc = desc.text or desc.markdown or "" end
  if desc and M.trim(desc) ~= "" then L:markdown(desc) else L:seg("(none)", "dim") end

  local hist = M.items(t.stateHistory)
  if #hist > 0 then
    L:heading("Status history")
    for _, h in ipairs(hist) do
      local st = h.state or {}
      L:seg(M.date(h.startedAt) .. "  ", "dim", M.fit(st.name or "?", 18), M.status_style({ statusType = st.stateType }),
        h.endedAt and ("  until " .. M.date(h.endedAt)) or "  (now)", "dim")
    end
  end

  local comments = M.items(t.comments)
  L:heading("Comments (" .. #comments .. ")")
  if #comments == 0 then L:seg("No comments.", "dim") end
  for _, c in ipairs(comments) do
    local who = name_of(c.user or c.author or c.externalUser or c.botActor)
    L:seg(who ~= "" and who or "someone", "key", "  " .. M.date(c.createdAt) .. " " .. M.ago(c.createdAt, now), "dim")
    L:markdown(c.body or "")
    for _, r in ipairs(M.items(c.replies or c.children)) do
      L:seg("  ↳ " .. name_of(r.user or r.author), "key", "  " .. M.date(r.createdAt), "dim")
      L:text(r.body or "", nil, "    ")
    end
    L:blank()
  end

  local tl = d.ticket.activity and d.ticket.activity.timeline
  if type(tl) == "table" and #tl > 0 then
    L:heading("Activity")
    for _, e in ipairs(tl) do
      L:seg(M.date(e.at) .. "  ", "dim", name_of(e.actor) .. " ", "key",
        M.fit(tostring(e.description or e.type or ""), L.width - 12 - M.len(name_of(e.actor))), nil)
    end
  end
  return L.list
end

local CHECK_STYLE = { SUCCESS = "ok", NEUTRAL = "dim", SKIPPED = "dim", FAILURE = "bad", ERROR = "bad",
  TIMED_OUT = "bad", CANCELLED = "dim", ACTION_REQUIRED = "bad", PENDING = "warn", IN_PROGRESS = "warn", QUEUED = "warn" }

function M.checks_summary(checks)
  local ok, bad, wait = 0, 0, 0
  for _, c in ipairs(checks or {}) do
    local s = CHECK_STYLE[tostring(c.status or ""):upper()]
    if s == "ok" then ok = ok + 1 elseif s == "bad" then bad = bad + 1 elseif s == "warn" then wait = wait + 1 end
  end
  return ok, bad, wait
end

-- The GitHub tab: each PR with its state, checks, reviews, comments, commits and files.
function M.render_github(d, width, now)
  local L = new_lines(width)
  local g = d and d.github
  if not g then
    L:seg(d and d.running and "Looking for pull requests…" or "Not gathered yet. Press r.", "dim")
    return L.list
  end
  if g.error then L:seg(g.error, "bad") return L.list end
  local prs = g.prs or {}
  if #prs == 0 then
    L:seg("No pull requests found for this ticket.", "dim")
    if #(g.repos or {}) == 0 then
      L:text("Linear has no GitHub links on it. Add github.repos to the widget's options to search PR titles, bodies, branches and commits for the ticket ID.", "dim")
    else
      L:text("Searched " .. table.concat(g.repos, ", ") .. (g.branch and g.branch ~= "" and (" and branch " .. g.branch) or "") .. ".", "dim")
    end
  end
  for i, p in ipairs(prs) do
    if i > 1 then L:blank() L:seg(string.rep("─", L.width), "dim") end
    local state = tostring(p.state or "")
    if p.isDraft then state = "DRAFT" end
    local sstyle = state == "MERGED" and "magenta" or state == "OPEN" and "ok" or state == "DRAFT" and "dim" or "bad"
    L:seg("#" .. tostring(p.number) .. " ", "title", state, sstyle, "  " .. tostring(p.repo or ""), "dim")
    L:text(p.title or "", "title")
    L:seg(M.fit(p.url or "", L.width), "dim")
    local author = type(p.author) == "table" and (p.author.name or p.author.login) or tostring(p.author or "")
    L:field("Author", author)
    L:field("Branch", (p.headRefName or "?") .. " → " .. (p.baseRefName or "?"))
    L:field("Size", "+" .. tostring(p.additions or 0) .. " −" .. tostring(p.deletions or 0) .. " in " .. #(p.files or {}) .. " files")
    L:field("Updated", p.updatedAt and (M.date(p.updatedAt) .. " (" .. M.ago(p.updatedAt, now) .. ")"))
    if p.mergedAt then L:field("Merged", M.date(p.mergedAt)) end
    local rd = p.reviewDecision ~= "" and p.reviewDecision or "no review yet"
    L:field("Review", rd, rd == "APPROVED" and "ok" or rd == "CHANGES_REQUESTED" and "bad" or "warn")
    local ok, bad, wait = M.checks_summary(p.checks)
    L:seg("Checks: ", "dim", ok .. " passed", "ok", "  " .. bad .. " failed", bad > 0 and "bad" or "dim",
      "  " .. wait .. " running", wait > 0 and "warn" or "dim")
    for _, c in ipairs(p.checks or {}) do
      local s = tostring(c.status or "?"):upper()
      L:seg("  " .. M.fit(s, 9) .. string.rep(" ", 10 - M.len(M.fit(s, 9))), CHECK_STYLE[s] or "dim", M.fit(c.name or "", L.width - 12), nil)
    end
    if p.body and M.trim(p.body) ~= "" then
      L:heading("Description")
      L:markdown(p.body)
    end
    local talk = {}
    for _, r in ipairs(p.reviews or {}) do talk[#talk + 1] = { at = r.at, who = r.author, what = "review " .. tostring(r.state or ""):lower(), body = r.body } end
    for _, c in ipairs(p.comments or {}) do talk[#talk + 1] = { at = c.at, who = c.author, what = "comment", body = c.body } end
    for _, c in ipairs(p.review_comments or {}) do
      talk[#talk + 1] = { at = c.at, who = c.author, what = "on " .. tostring(c.path or "") .. (c.line and (":" .. c.line) or ""), body = c.body }
    end
    table.sort(talk, function(a, b) return tostring(a.at) < tostring(b.at) end)
    if #talk > 0 then
      L:heading("Reviews and comments (" .. #talk .. ")")
      for _, c in ipairs(talk) do
        L:seg(tostring(c.who or "?"), "key", "  " .. c.what .. "  " .. M.date(c.at), "dim")
        if c.body and M.trim(c.body) ~= "" then L:text(c.body, nil, "  ") end
      end
    end
    if #(p.commits or {}) > 0 then
      L:heading("Commits (" .. #p.commits .. ")")
      for _, c in ipairs(p.commits) do
        L:seg(tostring(c.oid or "") .. " ", "key", M.fit(c.headline or "", L.width - 20), nil, "  " .. M.date(c.date), "dim")
      end
    end
    if #(p.files or {}) > 0 then
      L:heading("Files (" .. #p.files .. ")")
      for _, f in ipairs(p.files) do
        local stat = "+" .. tostring(f.additions or 0) .. " −" .. tostring(f.deletions or 0)
        L:seg(M.fit(stat, 12) .. string.rep(" ", 12 - M.len(M.fit(stat, 12))), "dim", M.fit(f.path or "", L.width - 12), nil)
      end
    end
  end
  if #(g.commits or {}) > 0 then
    L:heading("Commits that mention the ticket")
    for _, c in ipairs(g.commits) do
      L:seg(tostring(c.sha or "") .. " ", "key", M.fit(c.message or "", L.width - 30), nil, "  " .. tostring(c.repo or ""), "dim")
    end
  end
  return L.list
end

-- The Meetings tab: Fathom meetings with summaries and timestamped excerpts.
function M.render_meetings(d, width, now)
  local L = new_lines(width)
  local m = d and d.meetings
  if not m then
    L:seg(d and d.running and "Searching meeting recordings…" or "Not gathered yet. Press r.", "dim")
    return L.list
  end
  if m.off then L:seg("Fathom is off for this widget (option fathom = false).", "dim") return L.list end
  if m.error then L:text(m.error, "bad") return L.list end
  local list = m.meetings or {}
  if #list == 0 then L:seg("No meetings mention this ticket.", "dim") end
  for i, mt in ipairs(list) do
    if i > 1 then L:blank() end
    L:text(mt.title or "Meeting", "title")
    L:seg(M.date(mt.date) .. "  ", "dim", M.fit(mt.url or "", L.width - 12), "dim")
    if mt.why and mt.why ~= "" then L:text(mt.why, "dim") end
    if mt.summary and mt.summary ~= "" then L:text(mt.summary) end
    for _, e in ipairs(mt.excerpts or {}) do
      L:seg("  " .. tostring(e.timestamp or "--:--") .. " ", "key", tostring(e.speaker or ""), "magenta")
      L:text("“" .. tostring(e.text or "") .. "”", nil, "    ")
      if e.link then L:seg("    " .. M.fit(e.link, L.width - 4), "dim") end
    end
  end
  if #(m.searched or {}) > 0 then
    L:heading("Searched")
    for _, s in ipairs(m.searched) do L:text("• " .. s, "dim") end
  end
  return L.list
end

-- The Overview tab: recent Linear and GitHub activity, plus connector status.
function M.render_overview(ov, tickets, width, now, extra)
  local L = new_lines(width)
  extra = extra or {}
  for _, msg in ipairs(extra.problems or {}) do L:text("! " .. msg, "bad") end
  if #(extra.problems or {}) > 0 then L:blank() end
  L:seg("Recent Linear activity", "heading")
  local recent = (ov and ov.linear) or {}
  if #recent == 0 then
    for i = 1, math.min(15, #(tickets or {})) do
      local t = tickets[i]
      recent[#recent + 1] = { identifier = t.identifier, title = t.title, status = t.status, assignee = name_of(t.assignee), updatedAt = t.updatedAt }
    end
  end
  if #recent == 0 then L:seg("No tickets yet.", "dim") end
  for _, t in ipairs(recent) do
    local when = M.ago(t.updatedAt, now)
    local who = M.initials(name_of(t.assignee))
    L:seg(M.fit(t.identifier or "", 9) .. string.rep(" ", 9 - M.len(M.fit(t.identifier or "", 9))), "key",
      M.fit(t.title or "", L.width - 30) , nil,
      "  " .. M.fit(t.status or "", 12) .. " " .. who .. " " .. when, "dim")
  end
  L:blank()
  L:seg("Recent pull requests", "heading")
  if ov and ov.github_error then L:text(ov.github_error, "bad") end
  local prs = (ov and ov.prs) or {}
  if #prs == 0 then
    L:seg(ov and #(ov.repos or {}) == 0 and "No repos yet: set github.repos, or select a ticket with a linked PR." or "None.", "dim")
  end
  for _, p in ipairs(prs) do
    local st = tostring(p.state or "")
    L:seg(M.fit("#" .. tostring(p.number), 6) .. " ", "key", M.fit(p.title or "", L.width - 34), nil,
      "  " .. M.fit(st, 6), st == "MERGED" and "magenta" or st == "OPEN" and "ok" or "dim",
      " " .. tostring(p.author or "") .. " " .. M.ago(p.updatedAt, now), "dim")
  end
  L:blank()
  L:seg("Recent commits", "heading")
  local commits = (ov and ov.commits) or {}
  if #commits == 0 then L:seg("None.", "dim") end
  for _, c in ipairs(commits) do
    L:seg(tostring(c.sha or "") .. " ", "key", M.fit(c.message or "", L.width - 30), nil,
      "  " .. tostring(c.author or "") .. " " .. M.ago(c.date, now), "dim")
  end
  if ov and ov.repos and #ov.repos > 0 then
    L:blank()
    L:seg("Repos: " .. table.concat(ov.repos, ", "), "dim")
  end
  if ov and ov.fetched_at then L:seg("Updated " .. M.ago(ov.fetched_at, now) .. ".", "dim") end
  return L.list
end

---------------------------------------------------------------------------
-- Jobs and context
---------------------------------------------------------------------------

-- One line per source for a ticket job's status: { { name, state, note } }.
function M.source_states(status)
  local out = {}
  local by = {}
  for _, s in ipairs((status and status.steps) or {}) do by[s.name] = s end
  for _, name in ipairs(M.SOURCES) do
    local s = by[name]
    out[#out + 1] = { name = name, state = s and s.state or "waiting", note = s and s.note or "" }
  end
  return out
end

-- The newest fetched_at among a ticket's files, or nil when nothing is cached.
function M.cached_at(d)
  if not d then return nil end
  local best
  for _, k in ipairs({ "ticket", "github", "meetings", "brief_meta" }) do
    local f = d[k]
    local t = f and M.epoch(f.fetched_at)
    if t and (not best or t > best) then best = t end
  end
  return best
end

-- The programs WTF needs, and what to say when one is missing.
-- claude, jq, setsid and sh are needed to gather at all; without gh only the
-- GitHub tab is empty. A custom gatherer (tests) needs only setsid and sh.
-- wtf.lua looks them up by absolute path (scripts/lib/find_program.lua), the
-- way it runs them: the Rex service's own PATH can be bare.
M.NEEDS = {
  { name = "claude", hard = true, why = "Claude Code fetches from Linear and Fathom and writes the brief. Install it and sign in with your claude.ai account." },
  { name = "jq", hard = true, why = "the gatherer reads JSON with it. Install jq." },
  { name = "setsid", hard = true, base = true, why = "it starts the gatherer in the background. Install util-linux." },
  { name = "sh", hard = true, base = true, why = "it runs the gatherer. Install a POSIX shell." },
  { name = "gh", hard = false, why = "the GitHub tab will be empty. Install the GitHub CLI and run gh auth login." },
}

function M.need_names()
  local out = {}
  for i, n in ipairs(M.NEEDS) do out[i] = n.name end
  return out
end

-- missing: { [name] = true }. Returns { problems = { "..." }, blocked = bool }.
function M.dependency_problems(missing, custom_gatherer)
  local out = { problems = {}, blocked = false }
  for _, n in ipairs(M.NEEDS) do
    if missing[n.name] and (not custom_gatherer or n.base) then
      out.problems[#out.problems + 1] = n.name .. " isn't installed (not on the Rex server's PATH or in the usual places): " .. n.why
      if n.hard then out.blocked = true end
    end
  end
  return out
end

-- What `context` returns: the brief and the links, from the cached files.
function M.context(id, d, dir)
  local t = d and d.ticket and d.ticket.issue
  local res = {
    ticket = id, cached = d ~= nil and M.cached_at(d) ~= nil, dir = dir,
    brief = d and d.brief or nil,
    files = {},
    links = { linear = t and t.url or nil, prs = {}, meetings = {} },
  }
  if t then
    res.title, res.status, res.assignee = t.title, t.status, name_of(t.assignee)
  end
  for _, k in ipairs({ "ticket", "github", "meetings" }) do
    if d and d[k] then res.files[#res.files + 1] = dir .. "/" .. k .. ".json" end
  end
  if d and d.brief then res.files[#res.files + 1] = dir .. "/brief.md" end
  for _, p in ipairs((d and d.github and d.github.prs) or {}) do
    res.links.prs[#res.links.prs + 1] = { number = p.number, repo = p.repo, url = p.url, state = p.state, title = p.title }
  end
  for _, m in ipairs((d and d.meetings and d.meetings.meetings) or {}) do
    res.links.meetings[#res.links.meetings + 1] = { title = m.title, date = m.date, url = m.url }
  end
  local at = M.cached_at(d)
  if at then res.cached_at = os.date("!%Y-%m-%dT%H:%M:%SZ", at) end
  return res
end

return M
