-- Capture a bookmark from a terminal block: the text (a selection, or the
-- bottom of the screen), where it is in the scrollback, which Rex session,
-- window and pane it is in, and which coding agent session runs there.
--
--   C.capture{ block_id, session_id?, text?, note?, tags?, source?, dirs? } -> bookmark (not saved)
--   C.add{ ... }                                                          -> bookmark, saved
--
-- Runs in init.lua (the key binding), in the bookmarks plugin (its add
-- method) and in rex do (scripts/bookmark.sh): it uses rex.call, rex.block,
-- rex.exec and io.

local here = (... or ""):match("^(.*)%.capture$") or (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/bookmarks"):gsub("/", ".")
local M = require(here .. ".model")
local S = require(here .. ".store")
local T = require(here .. ".transcripts")
local F = require(here:gsub("widgets%.bookmarks$", "") .. "scripts.lib.find_program")

local C = {}

local function call(method, args)
  -- rex.call returns nil and an error; plugins may not call it inside pcall.
  return rex.call(method, args or {})
end

-- A session's windows and blocks. A plugin's connection must attach to a
-- session before session.view works there; session.attach returns the view.
function C.view(session_id)
  if not session_id then return nil end
  local view, err = call("session.view", { session_id = session_id })
  if view then return view end
  if tostring(err):find("not attached", 1, true) then
    local r = call("session.attach", { session_id = session_id })
    return r and r.view
  end
end

-- Find the session and window that hold a block, with their labels.
-- Returns { session_id, session_label, window_id, window_label, block_label, flavor } or nil.
function C.locate(block_id, session_id)
  local sessions = {}
  if session_id then sessions = { { session_id = session_id } }
  else
    local list = call("session.list", {}) or {}
    sessions = list.sessions or {}
  end
  for _, s in ipairs(sessions) do
    local view = C.view(s.session_id)
    for _, w in ipairs(view and view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.block_id == block_id then
            return {
              session_id = view.session_id, session_label = view.label,
              window_id = w.window_id, window_label = w.label,
              block_label = b.label, flavor = b.flavor,
              active = view.active_window_id == w.window_id,
            }
          end
        end
      end
    end
  end
end

local function bcall(block, method, args)
  if not block then return nil end
  return (block:call(method, args or {}))
end

-- A random number for a new id. Every `rex do` and every Rex start seeds
-- math.random with os.time(), so two bookmarks made in the same second by two
-- processes drew the same "random" suffix and got the same id. Read the
-- kernel's generator instead.
function C.rand()
  local f = io.open("/dev/urandom", "rb")
  local s = f and f:read(2)
  if f then f:close() end
  if s and #s == 2 then return s:byte(1) * 256 + s:byte(2) end
  return math.random(0, 0xffff)
end

local function git_root(cwd)
  if not cwd or cwd == "" then return nil end
  -- git by absolute path: the Rex service's PATH can be bare. Without git the
  -- bookmark keeps its cwd and no repo.
  local r = F.exec{ "git", "-C", cwd, "rev-parse", "--show-toplevel" }
  if type(r) == "table" and r.code == 0 then
    return M.trim(r.stdout)
  end
end

function C.capture(o)
  assert(o.block_id and o.block_id ~= "", "give the terminal's block_id")
  local where = C.locate(o.block_id, o.session_id) or C.locate(o.block_id)
  if not where then error("no block " .. o.block_id .. " in any session", 0) end
  if where.flavor and not where.flavor:find("^com%.superlogical%.terminal") then
    error("block " .. o.block_id .. " is not a terminal (" .. where.flavor .. ")", 0)
  end
  local b = rex.block(o.block_id)

  -- The whole scrollback and screen, one row per line.
  local fmt = bcall(b, "format", {}) or {}
  local lines = M.lines(fmt.content or "")
  local size = bcall(b, "size", {}) or {}
  local modes = bcall(b, "modes", {}) or {}
  local alternate = modes.screen == "alternate"
  local rows = size.rows or 24

  local text = o.text and o.text:gsub("%s+$", "") or ""
  local source = o.source or (text ~= "" and "selection" or "screen")
  local line
  if text == "" then
    -- Nothing given: the bottom of the live screen, up to the cursor.
    local to_cursor = bcall(b, "format", { area = { to = "cursor" } }) or {}
    local cursor_line = #M.lines(to_cursor.content or "")
    local screen_top = math.max(#lines - rows, 0)
    local screen = {}
    for i = screen_top + 1, #lines do screen[#screen + 1] = lines[i] end
    local first
    text, first = M.screen_snippet(screen, cursor_line - screen_top, o.lines or 6)
    if not first then error("nothing to bookmark: the screen is blank and nothing was selected", 0) end
    line = screen_top + (first or 1) - 1
  else
    line = M.find_line(lines, text)
  end
  local height = #M.lines(text)
  local context = line and M.context(lines, line, height, 3) or nil

  -- Which agent runs here, from the resume records Rex keeps and the process.
  local records = bcall(b, "program_resume_records", {}) or {}
  local process = bcall(b, "process", {}) or {}
  local agent = M.detect_agent{ records = records.records, process = process }
  local title = bcall(b, "title", {}) or {}
  local cwd = agent.cwd or (process.foreground or {}).cwd or (process.child or {}).cwd

  local found
  if agent.agent then
    found = T.locate{ agent = agent.agent, session = agent.agent_session, cwd = cwd, text = text, dirs = o.dirs }
  end

  local now = os.time()
  return M.make({
    text = text, context = context, note = o.note, tags = o.tags, source = source,
    session_id = where.session_id, session_label = where.session_label,
    window_id = where.window_id, window_label = where.window_label,
    block_id = o.block_id, block_label = where.block_label, title = title.title,
    line = (not alternate) and line or nil, rows = #lines, screen = alternate and "alternate" or nil,
    cwd = cwd, repo = git_root(cwd) or cwd,
    agent = agent.agent, agent_session = (found and found.session) or agent.agent_session,
    resume = agent.resume,
    transcript = found and found.path, message_id = found and found.message_id,
    message_index = found and found.message_index,
  }, now, C.rand())
end

function C.add(o)
  local bm = C.capture(o)
  S.append(bm, o.file)
  return bm
end

return C
