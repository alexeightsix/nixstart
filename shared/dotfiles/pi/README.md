# Pi — default instance

Global configuration for the [Pi](https://github.com/badlogic/pi-mono) coding agent, symlinked into `~/.pi/agent` by `link.sh`.

**The documentation is the source of truth, not the code.** Full docs live in `docs/` as a Docusaurus site:

```bash
cd docs && npm start
```

## Layout

| Path | Purpose |
| --- | --- |
| `settings.json` | Models, theme, compaction, retry, packages |
| `keybindings.json` | Key overrides (interrupt is `Ctrl+Escape`) |
| `mcp.json` | MCP servers: figma, linear, fathom, trello, chrome-devtools |
| `APPEND_SYSTEM.md` | Docs-first working order, appended to every session |
| `AGENTS.md` | `shared/agents.md`, which every agent on every machine gets |
| `themes/rose-pine.json` | Theme |
| `extensions/` | coding tools, read-only LSP/subagents, statusline, permission modes, and safety gates |
| `skills/` | Configuration-owned `demo`, `pr-review`, `source-of-truth`, and cached session `tldr`; third-party skills are discovered from `~/.agents/skills/` |
| `docs/` | Docusaurus site — the source of truth |
| `link.sh` | Symlinks everything above into `~/.pi/agent` |

## Install

```bash
./link.sh
```

Idempotent. Moves anything it did not put there to `~/.pi/agent/.backups/`. Run it again after adding a file. Home Manager activation runs it (`home/dev/pi.nix`).

The global one-line status bar includes recent skill use and keeps the minimal `LSP ✓` loaded indicator at its far-right edge; see [`docs/docs/statusline.md`](docs/docs/statusline.md).

Credentials (`~/.pi/agent/auth.json`), sessions, and the model catalogue stay in `~/.pi/agent` and are not tracked here.
