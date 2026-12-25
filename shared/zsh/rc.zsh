# The whole zsh startup, for systems that do not take it from home/shell/:
# the Mac and the server (hosts/common/zsh.nix). NixOS machines with home-manager
# get the same steps, in the same order, from home/shell/.
#
# Set before sourcing: NIXSTART_SHARED, ZSH (oh-my-zsh), ZSH_CUSTOM (holding
# themes/dracula.zsh-theme) and NIXSTART_ZSH_HIGHLIGHT (the plugin's file).
typeset -U path fpath
export ATUIN_CONFIG_DIR=$NIXSTART_SHARED/atuin
HISTFILE=$HOME/.zsh_history

[[ -f $HOME/.zsh_secrets ]] && source $HOME/.zsh_secrets
source $NIXSTART_SHARED/zsh/env.zsh
source $NIXSTART_SHARED/zsh/aliases.zsh

ZSH_THEME=dracula
ZSH_DISABLE_COMPFIX=true
ZSH_CACHE_DIR=$HOME/.cache/oh-my-zsh
plugins=(${(f)"$(<$NIXSTART_SHARED/zsh/plugins.txt)"})
source $ZSH/oh-my-zsh.sh

if [[ -o zle ]]; then
  # Atuin has Ctrl+R; fzf keeps Ctrl+T and Alt+C.
  export FZF_CTRL_R_COMMAND=
  source <(fzf --zsh)
fi
eval "$(zoxide init zsh)"
source $NIXSTART_SHARED/zsh/functions.zsh
[[ -o zle ]] && eval "$(atuin init zsh --disable-up-arrow)"
source $NIXSTART_SHARED/zsh/options.zsh

# Last of ours, as it wraps every widget defined above.
source $NIXSTART_ZSH_HIGHLIGHT
[[ -f $HOME/.zshrc.local ]] && source $HOME/.zshrc.local
