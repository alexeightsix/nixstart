# Claude Code's MCP servers on the Mac.
#
#   figma            the official plugin, shared with Linux (claude-plugins.nix)
#   chrome-devtools  below, the server shared/dotfiles/pi/mcp.json uses too
#   fathom           nothing to install: a connector on the claude.ai account, with
#                    Linear, Gmail, Drive and Calendar. It is there once you sign in
#
# Figma asks for a sign-in once: /mcp in Claude Code, then figma, Authenticate.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  jq = lib.getExe pkgs.jq;
  claude = lib.getExe pkgs.claude-code;
  state = "${config.home.homeDirectory}/.claude.json";

  # It opens a Chrome of its own, with a separate profile. Chrome's path is given
  # because Nix's copy is not where the server looks. npx fetches this version once.
  servers.chrome-devtools = {
    type = "stdio";
    command = "${pkgs.nodejs}/bin/npx";
    args = [
      "-y"
      "chrome-devtools-mcp@1.17.0"
      "--executablePath=/Applications/Nix Apps/Google Chrome.app/Contents/MacOS/Google Chrome"
      "--no-usage-statistics"
    ];
    env.PATH = "${pkgs.nodejs}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
  };
in
{
  imports = [ ../../home/dev/claude-plugins.nix ];

  # Claude in Chrome, the extension that lets Claude use your own browser. Linux
  # forces it by policy (system/desktop/apps.nix); a Mac without device management
  # can only offer it, so on a new Mac Chrome asks once to enable it. Start Claude
  # Code with `claude --chrome` to use it.
  home.file."Library/Application Support/Google/Chrome/External Extensions/fcoeoabgfenejglbffodgkkbkcdhcgfn.json".text =
    builtins.toJSON { external_update_url = "https://clients2.google.com/service/update2/crx"; };

  # Through the claude command, since Claude rewrites this file as it runs. Only
  # when the entry is missing or different.
  home.activation.claudeMcp = lib.hm.dag.entryAfter [ "claudePlugins" ] (
    lib.concatStrings (
      lib.mapAttrsToList (name: server: ''
        if ! ${jq} -e --argjson want ${lib.escapeShellArg (builtins.toJSON server)} \
          '.mcpServers[${builtins.toJSON name}] == $want' ${state} >/dev/null 2>&1; then
          run ${claude} mcp remove --scope user ${name} >/dev/null 2>&1 || true
          run ${claude} mcp add-json --scope user ${name} ${lib.escapeShellArg (builtins.toJSON server)} \
            || warnEcho "could not add the ${name} MCP server"
        fi
      '') servers
    )
  );
}
