# home-manager for the Mac user: Rex's terminfo and config, git and Neovim
# from shared/.
{ inputs, ... }:
{
  imports = [ inputs.rex.homeManagerModules.default ];

  # The rex command (preview channel); Rex.app runs the server, so
  # services.rex stays off (Rex's own advice for macOS).
  programs.rex = {
    enable = true;
    sshGuard = false; # it would take over ~/.ssh/config, as on Linux
  };

  # git and delta settings from shared/, without name or email.
  programs.git = {
    enable = true;
    includes = [ { path = "${../../shared/git/config}"; } ];
  };

  # Neovim config from shared/, like the ~/.config/nvim junction on Windows.
  xdg.configFile."nvim".source = ../../shared/nvim;

  home.stateVersion = "26.11";
}
