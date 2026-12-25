-- Keeps a tab in Rex for every running Orb machine (orb.sh sync). Close one and it
-- comes back, with its shell still going; "Destroy Orb…" is what gets rid of it.
-- Renaming a tab renames the machine, and the other way round.
-- launchd runs this: hosts/macmini/orb.nix
local script = os.getenv("HOME") .. "/nixstart/hosts/orb/orb.sh"

local function sync()
  local r, err = rex.exec({ script, "sync" }, { timeout = 25 })
  if r == nil or not r.ok then print("orb sync: " .. tostring(err or r.stderr)) end
end

local pending
local function soon()
  if pending then pending:cancel() end
  pending = rex.after(0.5, sync)
end

for _, event in ipairs({ "block_closed", "window_closed", "window_label_changed", "session_destroyed", "client_connected" }) do
  rex.on(event, soon)
end
rex.every(20, sync) -- machines started elsewhere
soon()
