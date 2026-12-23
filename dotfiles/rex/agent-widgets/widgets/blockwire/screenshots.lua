-- Screenshot scenes for the blockwire workspace (reads a live editor; never writes to it).
--   rex do -s SESSION widgets/blockwire/screenshots.lua root="$PWD" out=widgets/blockwire/screenshots [editor=http://127.0.0.1:7070] [route=route1]
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")

local EDITOR = rex.args.editor or "http://127.0.0.1:7070"
local ROUTE = rex.args.route or "route1"

local function wait_for(b, text)
  local content = ""
  for _ = 1, 200 do
    content = b:format{}.content
    if content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text .. ":\n" .. content)
end

local function open(flavor, options, cols, rows)
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = flavor, options = options } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols, rows = rows }
  return w, b
end

local function shot(b, name, cols, rows, title)
  rex.sleep(0.4)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = cols, rows = rows, title = title }))
  f:close()
  print("wrote " .. path)
end

local wins = {}
local cw, canvas = open("com.agentwidgets.blockwire.workspace", { editor = EDITOR }, 90, 24)
wins[#wins + 1] = cw
wait_for(canvas, "● live")
shot(canvas, "routes", 90, 24, "bw:canvas · Routes")

local tw, tree = open("com.agentwidgets.blockwire.tree", { editor = EDITOR }, 44, 24)
wins[#wins + 1] = tw
canvas:call("place", { route = ROUTE })
wait_for(canvas, "▼")
shot(canvas, "pipeline", 90, 24, "bw:canvas · pipeline")
wait_for(tree, "● live")
-- Select a step from the tree: the canvas follows.
tree:input{ parts = { { key = "down" }, { key = "enter" } } }
rex.sleep(0.5)
shot(tree, "tree", 44, 24, "bw:tree")
shot(canvas, "synced", 90, 24, "bw:canvas · follows the tree")
print("canvas: " .. rex.json.encode(canvas:call("get", {})))
print("tree:   " .. rex.json.encode(tree:call("get", {})))

local dw, down = open("com.agentwidgets.blockwire.workspace",
  { editor = "http://127.0.0.1:7999", project = "/home/vm/dev/test/my-app/project.json" }, 90, 12)
wins[#wins + 1] = dw
wait_for(down, "start it")
shot(down, "editor-down", 90, 12, "bw:canvas · editor down")
down:input{ parts = { { key = "s" } } }
wait_for(down, "Start the editor")
shot(down, "start-confirm", 90, 12, "bw:canvas · start the editor?")

for _, w in ipairs(wins) do rex.session.close_window{ window_id = w.window_id } end
