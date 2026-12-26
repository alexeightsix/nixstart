-- Rex on macOS (hosts/studio/home.nix): the keys of config.ini and
-- Ghostty, with the ctrl+b prefix. Colours, font and the rest are
-- app settings, not Lua: hosts/studio/rex-settings.sh sets them.
-- After editing: rex config check && rex config reload
local bind = rex.bind

-- The prefix itself, and Ctrl+L, which moves between panes below.
bind("ctrl+b>b", "pane.send_key", { key = "ctrl+b" })
bind("ctrl+b>ctrl+l", "pane.send_key", { key = "ctrl+l" })
bind("ctrl+b>shift+r", "client.config.reload")

-- Win+P and Ctrl+P are the command palette, as Cmd+Shift+P is. Rex's own Cmd+P is Go to Anything.
bind("cmd+p", "client.palette.toggle")
bind("ctrl+p", "client.palette.toggle")
bind("ctrl+b>ctrl+p", "pane.send_key", { key = "ctrl+p" }) -- for what runs in the pane

-- Tabs and sessions
bind("ctrl+b>c", "client.tab.new")
bind("ctrl+shift+t", "client.tab.new")
bind("ctrl+b>r", "client.tab.rename")
bind("ctrl+b>.", "client.tab.next")
bind("ctrl+b>p", "client.tab.previous")
bind("ctrl+shift+left", "client.tab.move", { direction = "backward" })
bind("ctrl+shift+right", "client.tab.move", { direction = "forward" })
bind("ctrl+b>tab", "client.navigate.back")
bind("ctrl+b>n", "session.new")
bind("ctrl+shift+n", "session.new")
for i = 1, 8 do
  bind("f" .. i, "client.tab.goto", { index = i })
end

-- Panes
bind("ctrl+b>shift+5", "pane.split", { direction = "right" })
bind("ctrl+b>v", "pane.split", { direction = "right" })
bind("ctrl+b>shift+'", "pane.split", { direction = "down" })
bind("ctrl+b>-", "pane.split", { direction = "down" })
bind("ctrl+b>x", "pane.close")
bind("ctrl+shift+w", "pane.close")
bind("ctrl+b>z", "pane.zoom")
bind("ctrl+shift+enter", "pane.zoom")

-- Sticky resize: prefix + ctrl+arrow, then arrows or hjkl; Esc or q leaves.
for key, dir in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  bind("ctrl+" .. key, "pane.focus", { direction = dir })
  bind("ctrl+b>" .. key, "pane.focus", { direction = dir })
  bind("ctrl+b>shift+" .. key, "pane.resize", { direction = dir })
  bind("ctrl+b>ctrl+" .. dir, "client.mode.enter", { name = "resize" })
  bind("resize/" .. key, "pane.resize", { direction = dir })
  bind("resize/" .. dir, "pane.resize", { direction = dir })
end
bind("resize/escape", "client.mode.exit")
bind("resize/q", "client.mode.exit")

-- The sidebar's tabs with Vim's keys: prefix + s, then j and k; Enter, l, q or Esc go back
-- to the pane. Until then other keys do nothing.
rex.mode("tabs", { exclusive = true })
bind("ctrl+b>s", "client.mode.enter", { name = "tabs" })
for key, action in pairs({ j = "next", down = "next", k = "previous", up = "previous" }) do
  bind("tabs/" .. key, "client.tab." .. action)
end
bind("tabs/g>g", "client.tab.goto", { index = 1 })
bind("tabs/shift+g", "client.tab.goto", { index = -1 })
bind("tabs/shift+j", "client.tab.move", { direction = "forward" })
bind("tabs/shift+k", "client.tab.move", { direction = "backward" })
bind("tabs//", "client.sidebar.filter.focus")
for _, key in ipairs({ "enter", "l", "q", "escape" }) do
  bind("tabs/" .. key, "client.mode.exit")
end

-- Scrollback
bind("ctrl+up", "client.scroll.lines", { count = -1 })
bind("ctrl+down", "client.scroll.lines", { count = 1 })
bind("ctrl+shift+f", "client.find.open")
bind("ctrl+b>[", "pane.copy_mode.enter")

-- The Orbs in the menu
require("orbs")

-- The checklist widget (shared/dotfiles/rex/agent-widgets). It needs a Rex server
-- 1.1.0-preview.2 or newer; older ones log a warning and skip it.
require("agentwidgets.plugins")

-- The drafts of every agent's prompt (agentvim, hosts/studio/home.nix): prefix + d
require("agentvim.plugin")
bind("ctrl+b>d", "agentvim_drafts")
