-- Screenshot scenes for the Orbs GC board, with a fake `orbs`. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/orbsgc/screenshots.lua root="$PWD" out=widgets/orbsgc/screenshots
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")

local FLAVOR = "com.agentwidgets.orbsgc.orbsgc"
local FAKE = rex.args.root .. "/widgets/orbsgc/tests/fixtures/fake-orbs"
local DIR = (os.getenv("TMPDIR") or "/tmp") .. "/orbsgc-fake"
local COLS, ROWS = 60, 12

local function write(path, text)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

local function wait_for(b, text)
  for _ = 1, 100 do
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text)
end

local function scene(name, json, expect, options, fail)
  rex.exec({ "mkdir", "-p", DIR })
  os.remove(DIR .. "/fail")
  write(DIR .. "/orbs.json", json)
  if fail then write(DIR .. "/fail", "") end
  options = options or {}
  options.orbs = FAKE
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = COLS, rows = ROWS }
  wait_for(b, expect)
  rex.sleep(0.2)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = COLS, rows = ROWS, title = "Orbs GC board" }))
  f:close()
  rex.session.close_window{ window_id = w.window_id }
  print("wrote " .. path)
end

-- 1. Typical use: one orb about to go, one a while away, the rest kept.
scene("board", [==[[
 {"name":"orb-navy-badger","state":"running","priority":"normal","gc_left":0},
 {"name":"orb-quick-fox","state":"running","priority":"normal","gc_left":2700},
 {"name":"orb-tidy-owl","state":"running","priority":"high","gc_left":40},
 {"name":"orb-calm-moth","state":"running","priority":"normal","gc_left":420},
 {"name":"orb-old-crane","state":"stopped","priority":"low","gc_left":0}
]]==], "orb-tidy-owl")

-- 2. Nothing is marked: every orb is kept.
scene("all-kept", [==[[
 {"name":"orb-navy-badger","state":"running","priority":"normal","gc_left":0},
 {"name":"orb-old-crane","state":"stopped","priority":"low","gc_left":0}
]]==], "0 marked")

-- 3. The daemon is not running.
scene("daemon-down", "[]", "can't read the orbs", nil, true)
