# What every agent on the server is told: shared/agents.md, machine-wide, for root too. The
# Orbs get it in their own prompt (hosts/orb).
{ pkgs, ... }:
let
  prompt = builtins.readFile ../../shared/agents.md;
in
{
  environment.systemPackages = [ pkgs.rex-float ];
  environment.etc = {
    "claude-code/CLAUDE.md".text = prompt;
    "codex/config.toml".source = (pkgs.formats.toml { }).generate "codex-config.toml" {
      developer_instructions = prompt;
    };
  };
}
