# The small shell tools.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;

  # `zoxide init zsh` prints the same script every time for a given zoxide,
  # so it is generated once here and sourced, rather than the integration's
  # `eval "$(zoxide init zsh)"` starting zoxide on every shell.
  zoxideInit = pkgs.runCommand "zoxide-init.zsh" { } ''
    ${lib.getExe config.programs.zoxide.package} init zsh > $out
  '';
in
{
  # A store symlink rather than seeded like flameshot.ini: lazydocker
  # rewrites this file with its full defaults on exit, and the read-only
  # store path is what makes that write fail and keeps the setting.
  xdg.configFile."lazydocker/config.yml".source = "${cfg.dotfiles}/lazydocker/config.yml";

  programs.zoxide = {
    enable = true;
    enableZshIntegration = false;
  };

  programs.fzf = {
    enable = true;
    enableZshIntegration = true;

    # Atuin owns Ctrl-R; this stops the two modules fighting over the key.
    historyWidget.zsh.command = "";
  };

  programs.bat.enable = true;
  programs.eza.enable = true;

  # eza lists file names read from its input whenever that is not a terminal,
  # and waits for them. Claude Code runs a command that has a heredoc with an
  # open socket as input, so a bare `ls` after the heredoc hung until the
  # tool timed out. Only `--stdin` reads input now.
  programs.zsh.initContent = lib.mkMerge [
    (lib.mkOrder 1000 "source ${zoxideInit}")
    ''
      eza() {
        if [[ -t 0 || " $* " == *" --stdin "* ]]; then command eza "$@"; else command eza "$@" </dev/null; fi
      }
    ''
  ];
}
