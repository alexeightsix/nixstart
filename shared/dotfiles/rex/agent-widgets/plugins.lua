-- Declares every widget in this repo as a Rex block plugin.
--
-- Loaded by this repo's init.lua (for development and tests) and, after
-- scripts/install.sh, from ~/.config/rex/init.lua as require("agentwidgets.plugins").
-- The prefix of the module name tells us where the repo sits under the config folder.
local prefix = (... or ""):match("^(.*)plugins$") or ""

-- version: the widget's semver, which widgets.json `requires` ranges are
-- checked against (scripts/lib/widgets_plan.lua reads this table; Rex itself
-- exposes no plugin version). Bump the major version when you break the
-- widget's options, methods or events, the minor version for additions, and
-- the patch version for fixes. A widget without a version only satisfies a
-- requires of "*".
local widgets = {
  { name = "com.agentwidgets.checklist", module = "widgets.checklist.checklist", version = "1.0.0" },
  { name = "com.agentwidgets.planner", module = "widgets.planner.planner", version = "1.0.1" },
  { name = "com.agentwidgets.orchestrator", module = "widgets.orchestrator.orchestrator", version = "1.1.1" },
  { name = "com.agentwidgets.composelogs", module = "widgets.composelogs.composelogs", version = "1.1.0" },
  { name = "com.agentwidgets.bookmarks", module = "widgets.bookmarks.bookmarks", version = "1.2.1" },
  { name = "com.agentwidgets.wtf", module = "widgets.wtf.wtf", version = "1.1.0" },
  { name = "com.agentwidgets.blockwire", module = "widgets.blockwire.blockwire", version = "1.0.2" },
  { name = "com.agentwidgets.orbsgc", module = "widgets.orbsgc.orbsgc", version = "1.0.0" },
}

if not (rex and rex.plugin) then
  -- Lua block types arrived in Rex 1.1.0-preview.2; older servers skip them.
  if rex and rex.log then
    rex.log("warn", "agent-widgets: this Rex has no rex.plugin; widgets need Rex 1.1.0-preview.2 or newer")
  end
  return widgets
end

for _, w in ipairs(widgets) do
  rex.plugin{ name = w.name, module = prefix .. w.module }
end

-- Bookmarks also need the config side: its key bindings and actions (only
-- init.lua can bind keys and ask questions). The plugin tracks selections.
-- Set agentwidgets_bookmark_keys before requiring this file to change the keys.
require(prefix .. "widgets.bookmarks.keys")

return widgets
