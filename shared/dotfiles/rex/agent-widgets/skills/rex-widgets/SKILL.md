---
name: rex-widgets
description: Show the user live widgets in Rex panes, such as a checklist of the steps you are working through, and update them as you go. Use when you run inside Rex (REX_BLOCK is set) and a task has several steps the user would like to watch, or the user asks for a checklist, todo list, or plan in a pane, and whenever the repo has PROJECT.md plan files declared in widgets.json (read them first and keep them updated). Covers creating a widget with `rex block new`, changing it with `rex block call`, and reading what the user changed.
---

# Rex widgets

Widgets are Rex blocks written in Lua from nixstart's `shared/dotfiles/rex/agent-widgets`. A widget
opens in a pane beside you. You change it by calling its methods, and the user
sees each change at once and can use it with the keyboard too.

## Check that widgets are available

```sh
rex block types | grep agentwidgets
```

If nothing is listed, the server is older than Rex 1.1.0-preview.2 or the
plugins aren't installed. Tell the user once, and carry on without widgets.

## Widgets

| Widget | Flavor | Use it for |
| --- | --- | --- |
| Checklist | `com.agentwidgets.checklist.checklist` | A project or task checklist: steps in a plan, a release or review checklist, things the user must do. Each item has a status, and the user can filter by it |
| WTF | `com.agentwidgets.wtf.wtf` | Getting up to speed on a Linear ticket: its comments and history, linked GitHub PRs, matching Fathom meetings, and a cited brief. Read-only; cached in `.agents/wtf` |
| Bookmarks | `com.agentwidgets.bookmarks.bookmarks` | Saving a passage in a terminal (yours or, when asked, another pane) to come back to, and jumping back to it later, even after the pane closed |
| Project planner | `com.agentwidgets.planner.planner` | A repo's `PROJECT.md` plan file, live: tasks by heading with statuses, and the agent sessions that worked on it. The file is the source of truth |
| Project orchestrator | `com.agentwidgets.orchestrator.orchestrator` | A repo's standing agents (the `agents` in `widgets.json`): who runs, against `max`, their state and reports. Read and add reports; start or stop roles |
| Compose logs | `com.agentwidgets.composelogs.composelogs` | Following a Docker Compose project's logs beside you, and reading them with `tail`. Read-only |
| blockwire workspace | `com.agentwidgets.blockwire.workspace` (+ `.tree`) | A blockwire project live beside you, read-only: routes, a route's pipeline as boxes, and the project tree, synced. Point the user at a block with `select` while you edit through the editor's MCP |
| Orbs GC board | `com.agentwidgets.orbsgc.orbsgc` | Watching the orbs' GC: each orb with the time left before deletion, marked ones first. Keep an orb (take its mark away) or mark one. Run it on the host that runs the orbs. Never creates or destroys orbs |

### Checklist

```sh
cl=$(rex block new com.agentwidgets.checklist.checklist \
  '{"title":"Fix login redirect","items":["Reproduce","Write a failing test","Fix","Run tests"]}' \
  -b "$REX_BLOCK" --split right --ratio 35 --focus=false --label plan)

rex block call -b "$cl" set_status '{"text":"Reproduce","status":"doing"}'
rex block call -b "$cl" check '{"text":"Reproduce"}'        # name items by id, index, or text prefix
rex block call -b "$cl" add '{"text":"Open a pull request"}'
rex block call -b "$cl" get                                 # {title, done, total, statuses, counts, filter, items:[{id,index,text,status,done}]}
```

Statuses default to `todo`, `doing`, `blocked`, `done`; pass `"statuses":[...]`
when creating it, or call `set_statuses`, for your own set. Mark the step you
are on `doing` and anything waiting on someone `blocked`.

The methods are `get`, `add` (`text` + optional `status`, or `items`, plus
optional `index`), `check`, `uncheck`, `toggle`, `set_status` (`status`),
`set_statuses`, `set_filter`, `edit` (`new_text`), `remove`, `move` (`to`),
`set_title`, `set_items`, and `clear_done` (optional `all`). The events are
`changed {done,total}` and `completed {total}`. The full guide is
`widgets/checklist/AGENTS.md` in nixstart's `shared/dotfiles/rex/agent-widgets`.

### WTF

```sh
wtf=$(rex block new com.agentwidgets.wtf.wtf '{"root":"'"$PWD"'","github":{"repos":["owner/repo"]}}' \
  -b "$REX_BLOCK" --split right --ratio 60 --focus=false --label wtf)

rex block call -b "$wtf" context '{"ticket":"ACME-142"}'   # the cached brief and links; never fetches
rex block call -b "$wtf" select '{"ticket":"ACME-142"}'    # opens it; gathers it (about a minute) if nothing is cached
rex block call -b "$wtf" refresh '{"ticket":"ACME-142"}'   # gathers it again; no ticket refreshes the list
```

Reuse an open WTF pane rather than opening another. Call `context` first: it
is free, while a gather runs headless Claude and `gh`. The other methods are
`get`, `set_filter` (`scope` open/mine/all, `query`) and `show` (`tab`). The
events are `selected {ticket}`, `gathered {ticket, ok, message}` and
`listed {count, ok, message}`. The full guide is `widgets/wtf/AGENTS.md`.

### Bookmarks

Bookmarks are global (one list in `~/.local/state/agentwidgets/bookmarks.jsonl`),
so you don't need a pane open to add one:

```sh
~/.config/rex/agentwidgets/scripts/bookmark.sh -t "exact text from your screen" -n "why it matters" -g "tag1 tag2"
~/.config/rex/agentwidgets/scripts/bookmark.sh list agent:claude   # JSON lines, newest first
```

Each bookmark records the pane, folder and coding agent session (Claude Code,
Codex, Gemini), so `jump` focuses the pane, or resumes the session in a new
tab if it was closed. With a pane open (`rex block new
com.agentwidgets.bookmarks.bookmarks '{}' -b "$REX_BLOCK" --focus=false`), the
methods are `add` (`block_id`, `text?`, `note?`, `tags?`), `list` (`query?`:
words, `tag:x`, `agent:x`, `repo:x`), `get`, `jump`, `edit`, `remove`,
`set_filter`, `show` and `open_agentsview` (opens a Claude Code bookmark in agentsview, the local web UI for reading and searching sessions). Name a bookmark by id, or by `#N`, the Nth of the
last `list` result; a bare number is an id prefix. The events are `changed {count}` and
`jumped {id,mode}`. `jump` and `open_agentsview` change what the user sees: only on request. The full
guide is `widgets/bookmarks/AGENTS.md`.

### Project planner

**When a repo has plan files, always work from them.** The session brief lists
the plan files that the repo's `widgets.json` files declare. Read each one
before you start, and keep it updated as you work: mark the task you start
`- [~]`, mark it `- [x]` when done and `- [!]` when blocked, and add new tasks
as `- [ ]` lines under the right heading. Edit only those markers and lines.
Done tasks stay visible: never delete or clear `- [x]` lines. Routine upkeep
(marking tasks, adding ones you found) can go to a Haiku subagent as
plan-keeper: spawn it with the Agent tool and model `haiku`, with the plan file
and exactly what to change. The planner pane beside you shows the file live.
The hook has already opened it and the brief gives its block ID (or run
`scripts/widgets-open.sh --which PLAN.md`), so don't open another.

```sh
scripts/widgets-open.sh              # open the panes widgets.json declares (skips open ones)
rex block call -b "$plan" get        # {path, title, sections, counts, items:[{id,index,text,status,section,line}]}
rex block call -b "$plan" set_status '{"text":"Write the parser","status":"doing"}'
rex block call -b "$plan" check '{"text":"write the parser"}'
rex block call -b "$plan" add '{"text":"Handle CRLF","section":"Build"}'   # exact section name; others are created
rex block call -b "$plan" get_log    # who worked on the plan before you, newest first
```

Editing the file directly works just as well: the pane polls it every second.
The methods are `get`, `add`, `check`, `uncheck`, `toggle`, `set_status`,
`edit`, `remove`, `set_filter`, `reload`, `get_log` and `resume`. The events
are `changed {done,total,source}`, `completed {total}` and
`resumed {session_id,agent}`. A bare `PROJECT.md` with no `widgets.json` isn't
opened automatically; `scripts/widgets-open.sh --file PROJECT.md` opens it. The
full guide is `widgets/planner/AGENTS.md`, and `widgets/planner/README.md`
documents `widgets.json` (widget entries, layout entries with `session` and
`children`, and `requires`) and the session log.

### Project orchestrator

**When a repo's `widgets.json` declares `agents`, they are standing roles**
(an orchestrator, reviewers, an integrator...), each a Claude session in a tab
named `agent: <name>`. The Project orchestrator pane shows them. The opener
starts the `autostart` roles once a person has approved their prompts in the
pane; never start them another way, and never more than a role's `max`.

```sh
rex block call -b "$orch" get                            # roles: running/max, instances, state, last report
rex block call -b "$orch" start '{"role":"reviewer"}'    # resumes its session if it has one
rex block call -b "$orch" reports '{"role":"reviewer"}'  # from .agents/reports.jsonl
rex block call -b "$orch" report '{"role":"orchestrator","kind":"status","text":"..."}'
scripts/agents-open.sh --status                          # the same, from a shell
```

If you are one of those agents, append your reports to `.agents/reports.jsonl`
and send them to the role you report to. The methods are `get`, `start`,
`stop`, `restart`, `reports`, `sessions`, `report` and `refresh`. The events
are `changed {running,roles}`, `report {role,kind,text,session}`,
`started {role,name,kind,session_id}` and `stopped {role,name}`. There is no
method to approve prompts: only the person can. The full guide is
`widgets/orchestrator/AGENTS.md`, and `widgets/orchestrator/README.md` covers
the design.

### Compose logs

```sh
logs=$(rex block new com.agentwidgets.composelogs.composelogs "{\"dir\":\"$PWD\"}" \
  -b "$REX_BLOCK" --split below --ratio 40 --focus=false --label logs)

rex block call -b "$logs" tail '{"service":"api","grep":"error","lines":20}'   # {text, count}: recent lines as plain text
rex block call -b "$logs" get                                                 # project, status, services [{name,status,...}], counts
```

It follows every container of the compose project found in `dir` (or
`compose`, `project` or `containers`), and reattaches after restarts. It is
read-only: it never starts or stops containers. A `widgets.json` entry
`{ "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs" }`
opens it for that folder, so check `rex block ls` before opening another. If
nothing is found, `get` returns `problem` with what to set. The other methods
are `set_filter`, `toggle_service`, `pause`, `resume`, `clear_logs`,
`set_timestamps` and `rescan`. The events are `service_exited`,
`service_restarted`, `error_logged` (throttled) and `status_changed`. Full
guide: `widgets/composelogs/AGENTS.md`.

### blockwire workspace

```sh
bw=$(rex block new com.agentwidgets.blockwire.workspace \
  "{\"project\":\"$PWD/project.json\",\"editor\":\"http://127.0.0.1:7070\"}" \
  -b "$REX_BLOCK" --split right --ratio 60 --focus=false --label bw:canvas)

rex block call -b "$bw" select '{"block":"query2"}'   # show a block in its route's pipeline
rex block call -b "$bw" get | jq '{status, place, streaming}'
```

It mirrors a running `blockwire serve` (loopback only) and never writes to
it: edit through the editor's MCP, and the panes update within a second. Add
the tree with `com.agentwidgets.blockwire.tree` and the same `editor`.
Panes of one editor share the place: `place {route?, block?}` reads or sets
it. The events are `changed {version, first}`, `selected {route, block}` and
`opened {intent, block_id}`. If `get` says `down`, tell the user; the pane
has a start key that shows the command first. Full guide:
`widgets/blockwire/AGENTS.md`.

## Rules for every widget

- **Always pass `-b BLOCK` to `rex block call`.** Without it, the call goes to
  `$REX_BLOCK`, your own terminal.
- **Create widgets with `-b "$REX_BLOCK" --focus=false`** so they open beside you
  and the user keeps typing where they were.
- **Save the block ID** from `rex block new` and reuse it. Look for a widget you
  made earlier with `rex block ls --json` before making another.
- **Update as you go.** Check off each step when it is done, not all at the end.
- **The user can change the widget too.** Call `get` before relying on its
  contents.
- **A block describes itself.** `rex block inspect BLOCK --json` lists its
  methods with their argument schemas, and `rex block types --json` lists every
  flavor with its options.
- **Close a widget** with `rex block close BLOCK` when it has served its
  purpose, unless the user may want it.
