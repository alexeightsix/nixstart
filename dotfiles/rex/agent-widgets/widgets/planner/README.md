# Project planner

A live view of a `PROJECT.md` plan file in a Rex pane. It groups the file's
tasks by heading, shows each task's status (todo, doing, blocked, done), and
lists the agent sessions that have worked on the plan. **The file is the source
of truth.** Check a task in the pane and the file changes. Edit the file in
your editor, or let an agent edit it, and the pane changes within a second.

![A plan in progress, with the agent sessions that worked on it](screenshots/in-progress.png)

## The PROJECT.md format

Plain Markdown with [GitHub task lists](https://docs.github.com/en/get-started/writing-on-github/working-with-advanced-formatting/about-task-lists),
plus two extra marks:

```markdown
# Planner widget v1          ← the first "# " heading is the plan's title

Anything that isn't a task (prose, tables, code blocks) is kept as it is.

## Build                     ← every other heading starts a section
- [x] Parse PROJECT.md       ← done      ([X] works too)
- [~] Poll the file          ← doing
  - [ ] Debounce writes      ← todo; nested tasks are shown indented
- [!] Resume Gemini          ← blocked

## Ship
* [ ] Screenshots            ← * and + bullets and "1." numbers work too
```

| Mark | Status | On GitHub |
| --- | --- | --- |
| `[ ]` | todo | an open checkbox |
| `[~]` | doing | plain text (GitHub only knows `[ ]` and `[x]`) |
| `[!]` | blocked | plain text |
| `[x]` | done | a checked box |

Lines inside code fences are never tasks. A task needs text after the box, so
`- [ ]` on its own line is ignored.

**Writing back touches only what changed.** A status change rewrites the one
character inside the brackets. An edit rewrites the text after them. Adding a
task inserts one line after the last task of its section, with that section's
bullet and indent, or adds a new `## Section` at the end. Deleting removes the
one line. Everything else, including CRLF line endings and the final newline,
stays byte for byte.

## Open one

The easy way is a `widgets.json` beside the plan (see below), then:

```sh
scripts/widgets-open.sh            # every widget declared under the repo
scripts/widgets-open.sh ~/src/app  # or under a directory
scripts/widgets-open.sh --file docs/PROJECT.md   # one plan file, no widgets.json needed
```

or directly:

```sh
rex block new com.agentwidgets.planner.planner '{"path":"/abs/path/PROJECT.md"}' --split right --ratio 35
```

`path` must be absolute. It doesn't need to exist yet: the pane says it can't
read the file until it appears. `title` is optional and is used only when the
file has no `# ` heading.

## widgets.json: which widgets open for a folder

Any folder in a repo, at any depth, can hold a `widgets.json` that declares the
Rex widgets for it. For now the planner is the only widget type it is used for.

```json
{
  "version": 1,
  "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md",
      "label": "plan", "split": "right", "ratio": 35 }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `version` | `1`. Optional. Other versions are refused with a message. |
| `widgets[].flavor` | Required. A flavor from `rex block types`. Flavors the server doesn't offer are skipped with a message, and the rest still open. |
| `widgets[].file` | The file the widget shows, relative to this `widgets.json`. Required for the planner, and a missing file is skipped with a message. |
| `widgets[].label` | Pane label. |
| `widgets[].split`, `ratio` | Where the pane goes: `right`, `left`, `above` or `below`, and its share in percent. By default the first widget goes right of your pane at 35% and the rest stack below it. |
| `widgets[].options` | Extra block options, passed through. |

Other top-level keys are ignored, so other tools can keep their settings in
the same file.

The `agents` list and `agentNamePrefix` declare a repo's standing agents, and
`com.agentwidgets.orchestrator.orchestrator` (no `file` needed) shows them; see
[the orchestrator's README](../orchestrator/README.md#declaring-agents).

`scripts/widgets-open.sh` and the Claude Code session hook both look for
`widgets.json` files, skipping `.git`, `node_modules`, `.direnv`, `.venv`,
`target`, `dist`, `build`, `result`, `vendor` and similar. They open each
declared widget unless it is already open in the session: a planner that
already shows the same file, or another widget with the same flavor and label.
Run the opener as often as you like.

It plans and opens in **one session**, so a second run finds what the first
opened: `--session S`, else the session of `$REX_BLOCK` (your pane), else
`$REX_SESSION`, else the session labelled after the repo's folder name,
created if it doesn't exist (never whichever session happens to be listed
first, which could be another project's). Panes open beside
`$REX_BLOCK`. Without it they open beside the session's focused block, or as
the session's first tab if it has no windows. The script exits 1 if any pane
failed to open.

**A bare `PROJECT.md` with no `widgets.json` is not opened automatically.**
That is deliberate: `PROJECT.md` is a common file name, and a pane popping up in
every repo that happens to have one would be noise. Opt in with a
`widgets.json`, or open one explicitly with `widgets-open.sh --file`.

## Keys

The pane has two parts, the plan and the sessions. <kbd>Tab</kbd> moves between
them, and the hints at the bottom change to match.

| Key | In the plan | In the sessions |
| --- | --- | --- |
| <kbd>j</kbd> / <kbd>↓</kbd>, <kbd>k</kbd> / <kbd>↑</kbd> | Move | Move |
| <kbd>g</kbd>, <kbd>G</kbd> | First, last task | First, last session |
| <kbd>Space</kbd>, <kbd>x</kbd>, <kbd>Enter</kbd> | Check or uncheck | <kbd>Enter</kbd>: resume the session |
| <kbd>s</kbd> / <kbd>S</kbd> | Next / previous status | |
| <kbd>f</kbd> | Filter: all, then each status | |
| <kbd>a</kbd> | Add a task below the selected one | |
| <kbd>e</kbd> | Edit the selected task | |
| <kbd>d</kbd> | Delete the selected task's line | |
| <kbd>r</kbd> | Reload the file now | Reload |
| <kbd>Tab</kbd> | Go to the sessions | Go to the plan |

<kbd>a</kbd> and <kbd>e</kbd> ask for the text at the bottom of the pane.
Press <kbd>Enter</kbd> to save or <kbd>Esc</kbd> to cancel. While the list is
filtered, a new task gets the filter's status.

![Adding a task](screenshots/add-task.png)

## The session log

Every time an agent starts or resumes a session in a repo whose `widgets.json`
declares a plan, the session hook appends a line to `.project-log.jsonl` beside
the plan. It also adds a line the first time the agent reads the plan. The
pane lists the log newest first: the agent, the session's name (or short ID),
what happened, who started it, and how long ago.

```json
{"time":"2026-12-23T14:02:11Z","ts":1798034531,"agent":"claude","session_id":"9c41e2d0-77aa-4b51-9f1e-0d6a7e3c2b10",
 "session_name":"planner","parent":"test-92","cwd":"/home/vm/dev/app","event":"started",
 "transcript":"/home/vm/.claude/projects/-home-vm-dev-app/9c41e2d0-….jsonl","plan":"/home/vm/dev/app/PROJECT.md"}
```

| Field | Meaning |
| --- | --- |
| `time`, `ts` | When, as UTC ISO 8601 and as Unix seconds. |
| `agent` | `claude`, `codex` or `gemini`. |
| `session_id`, `session_name` | The agent's session. The name is Claude Code's `-n` name when set. |
| `parent` | Who started the session: the nearest parent process that is a Claude Code session (its name), else `$PROJECT_LOG_PARENT` if set, else `user`. |
| `cwd` | The session's working directory, which resuming needs. |
| `event` | `started` (also after `/clear`), `resumed`, or `read` (the first read of the plan since the session started). |
| `transcript`, `plan` | The session's transcript file, and the plan this entry is for. |

**The log is kept out of git.** The hook adds `.project-log.jsonl` to the
repo's `.git/info/exclude`, which isn't committed, so no tracked file changes.
The log is local by nature. Its session IDs, transcript paths and working
directories only mean something on this machine, since that is where the
sessions can be resumed. It also changes on every session start, which would
make noisy commits and merge conflicts. To share who worked on a plan, write
it in the plan itself.

**Press <kbd>Enter</kbd> on a session to resume it** in a new Rex tab, in the
session's working directory:

| Agent | Resumes with | Exists if |
| --- | --- | --- |
| Claude Code | `claude --resume ID` | the logged transcript, or `~/.claude/projects/*/ID.jsonl` |
| Codex | `codex resume ID` | the logged transcript, or `~/.codex/sessions/**/*ID*.jsonl` |
| Gemini | `gemini --resume ID` | the logged transcript, or a chat file under `~/.gemini/tmp` naming the ID |

The command runs through your login shell, and the tab stays open in a shell
once the agent exits. If the session file is gone, or its folder is, the pane
says so instead of opening a tab.

![The sessions part focused, after trying to resume a session that is gone](screenshots/resume-gone.png)

## With agents

Agents in a repo with a declared plan are told at session start to read the
plan first and keep it updated as they work: mark a task `[~]` when they start
it, `[x]` when it is done, `[!]` when it is blocked, and add new tasks as
`[ ]`. They can edit the file directly, or call the pane's methods (`get`,
`set_status`, `check`, `add`, `get_log`, and more). See [AGENTS.md](AGENTS.md).

![An agent's plan, updated through methods](screenshots/agent-driven.png)

A narrow pane puts the sessions below the plan:

![A narrow pane](screenshots/narrow.png)

### Hooks per agent

| Agent | How the log is written | State |
| --- | --- | --- |
| Claude Code | `scripts/install.sh` adds a SessionStart hook (`scripts/widgets-brief.sh`, which calls `scripts/project-hook.sh session-start`) and a PostToolUse hook on `Read` (`project-hook.sh read`). | Installed and tested. |
| Codex 0.171 | Codex has Claude-style hooks (the `hooks` feature is stable and on): SessionStart with `source` `startup`/`resume`, and PostToolUse, in `~/.codex/hooks.json`. Point them at `project-hook.sh session-start --agent codex` and `project-hook.sh read --agent codex`. | Not installed: Codex isn't logged in here, so it is untested. |
| Gemini CLI 0.47 | Gemini has hooks in `~/.gemini/settings.json` under `"hooks"` (SessionStart with `source` `startup`/`resume`/`clear`, and AfterTool), and sends the same `session_id`, `cwd` and `transcript_path`. Point them at `project-hook.sh session-start --agent gemini`. | Not installed: Gemini isn't logged in here, so it is untested. |

For Codex, `~/.codex/hooks.json` would be:

```json
{ "hooks": {
    "SessionStart": [{ "hooks": [{ "type": "command", "command": "/path/to/agent-widgets/scripts/project-hook.sh session-start --agent codex" }] }],
    "PostToolUse":  [{ "hooks": [{ "type": "command", "command": "/path/to/agent-widgets/scripts/project-hook.sh read --agent codex" }] }]
} }
```

and for Gemini, in `~/.gemini/settings.json`:

```json
{ "hooks": {
    "SessionStart": [{ "hooks": [{ "type": "command", "command": "/path/to/agent-widgets/scripts/project-hook.sh session-start --agent gemini" }] }]
} }
```

Check each agent's hook docs before you rely on these: the formats come from
reading the binaries, not from a run.

## V2 / planned

**Show the plan even when the Rex server lacks a declared widget.** Today, if a
`widgets.json` names a flavor the server doesn't offer, the opener skips it with
a message, and agents get only the "keep the file updated" instructions. In V2
the session brief tells the agent to make the pane itself, in this order:

1. If the server supports Lua block types but this plugin isn't loaded,
   install it from nixstart (`scripts/install.sh --rex`, which ends with a
   non-disruptive `rex config reload`), then run `widgets-open.sh`.
2. Otherwise, open the plain checklist widget seeded from `PROJECT.md`, and
   mirror changes between the pane and the file by hand.
3. If the server has no widget support at all, carry on with only the file.

The exact steps are in the `TODO(v2)` blocks at the top of `planner.lua` and in
`scripts/project-hook.sh`.

## How it works

`planner.lua` declares the block type and draws it. `model.lua` parses the
file, makes the line edits and reads the log. It has no Rex calls, so it is
unit-tested, and it reuses the checklist model's lookup, counting and filter
functions. A one-second timer (`self:every`) re-reads the plan and its log,
and redraws only when they changed. A task keeps its ID while you edit the
file around it: tasks are matched by section and text, then by text, then by
line.
