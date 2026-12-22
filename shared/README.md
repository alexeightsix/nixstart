# shared

Settings that NixOS, Windows and the VM read. Change something here and it applies
to all of them; what only one system needs stays in `home/` (NixOS) or `windows/`.

| Path | What it holds | NixOS reads it in | Windows reads it in |
| --- | --- | --- | --- |
| `tools.json` | Command-line tools, with each one's package name | `home/shell/shared.nix` | `windows/shell/install.ps1` |
| `zsh/env.zsh` | Environment variables, fzf colours | `home/shell/zsh.nix` | `windows/shell/zshrc` |
| `zsh/options.zsh` | History size and options | `home/shell/zsh.nix` | `windows/shell/zshrc` |
| `zsh/plugins.txt` | oh-my-zsh plugins, one per line | `home/shell/zsh.nix` | `windows/shell/zshrc` |
| `zsh/aliases.zsh`, `zsh/alias/` | Aliases, one file each | `home/shell/aliases.nix` | `windows/shell/zshrc` |
| `zsh/rc.zsh` | The whole startup, for systems without home-manager | not used | `windows/shell/zshrc` |
| `zsh/functions.zsh` | Shell functions | `home/shell/tools.nix` | `windows/shell/zshrc` |
| `atuin/config.toml` | Atuin settings | `home/shell/atuin.nix` | `ATUIN_CONFIG_DIR` |
| `git/config` | git and delta settings, without name or email | `home/dev/git.nix` | `include.path` in `~/.gitconfig` |
| `nvim/` | The Neovim config | `home/dev/neovim.nix` | `~/.config/nvim` junction |

`$NIXSTART_SHARED` is this folder, on every system.

The VM (`hosts/vm/zsh.nix`) uses `zsh/`, `atuin/` and `tools.json`, without the
language toolchains, and starts zsh from `zsh/rc.zsh` like Windows. A new
startup step goes in both `rc.zsh` and `home/shell/`.

In `tools.json`, `nix` is a nixpkgs attribute, `msys2` a UCRT64 package (or an
MSYS one with `"msys": true`) and `winget` a WinGet ID. A tool without `nix` is
installed on NixOS by its home-manager module. `language` ties a tool to
`nixstart.home.languages`; Windows installs it regardless.
