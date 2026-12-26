# agent-widgets

Widgets for [Rex](https://www.superlogical.com/rex) that you and your coding
agents share. Each widget is a Rex block type written in Lua. It opens in a
pane, you use it with the keyboard, and agents drive it from the command line
with `rex block call`.

![The checklist widget, with an agent's plan half done](widgets/checklist/screenshots/agent-plan.png)

## Widgets

| Widget | What it does | Docs |
| --- | --- | --- |
| [Checklist](widgets/checklist/) | A list with checkboxes and a progress bar. Agents post their plan and check off steps as they go. | [People](widgets/checklist/README.md) · [Agents](widgets/checklist/AGENTS.md) |
| [WTF](widgets/wtf/) | Context on any Linear ticket: comments and history, linked PRs with reviews and checks, matching Fathom meeting excerpts, and a cited brief. Read-only. | [People](widgets/wtf/README.md) · [Agents](widgets/wtf/AGENTS.md) |
| [Bookmarks](widgets/bookmarks/) | Global bookmarks of places in terminals, such as something an agent said. Jumps back to the pane, or resumes the closed Claude Code, Codex or Gemini session beside the bookmarked message. | [People](widgets/bookmarks/README.md) · [Agents](widgets/bookmarks/AGENTS.md) |
| [Project planner](widgets/planner/) | A live view of a `PROJECT.md` plan file, which stays the source of truth, plus the agent sessions that worked on it. Resume any of them in a new tab. | [People](widgets/planner/README.md) · [Agents](widgets/planner/AGENTS.md) |
| [Project orchestrator](widgets/orchestrator/) | A repo's standing agents from `widgets.json` (orchestrator, reviewers, integrator...), each a Claude session in its own tab: running count against `max`, state and last report, with keys to start, focus, restart and stop them. Closed tabs resume with their context. | [People](widgets/orchestrator/README.md) · [Agents](widgets/orchestrator/AGENTS.md) |
| [Compose logs](widgets/composelogs/) | The logs of a Docker Compose project, coloured per service, with levels highlighted, JSON on one line, filters and service status. Agents read them with `tail`. | [People](widgets/composelogs/README.md) · [Agents](widgets/composelogs/AGENTS.md) |
| [blockwire workspace](widgets/blockwire/) | A blockwire project from its editor (`blockwire serve`), live and read-only: the routes, a route's pipeline as boxes, and the project tree, kept in sync. Start a stopped editor with one confirmed key. | [People](widgets/blockwire/README.md) · [Agents](widgets/blockwire/AGENTS.md) |
| [Orbs GC board](widgets/orbsgc/) | Every orb with the time left before it is deleted, nearest first. Keep or mark orbs; watch the GC before its popup. | [People](widgets/orbsgc/README.md) · [Agents](widgets/orbsgc/AGENTS.md) |

A `widgets.json` in any folder declares the widgets that open for it:
`scripts/widgets-open.sh` opens them beside your pane, and the Claude Code
session hook opens them at session start and tells the agent to keep the
declared plans updated. The format is in [the planner's README](widgets/planner/README.md#widgetsjson-which-widgets-open-for-a-folder).

## Requirements

**Rex Server 1.1.0-preview.2 or newer.** That release (21 Dec 2026) added Lua
block types. Rex 1.0.x servers load this repo's config without errors but
offer no widgets.

To get the preview with Nix, use the flake
`https://pkgs.superlogical.com/rex/nix/preview.tar.gz`. Other installs can
switch to the preview update channel.

## Install

```sh
scripts/install.sh
```

This links the repo into your Rex config, adds one `require` line to
`~/.config/rex/init.lua`, reloads Rex, and links two skills into
`~/.claude/skills`:

- **`rex-widgets`** teaches agents to open and update widgets. Its description
  sits in every Claude Code session's prompt, so agents running in Rex reach for
  a checklist when a task has steps.
- **`rex-widget-authoring`** teaches agents to build new widgets the way this
  repo does.

The bookmarks widget also binds two keys, <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>B</kbd>
(bookmark) and <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>Alt</kbd>+<kbd>B</kbd> (open or close
the list). [widgets/bookmarks/README.md](widgets/bookmarks/README.md#keys-and-how-to-change-them)
says how to change or remove them.

`scripts/install.sh --uninstall` removes all of it. Rex's own agent skill
(`rex skill setup`) is separate, and worth installing too: it teaches agents
the rest of Rex.

## Try it

```sh
rex block new com.agentwidgets.checklist.checklist '{"title":"Today","items":["Write","Review","Ship"]}'
```

Then press <kbd>j</kbd>, <kbd>k</kbd>, and <kbd>Space</kbd> in the new pane, or
let an agent do it:

```sh
rex block call -b BLOCK check '{"text":"Write"}'
```

## Develop

```sh
export REX=/path/to/rex          # a 1.1.0-preview.2+ rex, if `rex` on PATH is older
scripts/test.sh                  # every widget's tests, against a throwaway server
AGENTWIDGETS_BARE_PATH=1 scripts/test.sh   # the same, with the Rex systemd service's bare PATH
scripts/screenshots.sh           # regenerate every widget's screenshots
```

Every widget ships with tests, docs for people (`README.md`), docs for agents
(`AGENTS.md`), and screenshots. [skills/rex-widget-authoring](skills/rex-widget-authoring/SKILL.md)
walks through making a new one, and [docs/lua-block-api.md](docs/lua-block-api.md)
records the Lua block API, which Superlogical hasn't documented yet.

```
init.lua, plugins.lua     the Rex config that declares every widget
widgets/NAME/             one widget: code, tests, screenshots, docs
skills/                   agent skills, installed by scripts/install.sh
tests/                    widgets.json tests; lib/ holds helpers shared by all widgets
scripts/                  install, test, screenshots, widgets-open, the session hooks
docs/                     the Lua block API notes
```
