# The MCP servers every Claude Code gets, at user scope (top-level `mcpServers`
# in ~/.claude.json). One list for the orbs (hosts/orb/default.nix seeds it into
# a new orb's ~/.claude.json) and for the server and laptop (home/dev/claude-mcp.nix
# merges it in). To add one, add it here.
#
# Only the server is declared. A server that needs a login (Linear, Fathom: OAuth) is
# logged into once per machine with `claude mcp login NAME --no-browser`.
{
  # Meeting recordings and transcripts (Fathom's own server; OAuth).
  fathom = {
    type = "http";
    url = "https://api.fathom.ai/mcp";
  };

  linear = {
    type = "http";
    url = "https://mcp.linear.app/mcp";
  };
}
