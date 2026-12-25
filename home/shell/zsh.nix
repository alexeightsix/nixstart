# The login shell. $NIXSTART_SHARED is exported because the alias files read it.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;

  # LS_COLORS from coreutils' built-in database, which is fixed for a given
  # coreutils, so `dircolors -b` runs at build time instead of in every shell.
  # oh-my-zsh only runs dircolors itself when LS_COLORS is unset, so this
  # also stands in for that; /etc/zshrc's copy is off in system/core/users.nix.
  lsColors = pkgs.runCommand "ls-colors.zsh" { } ''
    ${pkgs.coreutils}/bin/dircolors -b > $out
  '';
in
{
  programs.zsh = {
    enable = true;

    # ~/.zshrc rather than the XDG location, for anything that sources it by
    # path.
    dotDir = config.home.homeDirectory;

    oh-my-zsh = {
      enable = true;
      # No "fzf": programs.fzf in tools.nix already sources fzf's key bindings
      # and completion from static files, where the plugin ran `fzf --zsh` on
      # every shell start to produce the same thing a second time.
      plugins = lib.filter (p: p != "") (
        lib.splitString "\n" (builtins.readFile ../../shared/zsh/plugins.txt)
      );
      theme = "dracula";
      # oh-my-zsh's own directory is read-only in the store, so the Dracula
      # theme is a custom-directory drop-in.
      custom = "${pkgs.dracula-zsh-theme}";
      # Skips oh-my-zsh's own compaudit pass, which looks for group- or
      # world-writable completion directories. Every one on fpath here is a
      # read-only store path, so it can only ever come back clean, and it was
      # the most expensive thing left in shell startup.
      extraConfig = ''
        ZSH_DISABLE_COMPFIX=true
      '';
    };

    # Ghost text off — the grey inline suggestion that completes from history.
    autosuggestion.enable = false;
    syntaxHighlighting.enable = true;

    sessionVariables = {
      NIXSTART_SHARED = "${cfg.checkout}/shared";
      SBX_WORKSPACE_ROOT = "${config.home.homeDirectory}/dev/spotlight-workspaces";
    };

    envExtra = "source ${../../shared/zsh/env.zsh}";

    initContent = lib.mkMerge [
      # After home-manager's own history settings.
      (lib.mkOrder 1000 "source ${../../shared/zsh/options.zsh}")

      # Machine-local secrets. Guarded: a missing file should cost you the
      # keys, not the shell.
      (lib.mkOrder 500 ''
        [ -f "$HOME/.zsh_secrets" ] && source "$HOME/.zsh_secrets"
      '')

      # Before oh-my-zsh, which reads it; see lsColors above.
      (lib.mkOrder 500 "source ${lsColors}")

      # Yours, per machine. Never tracked, never overwritten — the one escape
      # hatch worth keeping.
      (lib.mkOrder 1550 ''
        [ -f "$HOME/.zshrc.local" ] && source "$HOME/.zshrc.local"
      '')
    ];
  };

  # The one directory the user's own scripts write to.
  home.sessionPath = [ "${config.home.homeDirectory}/.local/bin" ];
}
