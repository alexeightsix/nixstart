-- Jump to a bookmark.
--
--   J.jump(bm, { client_ids?, context_flavor?, dirs? }) -> result
--
-- 1. The pane still exists: focus its session, window and block in every
--    Rex app given (or every connected app), and scroll the client's view to
--    the bookmarked line when the text is in the scrollback. Programs that
--    draw on the alternate screen, such as Claude Code, have no scrollback to
--    scroll, so the result says scrolled = false.
--    -> { mode = "pane", session_id, window_id, block_id, scrolled, line }
-- 2. The pane is gone but the agent's transcript is on disk: open a new tab
--    in the bookmark's session (or a new session with its label) that runs the
--    agent's resume command in the original folder, beside a bookmarks pane
--    showing the bookmarked message and its neighbours.
--    -> { mode = "resumed", session_id, window_id, block_id, command }
-- 3. Neither: -> { mode = "gone" }; show the saved snippet.

local here = (... or ""):match("^(.*)%.jump$") or (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/bookmarks"):gsub("/", ".")
local M = require(here .. ".model")
local C = require(here .. ".capture")
local T = require(here .. ".transcripts")
local F = require(here:gsub("widgets%.bookmarks$", "") .. "scripts.lib.find_program")

local J = {}

local FLAVOR = "com.agentwidgets.bookmarks.bookmarks"

local function call(method, args)
  return rex.call(method, args or {})
end

-- Connected Rex apps, optionally only those attached to a session.
function J.app_clients(session_id)
  local list = call("client.list", {}) or {}
  local all, attached = {}, {}
  for _, c in ipairs(list.clients or {}) do
    if c.info and c.info.kind == "app" and c.connection_state ~= "disconnected" then
      all[#all + 1] = c.client_id
      for _, s in ipairs(c.session_ids or {}) do
        if s == session_id then attached[#attached + 1] = c.client_id end
      end
    end
  end
  if session_id and #attached > 0 then return attached end
  return all
end

local function perform(client_id, action, args, extra)
  local req = { client_id = client_id, action = action, args = args, timeout_ms = 1500 }
  for k, v in pairs(extra or {}) do req[k] = v end
  return call("client.perform", req)
end

-- Show a session's window in each client.
function J.show(clients, session_id, window_id, block_id)
  if block_id then call("session.focus_block", { session_id = session_id, block_id = block_id }) end
  for _, c in ipairs(clients) do
    perform(c, "session.select", { session_id = session_id, window_id = window_id }, { session_id = session_id })
  end
end

-- Scroll each client's view of a block so `line` (0-based row from the top of
-- the scrollback) sits near the top, with two rows of context above.
function J.scroll(clients, session_id, block_id, line)
  local ok = false
  for _, c in ipairs(clients) do
    local a = perform(c, "client.scroll.top", nil, { session_id = session_id, block_id = block_id })
    local count = math.max(line - 2, 0)
    local b = count == 0 or perform(c, "client.scroll.lines", { count = count }, { session_id = session_id, block_id = block_id })
    if a and b then ok = true end
  end
  return ok
end

local function session_exists(id)
  return id and C.view(id) ~= nil
end

function J.jump(bm, o)
  o = o or {}
  local where = bm.block_id and C.locate(bm.block_id, bm.session_id) or (bm.block_id and C.locate(bm.block_id))
  if where then
    local clients = o.client_ids or J.app_clients(o.from_session or where.session_id)
    J.show(clients, where.session_id, where.window_id, bm.block_id)
    local result = { mode = "pane", session_id = where.session_id, window_id = where.window_id, block_id = bm.block_id, scrolled = false }
    local b = rex.block(bm.block_id)
    local modes = b and b:call("modes", {})
    if modes and modes.screen ~= "alternate" then
      local fmt = b:call("format", {}) or {}
      local line = M.find_line(M.lines(fmt.content or ""), bm.text)
      if line then
        result.line = line
        result.scrolled = J.scroll(clients, where.session_id, bm.block_id, line)
      end
    else
      result.reason = "the program in this pane draws on the alternate screen, which has no scrollback to scroll"
    end
    return result
  end

  local cmd = M.resume_command(bm)
  -- Resume when the transcript is on disk, with the message beside it, or
  -- when no transcript was ever found (the agent may keep it elsewhere): then
  -- resume without the context pane. A transcript that was found and is now
  -- gone means the session is gone.
  local have_transcript = bm.transcript and T.readable(bm.transcript)
  if cmd and (have_transcript or not bm.transcript) then
    local session_id = bm.session_id
    if not session_exists(session_id) then
      local s, err = call("session.create", { label = bm.session_label or "bookmarks" })
      if not s then return { mode = "error", reason = "could not create a session: " .. tostring(err) } end
      session_id = s.session_id
    end
    -- Through the user's login shell ($SHELL -lc), not the Rex service's PATH,
    -- which can be bare: the user's own PATH order picks the agent (a
    -- ~/.local/bin/claude over a stale /usr/local/bin/claude) and lets a
    -- `#!/usr/bin/env node` program find node.
    local run = F.login_command(cmd)
    local terminal = { block = { flavor = "com.superlogical.terminal.shell", label = bm.block_label or bm.agent,
      options = { command = run, cwd = bm.cwd } } }
    local layout = terminal
    if o.context ~= false and have_transcript then
      layout = { split = { direction = "horizontal", ratio = 0.62, before = terminal,
        after = { block = { flavor = o.context_flavor or FLAVOR, label = "bookmark",
          options = { view = "context", id = bm.id } } } } }
    end
    local w, err = call("session.new_window", { session_id = session_id, window_label = bm.window_label, layout = layout })
    if not w then return { mode = "error", reason = "could not open a tab to resume the session: " .. tostring(err) } end
    -- The plugin's connection made these blocks and so owns their size; give
    -- them up so the Rex app that shows them can size them.
    call("session.disown_block", { session_id = session_id, block_ids = w.block_ids })
    local clients = o.client_ids or J.app_clients(o.from_session or session_id)
    J.show(clients, session_id, w.window_id, w.block_ids[1])
    return { mode = "resumed", session_id = session_id, window_id = w.window_id, block_id = w.block_ids[1],
      context_block_id = w.block_ids[2], command = cmd }
  end

  local result = { mode = "gone" }
  if bm.agent and not cmd then result.reason = "the bookmark has no agent session ID to resume"
  elseif bm.agent then result.reason = "the agent's transcript is gone: " .. bm.transcript
  else result.reason = "the pane is closed and no agent session was recorded" end
  return result
end

return J
