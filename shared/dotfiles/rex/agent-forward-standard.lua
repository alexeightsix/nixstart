-- Optional: the standard new-tab keys (prefix + c, ctrl+shift+t) open the picker too, in a tab that a server
-- hosts; in a tab of this Mac they stay the plain new tab (agent_tab of agent-forward.lua falls back to it).
-- The tab's + button is not covered: it is a client action that no config can take over.
require("agent-forward")
rex.bind("ctrl+b>c", "agent_tab")
rex.bind("ctrl+shift+t", "agent_tab")
