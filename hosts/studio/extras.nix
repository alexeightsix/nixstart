# The VM exists for coding agents (studio.sh, herdr), so it carries only what
# they use: their CLIs and the tools they call, plus htop to watch them. No
# editors or shell comforts.
{ pkgs, ... }:
let
  # Agent CLIs; any name missing from this nixpkgs is skipped instead of breaking the build.
  agentNames = [ "claude-code" "codex" "gemini-cli" "github-copilot-cli" "opencode" ];
  agents = builtins.filter (p: p != null) (map (n: pkgs.${n} or null) agentNames);
in {
  nixpkgs.config.allowUnfree = true;
  # The Hyper-V console logs in as studio: the way in when the network is down.
  services.getty.autologinUser = "studio";
  environment.systemPackages = with pkgs; [
    git curl ripgrep fd jq rsync tmux htop
    (callPackage ../../packages/herdr-app { }).core # herdr-core (hc), the Herdr server
  ] ++ agents;
}
