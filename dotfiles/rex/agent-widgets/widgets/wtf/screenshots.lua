-- Screenshot scenes for WTF. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/wtf/screenshots.lua root="$PWD" out=widgets/wtf/screenshots
-- Every scene uses the made-up fixture cache (widgets/wtf/fixtures/cache) and
-- tests/fake-gather.sh, so no real ticket or meeting content is ever captured.
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")

local FLAVOR = "com.agentwidgets.wtf.wtf"
local WDIR = rex.args.root .. "/widgets/wtf"
local COLS, ROWS = 120, 32

local function sh(cmd)
  local r = rex.exec({ "sh", "-c", cmd })
  assert(r and r.code == 0, cmd .. ": " .. tostring(r and r.stderr))
  return (r.stdout or ""):gsub("%s+$", "")
end
local TMP = sh("mktemp -d")
local n = 0

local function wait_for(b, text)
  for _ = 1, 160 do
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text .. ":\n" .. b:format{}.content)
end

local function keys(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

local function scene(name, steps, expect, cols, rows)
  n = n + 1
  local cache = TMP .. "/c" .. n
  sh("cp -r '" .. WDIR .. "/fixtures/cache' '" .. cache .. "'")
  local options = { cache = cache, gatherer = WDIR .. "/tests/fake-gather.sh", autostart = false }
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } })
  local b = assert(rex.block(w.block_ids[1]))
  cols, rows = cols or COLS, rows or ROWS
  b:resize{ columns = cols, rows = rows }
  wait_for(b, "Tickets")
  if steps then steps(b) end
  wait_for(b, expect)
  rex.sleep(0.3)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = cols, rows = rows, title = "WTF" }))
  f:close()
  rex.session.close_window{ window_id = w.window_id }
  print("wrote " .. path)
end

-- 1. Just opened: every open ticket on the right, recent activity on the left.
scene("overview", nil, "Recent commits")

-- 2. A ticket picked: its brief, with each source's status.
scene("brief", function(b)
  b:call("select", { ticket = "ACME-142" })
end, "Who's involved")

-- 3. The GitHub tab: the PR's state, review, checks and conversation.
scene("github", function(b)
  b:call("select", { ticket = "ACME-142", tab = "github" })
end, "e2e-checkout")

-- 4. The Meetings tab: Fathom excerpts with timestamps.
scene("meetings", function(b)
  b:call("select", { ticket = "ACME-142", tab = "meetings" })
end, "Pricing API sync")

-- 5. A ticket with no context yet, being gathered.
scene("gathering", function(b)
  keys(b, "j", "enter")
end, "gathering:")

-- 6. Narrow pane, searching the list.
scene("search", function(b)
  keys(b, "f", "f")
  b:call("set_filter", { query = "checkout" })
end, "/checkout", 72, 16)

sh("rm -rf '" .. TMP .. "'")
