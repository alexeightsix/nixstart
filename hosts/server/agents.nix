# What every agent on the server is told: shared/agents.md and hosts/server/prompt.md (this
# machine, and its tabs), machine-wide, for root too. The Orbs get shared/agents.md in their own
# prompt (hosts/orb), with their own text for being in an orb.
#
# Where each agent reads it:
#   Claude Code   /etc/claude-code/CLAUDE.md                       (managed instructions)
#   Codex         developer_instructions in /etc/codex/config.toml (managed config)
#   Antigravity   ~/.gemini/GEMINI.md, its global rules file. It has no file for the whole
#                 machine, so the user's own is linked to the text, and left alone where it exists.
{ pkgs, ... }:
let
  prompt = builtins.readFile ../../shared/agents.md + "\n" + builtins.readFile ./prompt.md;
  tab-title = pkgs.callPackage ../../packages/tab-title { };
in
{
  environment.systemPackages = [
    pkgs.rex-float
    tab-title
  ];
  environment.etc = {
    "claude-code/CLAUDE.md".text = prompt;
    # A string in JSON is one in TOML too (as in orbs). pkgs.formats.toml would build json2x, a Rust tool, for any new text.
    "codex/config.toml".source = pkgs.writeText "codex-config.toml" "developer_instructions = ${builtins.toJSON prompt}\n";
    "agents/server.md".text = prompt;
  };
  # `L`: made where there is none, never over a file of the user's own.
  systemd.tmpfiles.rules = [ "L /home/server/.gemini/GEMINI.md - - - - /etc/agents/server.md" ];
}
