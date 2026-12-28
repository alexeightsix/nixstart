# Every home-manager module in this repository. Nothing in here reads
# `osConfig`; system/home.nix passes in what the modules need.
{ config, ... }:
{
  imports = [
    ./options.nix
    ./checkout.nix
    ./seeded-files.nix

    ./shell/zsh.nix
    ./shell/aliases.nix
    ./shell/atuin.nix
    ./shell/tools.nix

    ./desktop/wm/i3.nix
    ./desktop/wm/statusbar.nix
    ./desktop/wm/picom.nix

    ./desktop/display/outputs.nix
    ./desktop/display/dock.nix
    ./desktop/display/wallpaper.nix

    ./desktop/power/battery.nix
    ./desktop/power/idle.nix

    ../packages/control-panel/home.nix
    ../packages/backup-dev/home.nix

    ./desktop/apps/ghostty.nix
    ./desktop/apps/vicinae.nix
    ./desktop/apps/flameshot.nix
    ./desktop/apps/dunst.nix
    ./desktop/apps/gtk.nix
    ./desktop/apps/network.nix
    ./desktop/apps/google-drive.nix
    ./desktop/apps/hex.nix
    ./desktop/apps/vault-sync.nix

    ./dev/git.nix
    ./dev/neovim.nix
    ./dev/toolchains.nix
    ./dev/agents.nix
    ./dev/agent-prompt.nix
    ./dev/claude-plugins.nix
    ./dev/claude-mcp.nix
    ./dev/pi.nix
    ./dev/vscode.nix
    ./dev/rex.nix
  ];

  home.username = config.nixstart.home.user.name;
  home.homeDirectory = "/home/${config.nixstart.home.user.name}";

  xdg.enable = true;

  programs.home-manager.enable = true;
}
