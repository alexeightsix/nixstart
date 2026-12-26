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
stays byte for byte. Before each write the pane checks, with `realpath`, that
the file still resolves inside its repo (the git toplevel of its folder). If a
later change turned `PROJECT.md` into a symlink pointing elsewhere, the pane
refuses to write and says why.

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
Rex widgets for it. It has two kinds of entry: a **widget entry** opens one
pane beside you, and a **layout entry** opens a whole session of panes.

```json
{
  "version": 1,
  "widgets": [
    { "flavor": "com.agentwidgets.planner.planner", "file": "PROJECT.md",
      "label": "plan", "split": "right", "ratio": 35 },

    { "session": "my-app",
      "requires": { "com.agentwidgets.composelogs.composelogs": "^1" },
      "children": [
        { "flavor": "com.agentwidgets.blockwire.workspace", "label": "bw:canvas" },
        { "flavor": "com.agentwidgets.planner.planner", "label": "bw:plan", "file": "PROJECT.md",
          "split": "right", "ratio": 22, "anchor": "bw:canvas" },
        { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "bw:logs",
          "split": "below", "ratio": 30, "anchor": "bw:canvas" }
      ] }
  ]
}
```

**Widget entries**

| Field | Meaning |
| --- | --- |
| `version` | `1`. Optional. Other versions are refused with a message. Everything below is part of version 1. |
| `flavor` | Required. A flavor from `rex block types`. A flavor the server doesn't offer is skipped with a message and an install hint, and the rest still open. |
| `file` | The file the widget shows, relative to this `widgets.json`. Required for the planner, and a missing file is skipped with a message. **It must stay inside the repo** (the git toplevel, else the folder searched): `../` that leaves it, an absolute path outside it, or a symlink pointing out of it is refused. |
| `label` | Pane label. |
| `split`, `ratio` | Where the pane goes: `right`, `left`, `above` or `below`, and its share in percent. By default the first widget goes right of your pane at 35% and the rest stack below it. |
| `options` | The widget's settings, passed to the block as its options. All of a widget's settings go here; there are no extra top-level keys. |
| `requires` | Widgets this one needs, `{"flavor": "range"}`. See below. |

A few widgets also get an option filled in from the entry, as one line each in
`scripts/lib/widgets_json.lua`:

| Widget | Option | Value |
| --- | --- | --- |
| Project planner | `path` | the resolved `file` (absolute) |
| WTF (`com.agentwidgets.wtf.wtf`) | `root` | the folder holding `widgets.json`, unless `options.root` is set |

**Layout entries** have `children` and **no `flavor`** of their own: a layout
is only a container and never opens a pane itself. An entry with both is
refused with a message.

| Field | Meaning |
| --- | --- |
| `session` | The Rex session to open the panes in. Default: the repo's name from `git remote get-url origin` (the last path segment without `.git`), else the name of the folder holding `widgets.json`. The opener reuses the session with that label, or creates it. It must be a plain name (a letter or digit first, then letters, digits, `.`, `_` or `-`, at most 64): an entry with any other `session` is skipped, and a derived name that isn't plain falls back to the next one, then `widgets`. |
| `children` | The panes: each is a widget entry (`flavor`, `label`, `file`, `options`, `split`, `ratio`) plus `anchor`, the label of the pane to split. Every child needs a unique `label`, because panes are found by label. The first child (no `anchor`) opens as the session's first window, in place of the shell pane a new session starts with. |
| `requires` | As for widget entries. A child whose widget is missing is skipped; a required widget that no child shows gets its own pane, below the first child. |

Opening a layout twice creates nothing new: the opener lists the session's
panes by label and creates only the missing ones, anchored on the panes that
exist. A pane the user closed comes back on the next open. A pane the user
moved stays where it is, since only its label matters. A child anchored on a
label that is neither open nor created earlier is skipped with a message. A
pane matches a child only if both its label and its flavor match: a label held
by a pane of another flavor, or by several panes, is reported and that child
skipped, never created twice. If the session's panes can't be listed at all,
the whole layout is skipped with a message instead of being built again.

**`requires`** maps a flavor to a version range: `^1.2` (same major
version, at least 1.2), `~1.2` (1.2.x), an exact `1.2.3` (or `1.2` for any
1.2.x), or `*` (any version). A widget's version is the `version` field
of its entry in `plugins.lua`'s widgets table, because Rex exposes no
plugin version. A widget with no version there only satisfies `*`. A required
widget opens first, once per `widgets.json`, as its own pane. If it is
missing or its version doesn't match, only its pane is skipped, with an
install hint in the problems. The entry that needs it still opens.

Versions follow semver 2.0: one to three numbers, an optional leading `v`,
and on a full version an optional `-prerelease` and `+build` (anything else,
like `1.2.3junk`, is refused). A prerelease ranks below its release and only
satisfies a range that names a prerelease of the same version:
`2.0.0-beta.1` meets neither `^2`, `2.0.0` nor `*`, but `^2.0.0-beta.1`
accepts `2.0.0-beta.2`, `2.0.0` and `2.3.0`.

Other top-level keys are ignored, so other tools can keep their settings in
the same file.

The `agents` list and `agentNamePrefix` declare a repo's standing agents, and
`com.agentwidgets.orchestrator.orchestrator` (no `file` needed) shows them; see
[the orchestrator's README](../orchestrator/README.md#declaring-agents).

`scripts/widgets-open.sh` and the Claude Code session hook both look for
`widgets.json` files, skipping the folders listed in `scripts/lib/skip-dirs`
(`.git`, `node_modules`, `.direnv`, `.venv`, `target`, `dist`, `build`,
`result`, `vendor` and similar). They open each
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

The command runs through your login shell (`$SHELL -lc`), so your own PATH
picks the agent, not the Rex server's (which, under systemd, has almost
nothing on it), and the tab stays open in a shell once the agent exits.
Bookmarks' resume, the orchestrator's tabs and Blockwire's `bw:server` tab
launch the same way. If the session file is gone, or its folder is, the pane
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
