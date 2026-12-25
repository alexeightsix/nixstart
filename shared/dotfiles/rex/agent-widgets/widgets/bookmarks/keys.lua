-- Bookmarks key bindings and actions. Runs in the Rex config (init.lua), not
-- in the plugin: only the config can bind keys and ask the user questions.
-- plugins.lua requires it.
--
-- Actions (also in the command palette):
--   bookmark          Bookmark the focused terminal: the text selected in it
--                     last (within 10 minutes), or else the bottom of its screen.
--                     Asks for an optional note; Esc cancels.
--   bookmarks_toggle  Open the bookmarks pane beside the focused pane, or close
--                     it if this window has one.
--
-- Default keys: ctrl+shift+b (bookmark) and ctrl+shift+alt+b (toggle the pane).
-- Change or turn them off before the require in ~/.config/rex/init.lua:
--   agentwidgets_bookmark_keys = { add = "ctrl+alt+b", toggle = false }
--   agentwidgets_bookmark_keys = false        -- no keys; the actions stay
-- Or take them away after it:  rex.unbind("ctrl+shift+b")

local here = (... or "widgets.bookmarks.keys"):match("^(.*)%.keys$") or "widgets.bookmarks"
local M = require(here .. ".model")
local C = require(here .. ".capture")
local S = require(here .. ".store")

local FLAVOR = "com.agentwidgets.bookmarks.bookmarks"
local SELECTION_TTL = 600

math.randomseed(os.time())

-- The bookmarks plugin records the last text selected in each terminal
-- (bookmarks.lua: rex.on in init.lua does nothing in this Rex), in
-- store.lua's selections file.
local function last_selection(block_id)
  return S.last_selection(block_id, os.time(), SELECTION_TTL)
end

-- Find the window that holds a block and whether a bookmarks pane is in it.
local function window_of(session_id, block_id)
  local view = C.view(session_id)
  for _, w in ipairs(view and view.windows or {}) do
    local has, mine
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block_id then mine = true end
        if b.flavor == FLAVOR then has = b.block_id end
      end
    end
    if mine then return w, has end
  end
end

rex.action{
  name = "bookmark",
  title = "Bookmark",
  description = "Bookmark the focused terminal: the text you selected in it, or the bottom of its screen.",
  args = { note = "string?" },
  run = function(ctx, args)
    local block_id = ctx.block_id
    if not block_id then return end
    local text = last_selection(block_id)
    local preview = M.headline({ text = text or "" })
    -- With a note argument (rex do bookmark note=...), don't ask.
    local note = args and args.note
    if note == nil then
      note = rex.ui.input{
        title = text and ("Bookmark \"" .. preview:sub(1, 40) .. "\"") or "Bookmark the bottom of this screen",
        placeholder = "Note (optional)",
        confirm = "Bookmark",
      }
      if note == nil then return end
    end
    -- No pcall: Rex API calls can't run inside one.
    local bm = C.add{ block_id = block_id, session_id = ctx.session_id, text = text, note = note,
      source = text and "selection" or "screen" }
    S.forget_selection(block_id)
    return { id = bm.id, agent = bm.agent }
  end,
}

rex.action{
  name = "bookmarks_toggle",
  title = "Toggle Bookmarks",
  description = "Open the bookmarks pane beside the focused pane, or close it.",
  run = function(ctx)
    if not ctx.session_id then return end
    local w, open = window_of(ctx.session_id, ctx.block_id)
    if open then
      rex.call("block.close", { session_id = ctx.session_id, block_id = open })
      return { closed = open }
    end
    local anchor = ctx.block_id or (w and w.focused_block_id)
    local r = rex.call("session.new_split", {
      session_id = ctx.session_id, anchor_id = anchor, direction = "horizontal", side = "after", ratio = 0.62, focus = true,
      layout = { block = { flavor = FLAVOR, label = "bookmarks" } },
    })
    return { opened = r and r.block_ids and r.block_ids[1] }
  end,
}

local keys = agentwidgets_bookmark_keys
if keys ~= false then
  keys = type(keys) == "table" and keys or {}
  local add = keys.add == nil and "ctrl+shift+b" or keys.add
  local toggle = keys.toggle == nil and "ctrl+shift+alt+b" or keys.toggle
  if add then rex.bind(add, "bookmark") end
  if toggle then rex.bind(toggle, "bookmarks_toggle") end
end
