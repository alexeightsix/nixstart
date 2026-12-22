# home-manager for the Mac user: Rex's terminfo and config, git from shared/,
# and Raycast script commands for the tools Vicinae launched on Linux/Windows.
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

  # Raycast > Settings > Extensions > Script Commands > Add Directory:
  # ~/.config/raycast/scripts. Then "last set" opens the newest Live set.
  xdg.configFile."raycast/scripts/ableton-last-set.sh" = {
    executable = true;
    text = ''
      #!/bin/bash
      # @raycast.schemaVersion 1
      # @raycast.title Ableton Last Set
      # @raycast.mode silent
      # @raycast.packageName Music
      exec /run/current-system/sw/bin/ableton-last-set
    '';
  };

  home.stateVersion = "26.11";
}
