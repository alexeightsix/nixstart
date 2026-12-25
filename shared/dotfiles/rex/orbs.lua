-- The Orbs in Rex's menu, from the orbs package, on a machine that runs them.
local plugin = "/run/current-system/sw/share/orbs/rex/orbs.lua"
local file = io.open(plugin)
if file then
  file:close()
  dofile(plugin)
end
