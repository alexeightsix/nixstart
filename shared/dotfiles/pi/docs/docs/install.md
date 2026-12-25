---
sidebar_position: 2
title: Install
---

# Install

## On NixOS (nixstart)

Pi is a package in `home/dev/pi.nix`, built from the `coding-agents` flake input. Home Manager activation runs `link.sh`, which symlinks this directory's tracked files into `$PI_CODING_AGENT_DIR` (default `~/.pi/agent`). To link by hand:

```bash
bash ~/dev/nixstart/shared/dotfiles/pi/link.sh
```

`link.sh` is idempotent. Anything already pointing at this repository is left alone; anything else is moved to `~/.pi/agent/.backups/` first, outside the folders Pi scans. It discovers every top-level extension, JSON theme, and skill directory automatically, so re-run it after adding one.

## Packages

`settings.json` declares npm packages that Pi installs into `~/.pi/agent/npm`:

| Package | Why |
| --- | --- |
| `pi-vim` | Vim keybindings in the editor |
| `pi-mcp-adapter` | One proxy tool for all MCP servers instead of hundreds of tool definitions — see [MCP](./mcp.md) |
| `git:github.com/stnly/pi-grok@v0.10.1` | SuperGrok as `xai-oauth` — see [Models](./models.md) |

Pi's native startup check, `pi update`, and the tracked machine updater already cover updates. A second updater extension is deliberately not installed.

Install a new package with `pi install npm:<name>`; it writes through the `settings.json` symlink into this repository, so the change is tracked automatically.

## Language servers and updates

The [LSP tools](./lsp.md) use the language servers Nix installs (`home/dev/neovim.nix`). Updates are the nixstart rebuild: `nix flake update`, apply, then `pi update --extensions`.

## Verifying

```bash
pi -p --no-session --thinking off -nt "Reply with exactly: ok"
```

A clean `ok` means the config parsed, the extensions loaded, and the default provider is authenticated. Extension load failures print to stderr before the first token.
