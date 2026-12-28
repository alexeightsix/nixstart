-- Rex on macOS (hosts/studio/home.nix): the keys of config.ini and
-- Ghostty, with the ctrl+b prefix. Colours, font and the rest are
-- app settings, not Lua: hosts/studio/rex-settings.sh sets them.
-- After editing: rex config check && rex config reload

-- The shortcuts, shared with the server
require("keys")

-- The Orbs in the menu
require("orbs")

-- The blocks that plugins add: prefix + w
require("blocks")

-- New Agent Tab on a tab that a server hosts: prefix + a, prefix + c, ctrl+shift+t (hand-placed overlay:
-- agent-forward-standard.lua; undo with studio-agent-forward.sh rollback)
require("agent-forward-standard")

-- The checklist widget (shared/dotfiles/rex/agent-widgets). It needs a Rex server
-- 1.1.0-preview.2 or newer; older ones log a warning and skip it.
require("agentwidgets.plugins")

-- The drafts of every agent's prompt (agentvim, hosts/studio/home.nix): prefix + d
require("agentvim.plugin")
rex.bind("ctrl+b>d", "agentvim_drafts")
