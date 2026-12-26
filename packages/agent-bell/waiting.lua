-- Prints the panes of a Rex server whose program waits for you, one JSON list for each
-- change: rex do waiting.lua --all. A program says so itself (OSC 7501), as Claude Code does.
local last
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
              out[#out + 1] = {
                block = b.block_id, session = s.session_id, window = w.window_id,
                tab = w.label or b.label or "", kind = r.kind or "", app = r.app or "",
                msg = r.msg or "", since = r.updated_at or "",
              }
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
