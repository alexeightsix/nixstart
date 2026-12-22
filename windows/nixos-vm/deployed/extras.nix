{ pkgs, lib, ... }:
let
  # Agent CLIs; any name missing from this nixpkgs is skipped instead of breaking the build.
  agentNames = [ "claude-code" "codex" "gemini-cli" "github-copilot-cli" "opencode" ];
  agents = builtins.filter (p: p != null) (map (n: pkgs.${n} or null) agentNames);
in {
  nixpkgs.config.allowUnfree = true;
  # Local Hyper-V console logs in as vm automatically (no password on this account).
  services.getty.autologinUser = "vm";
  virtualisation.docker.enable = true;
  security.sudo.wheelNeedsPassword = false;
  users.users.vm.extraGroups = [ "docker" ];
  users.users.vm.shell = pkgs.zsh;
  programs.zsh.enable = true;
  programs.zsh.interactiveShellInit = ''
    eval "$(${pkgs.zoxide}/bin/zoxide init zsh)"
    eval "$(${pkgs.atuin}/bin/atuin init zsh)"
  '';
  programs.neovim = { enable = true; defaultEditor = true; viAlias = true; vimAlias = true; };
  environment.systemPackages = with pkgs; [ git curl wget htop tmux rsync atuin zoxide ripgrep fd jq ] ++ agents;
}
