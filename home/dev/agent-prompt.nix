# What every agent is told: shared/agents.md, for Claude Code and Codex. Pi gets it from
# shared/dotfiles/pi/link.sh. Linked into the checkout, so an edit applies at once, and only
# where there is no file of your own.
{ config, lib, ... }:
let
  # The Mac (hosts/studio/home.nix) imports this file without the nixstart options.
  cfg = config.nixstart.home or { };
  source = "${
    cfg.checkout or "${config.home.homeDirectory}/${import ../../lib/checkout.nix}"
  }/shared/agents.md";
in
{
  config = lib.mkIf (cfg.agents or true) {
    home.activation.agentPrompt = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      for file in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md"; do
        if [[ ! -e "$file" || "$file" -ef "${source}" ]]; then
          run mkdir -p "$(dirname "$file")"
          run ln -sfn "${source}" "$file"
        else
          warnEcho "$file is your own, so agents don't get ${source}"
        fi
      done
    '';
  };
}
