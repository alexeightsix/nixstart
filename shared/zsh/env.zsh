# Environment for every zsh, on every machine.
export EDITOR=nvim
export DISABLE_AUTO_UPDATE=true
export DISABLE_UPDATE_PROMPT=true
export FZF_DEFAULT_OPTS="--color=fg:#f8f8f2,bg:#282a36,hl:#bd93f9 --color=fg+:#f8f8f2,bg+:#44475a,hl+:#bd93f9 --color=info:#ffb86c,prompt:#50fa7b,pointer:#ff79c6 --color=marker:#ff79c6,spinner:#ffb86c,header:#6272a4"

# Shared logins (packages/creds). A machine's own login wins over the shared one.
if [[ -r $HOME/Creds/env ]]; then
  while IFS='=' read -r _name _value; do
    [[ $_name == [A-Z]* && -z ${(P)_name} ]] || continue
    case $_name in
      # Only a Claude login of its own counts: the file also holds MCP servers'
      # logins (mcpOAuth, shared through ~/Creds/home), which are not one.
      CLAUDE_CODE_OAUTH_TOKEN) [[ $OSTYPE == darwin* ]] || grep -qs '"claudeAiOauth"' $HOME/.claude/.credentials.json && continue ;;
      GH_TOKEN) [[ -f $HOME/.config/gh/hosts.yml ]] && continue ;;
    esac
    export "$_name=$_value"
  done <$HOME/Creds/env
  unset _name _value
fi
