# eza lists file names read from its input whenever that is not a terminal,
# and waits for them. Claude Code runs a command that has a heredoc with an
# open socket as input, so a bare `ls` after the heredoc hung until the
# tool timed out. Only `--stdin` reads input now.
eza() {
  if [[ -t 0 || " $* " == *" --stdin "* ]]; then command eza "$@"; else command eza "$@" </dev/null; fi
}

# The aliases home-manager's eza module makes, spelled out so both systems
# have them.
alias ls=eza
alias ll='eza -l'
alias la='eza -a'
alias lt='eza --tree'
alias lla='eza -la'
