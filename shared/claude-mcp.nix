# The MCP servers every Claude Code gets, at user scope (top-level `mcpServers`
# in ~/.claude.json). One list for the orbs (hosts/orb/default.nix seeds it into
# a new orb's ~/.claude.json) and for the server and laptop (home/dev/claude-mcp.nix
# merges it in). To add one, add it here.
#
# Only the server is declared. A server that needs a login (Linear, Fathom: OAuth)
# is logged into once with `claude mcp login NAME --no-browser`; the server's
# ~/Creds/home/.claude/.credentials.json (its mcpOAuth entry) carries those logins
# into new orbs.
{ pkgs }:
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

  # Drive a headless Chromium through DevTools: open the app, read the console
  # and network, take screenshots. Google's server, from npm (not in nixpkgs),
  # pinned; --isolated gives every session a fresh profile.
  chrome-devtools = {
    type = "stdio";
    command = "${pkgs.nodejs}/bin/npx";
    args = [
      "-y"
      "chrome-devtools-mcp@1.16.0"
      "--headless"
      "--isolated"
      "--executablePath"
      "${pkgs.chromium}/bin/chromium"
    ];
  };
}
