-- New Agent Tab on the Mac (prefix + a, and in the palette). The Rex app resolves keys and the palette with THIS
-- Mac's Rex config, also for a tab that a server hosts, so a binding that only the server has never fires (the
-- server's own agent-tab.lua, hosts/server/orb.nix). This one asks the server that holds the tab you are in to
-- open its own picker tab: ctx.server names that server, and rex.server(name).call is answered by the app, as
-- Custom Blocks (blocks.lua) does it. A tab of this Mac gets the plain new tab. The picker is not on the Mac.
rex.action{
  name = "agent_tab",
  title = "New Agent Tab",
  description = "Open a tab that asks which agent to start: Claude, Neon or Codex (on the server of this tab)",
  keywords = "agent claude codex neon picker new tab usage",
  run = function(ctx)
    if not ctx.server then
      rex.client.queue("client.tab.new")
      return
    end
    local result, err = rex.server(ctx.server).call("client.action", {
      action = "agent_tab",
      origin = ctx.origin,
      session_id = ctx.session_id,
      block_id = ctx.block_id,
    })
    if result == nil and err then error("New Agent Tab on " .. ctx.server .. ": " .. tostring(err), 0) end
  end,
}

rex.bind("ctrl+b>a", "agent_tab")
