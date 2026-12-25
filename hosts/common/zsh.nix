# The laptop's zsh for hosts that don't use home-manager for it (the server and
# the Mac): the Dracula prompt, Atuin, fzf, zoxide (`z`) and the aliases, run
# from /etc/zshrc by shared/zsh/rc.zsh, plus the tools in shared/tools.json.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  shared = ../../shared;
in
{
  options.nixstart.languageTools = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Also install the tools in shared/tools.json that belong to a language.";
  };

  options.nixstart.withoutTools = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Tools in shared/tools.json to leave out, by name.";
  };

  config = {
    programs.zsh = {
      enable = true;
      # rc.zsh does these, through oh-my-zsh.
      enableGlobalCompInit = false;
      promptInit = "";
      interactiveShellInit = ''
        export NIXSTART_SHARED=${shared}
        ZSH=${pkgs.oh-my-zsh}/share/oh-my-zsh
        ZSH_CUSTOM=${pkgs.dracula-zsh-theme}
        NIXSTART_ZSH_HIGHLIGHT=${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
        source ${shared}/zsh/rc.zsh
      '';
    };

    environment.systemPackages = import ../../lib/tools.nix {
      inherit lib pkgs;
      wanted =
        tool:
        (config.nixstart.languageTools || !(tool ? language))
        && !(lib.elem tool.name config.nixstart.withoutTools);
    };
  };
}
