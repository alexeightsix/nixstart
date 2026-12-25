# shared

Settings that NixOS, the Mac and the server read. Change something here and it applies
to all of them; what only NixOS needs stays in `home/`.

| Path | What it holds | NixOS reads it in |
| --- | --- | --- |
| `tools.json` | Command-line tools, with each one's package name | `home/shell/tools.nix` |
| `zsh/env.zsh` | Environment variables, fzf colours | `home/shell/zsh.nix` |
| `zsh/options.zsh` | History size and options | `home/shell/zsh.nix` |
| `zsh/plugins.txt` | oh-my-zsh plugins, one per line | `home/shell/zsh.nix` |
| `zsh/aliases.zsh`, `zsh/alias/` | Aliases, one file each | `home/shell/aliases.nix` |
| `zsh/rc.zsh` | The whole startup, for systems without home-manager | not used |
| `zsh/functions.zsh` | Shell functions | `home/shell/tools.nix` |
| `atuin/config.toml` | Atuin settings | `home/shell/atuin.nix` |
| `agents.md` | What every coding agent is told | `home/dev/agent-prompt.nix` |
| `git/config` | git and delta settings, without name or email | `home/dev/git.nix` |
| `nvim/` | The Neovim config | `home/dev/neovim.nix` |
| `dotfiles/` | Config files used as they are: Rex, Karabiner, Pi, Ghostty shaders, dunst, lazydocker | the program's own module |
| `password.sh` | Changes your password, on the Mac or Linux | run by hand |
| `keyboard/` | The Keychron's key layout, for VIA | not used |
| `chrome-extensions/` | Settings to import into Chrome extensions (Responsive Viewer) | not used |

`$NIXSTART_SHARED` is this folder, on every system.

The Mac and the server (both through `hosts/common/zsh.nix`) use `zsh/`, `atuin/` and
`tools.json`, and start zsh from `zsh/rc.zsh`. The server leaves out the language toolchains. A new startup step goes in both `rc.zsh` and `home/shell/`.

In `tools.json`, `nix` is a nixpkgs attribute. A tool without it is installed on
NixOS by its home-manager module. `language` ties a tool to
`nixstart.home.languages`.
