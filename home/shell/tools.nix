# The command-line tools: shared/tools.json, and those with settings of their own.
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
  # Tools without a `nix` attribute come from their programs.* modules, below and
  # beside this file.
  home.packages =
    import ../../lib/tools.nix {
      inherit lib pkgs;
      wanted = t: t ? nix && (!(t ? language) || builtins.elem t.language cfg.languages);
    }
    ++ [
      pkgs.vhs
      pkgs.witr # "why is this running?": traces a process, port or container to its origin
    ];

  # A store symlink rather than seeded like flameshot.ini: lazydocker
  # rewrites this file with its full defaults on exit, and the read-only
  # store path is what makes that write fail and keeps the setting.
  xdg.configFile."lazydocker/config.yml".source = ../../shared/dotfiles/lazydocker/config.yml;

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

  programs.zsh.initContent = lib.mkMerge [
    (lib.mkOrder 1000 "source ${zoxideInit}")
    "source ${../../shared/zsh/functions.zsh}"
  ];
}
