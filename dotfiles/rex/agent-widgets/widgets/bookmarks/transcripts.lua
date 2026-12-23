-- Find a coding agent's transcript on disk and the message in it that holds
-- some text. Works for Claude Code, Codex and Gemini CLI.
--
--   T.locate{ agent, session, cwd, text, dirs }  -> { path, session, message_id, message_index } or nil
--   T.messages(agent, path)                       -> messages { id, role, text, index }
--
-- `dirs` overrides where each agent keeps its files (tests use it):
--   { claude = ~/.claude (or $CLAUDE_CONFIG_DIR), codex = ~/.codex (or $CODEX_HOME),
--     gemini = ~/.gemini (or $GEMINI_CLI_HOME/.gemini) }
--
-- Needs io, rex.json and rex.exec (for grep and find).

local here = (... or ""):match("^(.*)%.transcripts$") or (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/bookmarks"):gsub("/", ".")
local M = require(here .. ".model")
local F = require(here:gsub("widgets%.bookmarks$", "") .. "scripts.lib.find_program")

local T = {}

local function env(k)
  local v = os.getenv(k)
  if v and v ~= "" then return v end
end

function T.dirs(over)
  over = over or {}
  local home = env("HOME") or ""
  return {
    claude = over.claude or env("CLAUDE_CONFIG_DIR") or (home .. "/.claude"),
    codex = over.codex or env("CODEX_HOME") or (home .. "/.codex"),
    gemini = over.gemini or (env("GEMINI_CLI_HOME") and env("GEMINI_CLI_HOME") .. "/.gemini") or (home .. "/.gemini"),
  }
end

-- sh by absolute path, and a PATH for the script's grep and find: the Rex
-- service's PATH can be bare (no sh at all). See scripts/lib/find_program.lua.
local function sh(script, ...)
  local argv = { "sh", "-c", script, "sh" }
  for _, a in ipairs({ ... }) do argv[#argv + 1] = a end
  local r = F.exec(argv, { env = F.child_env() })
  if type(r) ~= "table" then return "" end
  return r.stdout or ""
end

local function lines_of(s)
  local out = {}
  for l in s:gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function readable(path)
  local f = path and io.open(path, "r")
  if f then f:close() return true end
  return false
end
T.readable = readable

-- Decode a file into messages, per agent.
function T.messages(agent, path)
  local f = io.open(path, "r")
  if not f then return {} end
  local out, session = {}, nil
  if agent == "gemini" and path:match("%.json$") then
    local ok, doc = pcall(rex.json.decode, f:read("*a"))
    f:close()
    if not ok then return {} end
    return M.gemini_messages(doc)
  end
  local n = 0
  for line in f:lines() do
    n = n + 1
    local ok, rec = pcall(rex.json.decode, line)
    if ok and type(rec) == "table" then
      local msg
      if agent == "claude" then msg = M.claude_message(rec, n)
      elseif agent == "codex" then
        msg = M.codex_message(rec, n)
        session = session or M.codex_session(rec)
      elseif agent == "gemini" then
        local ms, sid = M.gemini_messages(rec)
        msg = ms[1]
        if msg then msg.index = n end
        session = session or sid
      end
      if msg then out[#out + 1] = msg end
    end
  end
  f:close()
  return out, session
end

-- Candidate transcript files, newest first.
local function candidates(agent, session, cwd, d, needle)
  if agent == "claude" then
    local dir = d.claude .. "/projects/" .. M.claude_slug(cwd)
    if session then
      local p = dir .. "/" .. session .. ".jsonl"
      if readable(p) then return { p } end
      -- The project folder may differ (the agent changed directory); search them all.
      return lines_of(sh('ls -t "$1"/projects/*/"$2".jsonl 2>/dev/null | head -1', d.claude, session))
    end
    return lines_of(sh('cd "$1" 2>/dev/null && ls -t *.jsonl 2>/dev/null | head -30 | while read f; do printf "%s\n" "$2" | grep -l -F -i -f - "$f"; done | sed "s|^|$1/|" | head -5', dir, needle))
  elseif agent == "codex" then
    if session then
      return lines_of(sh('find "$1/sessions" -name "*$2*.jsonl" 2>/dev/null | sort -r | head -1', d.codex, session))
    end
    return lines_of(sh('find "$1/sessions" -name "*.jsonl" 2>/dev/null | sort -r | head -50 | while read f; do printf "%s\n" "$2" | grep -l -F -i -f - "$f"; done | head -5', d.codex, needle))
  elseif agent == "gemini" then
    local found = {}
    if session then
      found = lines_of(sh('grep -l -F -- "$2" "$1"/tmp/*/chats/* 2>/dev/null | head -1', d.gemini, session))
      if #found > 0 then return found end
    end
    return lines_of(sh('ls -t "$1"/tmp/*/chats/* 2>/dev/null | head -50 | while read f; do printf "%s\n" "$2" | grep -l -F -i -f - "$f"; done | head -5', d.gemini, needle))
  end
  return {}
end

-- Find the transcript and the message holding `text`. With a session ID the
-- transcript is known; otherwise the newest transcripts that contain the
-- text are searched.
function T.locate(o)
  local agent, text = o.agent, o.text or ""
  if not agent then return nil end
  local d = T.dirs(o.dirs)
  local needle = table.concat(M.grep_needles(text), "\n")
  if not o.session and needle == "" then return nil end
  for _, path in ipairs(candidates(agent, o.session, o.cwd, d, needle)) do
    local msgs, session = T.messages(agent, path)
    local i, msg = M.match_message(msgs, text)
    local found = { path = path, session = o.session or session }
    if agent == "claude" and not found.session then found.session = path:match("([^/]+)%.jsonl$") end
    if agent == "codex" and not found.session then found.session = path:match("(%x+%-%x+%-%x+%-%x+%-%x+)%.jsonl$") end
    if msg then
      found.message_id, found.message_index = msg.id, msg.index
      found.session = found.session or msg.session
      return found
    end
    -- With a known session, return the transcript even if the text isn't in it
    -- (it may still be streaming).
    if o.session then return found end
  end
  return nil
end

-- The bookmarked message and its neighbours, for showing context after a jump.
function T.context(bm, n)
  if not (bm.agent and bm.transcript and readable(bm.transcript)) then return nil end
  local msgs = T.messages(bm.agent, bm.transcript)
  local pos
  for i, m in ipairs(msgs) do
    if (bm.message_id and m.id == bm.message_id) then pos = i end
  end
  if not pos then pos = M.match_message(msgs, bm.text) end
  if not pos then return nil end
  return M.neighbours(msgs, pos, n or 2)
end

return T
