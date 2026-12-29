-- Prints the panes of a Rex server whose program waits for you, one JSON list for each
-- change: rex do waiting.lua --all. A program says so itself (OSC 7501), as Claude Code does.
local last

-- What else is known of the pane, for the notification.
local function about(session, b, label)
  local function ask(method)
    return rex.call("block.method", { session_id = session, block_id = b.block_id, method = method, args = {} }) or {}
  end
  local p, title = ask("process"), ask("title").title or ""
  local cwd = (ask("pwd").pwd or ""):gsub("^file://[^/]*", ""):gsub("%%(%x%x)", function(x) return string.char(tonumber(x, 16)) end)
  if cwd == "" then cwd = p.foreground and p.foreground.cwd or "" end
  if (label or ""):match("^Window %x+$") then label = nil end -- it has no name
  return { pid = p.child and p.child.pid or 0, title = title, cwd = cwd, pane = b.label or "",
    tab = label or (title ~= "" and title) or b.label or "" }
end

local function look()
  local all = rex.call("session.list")
  if not all then rex.stop(1) end -- the server went away
  local out = {}
  for _, s in ipairs(all.sessions or {}) do
    -- Calls about a session only work once attached to it.
    local a = rex.session.attach{ session_id = s.session_id }
    for _, w in ipairs(a and a.view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          local st = b.flavor == "com.superlogical.terminal.shell" and rex.call("block.method", {
            session_id = s.session_id, block_id = b.block_id, method = "program_status", args = {},
          })
          for _, r in ipairs(st and st.records or {}) do
            if r.state == "blocked" then
              local one = about(s.session_id, b, w.label)
              one.block, one.session, one.window = b.block_id, s.session_id, w.window_id
              one.kind, one.app, one.msg, one.since = r.kind or "", r.app or "", r.msg or "", r.updated_at or ""
              out[#out + 1] = one
            end
          end
        end
      end
    end
  end
  local text = rex.json.encode(rex.json.array and rex.json.array(out) or out)
  if text ~= last then
    print(text)
    last = text
  end
end
look()
rex.every(2, look)
