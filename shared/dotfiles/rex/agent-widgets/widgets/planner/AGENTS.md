# Project planner: agent guide

A planner block shows the user one `PROJECT.md` plan file, live: its tasks
grouped by heading with their statuses, and the agent sessions that have
worked on it. **The file is the source of truth.** Whatever you write to the
file shows in the pane within a second, and whatever the user does in the pane
is written to the file.

- **Flavor:** `com.agentwidgets.planner.planner`
- **Needs:** a Rex server 1.1.0-preview.2 or newer, with this repo's plugins
  loaded. `rex block types | grep planner` shows whether it is available.

## Habits

When the session brief says the repo has plan files (from `widgets.json`):

1. **Read each plan before you start.** See what is done, in progress, and
   blocked, and who worked on it before you (`get_log`, or
   `.project-log.jsonl` beside the plan).
2. **Keep the plan updated as you work, not at the end.** Mark the task you
   start `[~]`, mark it `[x]` when done and `[!]` when blocked, and add tasks
   you discover as `[ ]` under the right heading.
3. **Edit only the markers and task lines.** Leave prose, ordering and
   formatting alone: people read and edit this file too.
4. **Done tasks stay visible.** Never delete or clear `[x]` lines. They are
   the record of what was done.
5. **Hand routine upkeep to a plan-keeper if you like.** Marking tasks doing
   or done and adding tasks you found can go to a Haiku subagent: spawn it
   with the Agent tool and model `haiku`, and tell it the plan file and
   exactly what to change. Keep judgment calls (re-planning, splitting tasks)
   yourself.
6. **Either edit the file or call the methods.** Both write the same file. The
   methods are handy for exact edits ("check the task that starts with X")
   without re-reading the file.
7. **Don't open a second pane for a plan.** `scripts/widgets-open.sh` skips
   plans that are already open, and the session hook already ran it. The
   brief gives the pane's block ID; `scripts/widgets-open.sh --which PLAN.md`
   prints it too.

## The format

```markdown
# Title
## Section
- [ ] todo
- [~] doing
- [!] blocked
- [x] done
```

`*`, `+` and `1.` bullets work, and nested tasks are indented. Lines in code
fences are never tasks. Full details are in [README.md](README.md).

## Open one

```sh
scripts/widgets-open.sh                  # every widget the repo's widgets.json files declare
scripts/widgets-open.sh --file PROJECT.md   # a plan with no widgets.json
scripts/widgets-open.sh --dry-run        # print what it would open, as JSON
scripts/widgets-open.sh --which PROJECT.md  # the block ID of the planner showing it
```

or by hand, beside your pane:

```sh
plan=$(rex block new com.agentwidgets.planner.planner "{\"path\":\"$PWD/PROJECT.md\"}" \
  -b "$REX_BLOCK" --split right --ratio 35 --focus=false --label plan)
```

| Option | Type | Meaning |
| --- | --- | --- |
| `path` | string | Required. The plan file's **absolute** path. |
| `title` | string | Used only when the file has no `# ` heading. |

To find a planner that is already open: `rex block ls --json` lists blocks
with their flavor, and `rex block call -b BLOCK get` returns its `path`.

## Methods

Name a task with `id`, `index` (1-based, file order) or `text` (exact, or a
unique case-insensitive prefix). Every method that changes something re-reads
the file first, so it never overwrites edits made on disk.

| Method | Args | Does | Returns |
| --- | --- | --- | --- |
| `get` | | The whole plan | `{path, title, done, total, sections, statuses, counts, filter, error, items:[{id, index, text, status, done, section, line, depth}]}` |
| `add` | `text` + optional `status`, `section`; or `items` (strings or `{text, status, section}`) | Adds tasks. `section` is matched by its exact name; any other name creates that section at the end. With no section, after the last task. In a numbered list the task gets the next number. | The new items |
| `check` / `uncheck` / `toggle` | task ref | Marks `[x]` / `[ ]` / flips | `{id, line, status}` |
| `set_status` | task ref + `status` | `todo`, `doing`, `blocked` or `done` | `{id, line, status}` |
| `edit` | task ref + `new_text` | Replaces the task's text | `{id, line, text}` |
| `remove` | task ref | Deletes the task's line | The removed item |
| `set_filter` | `status` (or `all`) | Changes only the view | `{filter}` |
| `reload` | | Re-reads the file and log now | Like `get` |
| `get_log` | optional `limit` (default 20) | The sessions that worked on the plan, newest first | `{path, entries:[{time, ts, agent, session_id, session_name, parent, cwd, event, transcript}]}` |
| `resume` | `session_id` (or a prefix) or `index`; optional `focus` | Opens a new Rex tab resuming that session in its directory. Fails if the session no longer exists on disk. | `{window_id, block_id, command, cwd}` |

```sh
rex block call -b "$plan" set_status '{"text":"Write the parser","status":"doing"}'
rex block call -b "$plan" check '{"text":"write the parser"}'
rex block call -b "$plan" add '{"text":"Handle CRLF files","section":"Build"}'
rex block call -b "$plan" get_log '{"limit":5}'
```

Errors fail the call with a clear message and a non-zero exit, such as
`no item matches "x"`, `unknown status "later"; use one of: todo, doing,
blocked, done`, or `Codex session 019b4c2e no longer exists on disk; it can't
be resumed`.

## Events

| Event | Payload | When |
| --- | --- | --- |
| `changed` | `{done, total, source}` | After any change. `source` is `pane` (keys or methods) or `file` (an edit on disk). |
| `completed` | `{total}` | The moment the last open task is done. |
| `resumed` | `{session_id, agent}` | A session was resumed from the pane. |

## The session log

`.project-log.jsonl` sits beside each declared plan, one JSON object per line,
newest last. The session hook (`scripts/project-hook.sh`) appends `started`
or `resumed` at session start and `read` on your first read of the plan, so
you don't need to write it yourself. `parent` is the Claude Code session that
started yours, if any. Set `PROJECT_LOG_PARENT=name` in the environment of an
agent you launch some other way (for example in a new Rex tab) to record
yourself as its parent.
