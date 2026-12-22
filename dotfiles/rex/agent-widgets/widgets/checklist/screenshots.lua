-- Screenshot scenes for the checklist. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/checklist/screenshots.lua root="$PWD" out=widgets/checklist/screenshots
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")

local FLAVOR = "com.agentwidgets.checklist.checklist"
local COLS, ROWS = 60, 12

local function wait_for(b, text)
  for _ = 1, 100 do
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text)
end

local function scene(name, options, steps, expect, rows)
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = COLS, rows = rows or ROWS }
  if steps then steps(b) end
  wait_for(b, expect)
  rex.sleep(0.2)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = COLS, rows = rows or ROWS, title = "Checklist" }))
  f:close()
  rex.session.close_window{ window_id = w.window_id }
  print("wrote " .. path)
end

local function keys(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

-- 1. A checklist in progress, cursor on the next open item.
scene("in-progress", {
  title = "Release v1.2",
  items = {
    { text = "Freeze the main branch", done = true },
    { text = "Run the full test suite", done = true },
    { text = "Update CHANGELOG.md", done = true },
    "Tag the release",
    "Publish packages",
    "Announce in #releases",
  },
}, function(b) keys(b, "j", "j", "j") end, "3/6")

-- 2. An agent's plan, built and updated through methods.
scene("agent-plan", { title = "Fix login redirect loop" }, function(b)
  b:call("add", { items = {
    "Reproduce with an expired session cookie",
    "Find where /login redirects back to itself",
    "Write a failing test",
    "Fix the redirect check in auth middleware",
    "Run the auth test suite",
    "Open a pull request",
  } })
  b:call("check", { index = 1 })
  b:call("check", { index = 2 })
  b:call("check", { text = "write a failing" })
  b:call("set_status", { text = "fix the redirect", status = "doing" })
  b:call("set_status", { text = "open a pull", status = "blocked" })
  keys(b, "j", "j", "j")
end, "3/6")

-- 3. Everything done.
scene("all-done", {
  title = "Morning routine",
  items = {
    { text = "Coffee", done = true },
    { text = "Inbox to zero", done = true },
    { text = "Review open pull requests", done = true },
    { text = "Standup notes", done = true },
  },
}, nil, "all done", 10)

-- 4. Adding an item with the a key.
scene("add-item", {
  title = "Groceries",
  items = { "Oat milk", { text = "Eggs", done = true }, "Sourdough" },
}, function(b)
  keys(b, "j", "j", "a")
  wait_for(b, "New item")
  b:input{ parts = { { text = "Lemons" } } }
end, "Lemons", 10)

-- 5. Filtered to one status with the f key.
scene("filtered", {
  title = "Launch the docs site",
  items = {
    { text = "Pick a static site generator", status = "done" },
    { text = "Migrate the getting-started guide", status = "doing" },
    { text = "Custom domain: waiting on DNS access", status = "blocked" },
    { text = "Search: needs an API key from ops", status = "blocked" },
    "Write the API reference",
    "Announce it",
  },
}, function(b) keys(b, "f", "f", "f") end, "[blocked 2]", 9)

-- 6. A new, empty checklist.
scene("empty", { title = "Ideas" }, nil, "Nothing here yet", 7)
