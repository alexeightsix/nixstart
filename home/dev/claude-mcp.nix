# Claude Code MCP servers (shared/claude-mcp.nix) for the server and the laptop.
#
# ~/.claude.json is rewritten by claude as you use it (trust prompts, history,
# project state), so it is merged rather than linked, like settings.json in
# claude-plugins.nix: `*` is jq's recursive merge, so everything claude wrote for
# itself survives and only the declared `mcpServers` entries are ours.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home or { };

  json = pkgs.formats.json { };

  patch = json.generate "claude-mcp.json" { mcpServers = import ../../shared/claude-mcp.nix { inherit pkgs; }; };

  claudeJson = "${config.home.homeDirectory}/.claude.json";

  jq = lib.getExe pkgs.jq;
in
{
  config = lib.mkIf (cfg.agents or true) {
    home.activation.claudeMcp = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ ! -s ${claudeJson} ]; then
        run install -m 0600 ${json.generate "claude-empty.json" { }} ${claudeJson}
      fi

      # Through a temporary file and an && so that a half-written file is
      # reported rather than truncated.
      run ${jq} -s '.[0] * .[1]' ${claudeJson} ${patch} > ${claudeJson}.nixstart \
        && run mv ${claudeJson}.nixstart ${claudeJson}
      rm -f ${claudeJson}.nixstart
    '';
  };
}
