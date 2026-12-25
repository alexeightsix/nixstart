-- The Orb machines in Rex's menu (hosts/orb/orb.sh): New, Go to and Destroy.
-- Only on a Rex server whose machine has OrbStack.
local orb = io.open("/opt/homebrew/bin/orb")
if not orb then return end
orb:close()

local script = os.getenv("HOME") .. "/nixstart/hosts/orb/orb.sh"

local function run(...)
  local r, err = rex.exec({ script, ... }, { timeout = 25 })
  if r == nil then error(err, 0) end
  if not r.ok then error(r.stderr, 0) end
  return r.stdout
end

local function open(name)
  local session, window = run("open", name):match("(%S+) (%S+)")
  rex.client.queue("session.select", { session_id = session, window_id = window })
end

local function pick(title)
  local items = {}
  for name in run("list"):gmatch("%S+") do
    items[#items + 1] = { id = name, icon = "server" }
  end
  if #items == 0 then error("There are no Orbs. Make one with New Orb…", 0) end
  return rex.ui.pick{ title = title, items = items }
end

rex.action{
  name = "orb_new",
  title = "New Orb…",
  category = "Orbs",
  keywords = "linux machine vm create orbstack connect",
  run = function()
    local name = rex.ui.input{ title = "New Orb", placeholder = "xyz makes orb-xyz", confirm = "Create and connect" }
    if name and name ~= "" then open(name) end
  end,
}

rex.action{
  name = "orb_open",
  title = "Go to Orb…",
  category = "Orbs",
  keywords = "linux machine vm connect orbstack",
  run = function()
    local name = pick("Go to Orb")
    if name then open(name) end
  end,
}

rex.action{
  name = "orb_destroy",
  title = "Destroy Orb…",
  category = "Orbs",
  keywords = "linux machine vm delete remove orbstack",
  run = function()
    local name = pick("Destroy Orb")
    if not name then return end
    local sure = rex.ui.pick{
      title = "Destroy " .. name .. " and everything in it?",
      items = { { id = "no", title = "Keep it" }, { id = "yes", title = "Destroy " .. name } },
    }
    if sure == "yes" then run("destroy", name) end
  end,
}
