-- The server's Rex can open a tab that asks which agent to start (packages/agent-picker): Claude,
-- Neon or Codex, with the usage of each. Only the server loads this file (hosts/server/orb.nix), so the
-- Mac's Rex and the orbs are not touched. "@picker@" is the picker's path in the Nix store.
--
-- It takes a key of its own, prefix + a, and leaves ctrl+b c and ctrl+shift+t alone. A client's saved
-- shortcuts (tab_new in config.ini) sit above the bindings of this file, so they would win on those
-- two keys; a key that no client binds has no such trouble. The plain new tab, and the tab's + button,
-- stay what they were. The palette lists the action as New Agent Tab.
local picker = "@picker@"

rex.action{
  name = "agent_tab",
  title = "New Agent Tab",
  description = "Open a tab that asks which agent to start: Claude, Neon or Codex",
  keywords = "agent claude codex neon picker new tab usage",
  run = function()
    local ok, err = rex.session.new_window{
      focus = true,
      layout = { block = {
        flavor = "com.superlogical.terminal.shell",
        label = "agents",
        options = { command = { picker, "--then-shell" } },
      } },
    }
    if not ok then error(err, 0) end
  end,
}

rex.bind("ctrl+b>a", "agent_tab")
