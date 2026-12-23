# Project orchestrator

A repo's **standing agents** in one pane. A `widgets.json` can declare a team
of long-running Claude Code sessions, such as an orchestrator, reviewers and
an integrator. Each runs in its own Rex tab with a role prompt from the repo,
reports to the role above it, and keeps its context when you close its tab.
The pane lists each role with its running count against its `max`, the state
of its sessions, and the last report. It also starts, focuses, restarts and
stops them.

![A running team: two of three reviewers running, the orchestrator blocked](screenshots/running.png)

| Reports, newest last | Sessions, archived ones too |
| --- | --- |
| ![reports](screenshots/reports.png) | ![sessions](screenshots/sessions.png) |

## Declaring agents

Add an `agents` list to `widgets.json`, with the pane in `widgets`. Copy
[`templates/`](templates/) to start: it has an example `widgets.json` and
generic prompts for an [orchestrator](templates/orchestrator.md), a
[reviewer](templates/reviewer.md) and an [integrator](templates/integrator.md).

```json
{
  "version": 1,
  "widgets": [
    { "flavor": "com.agentwidgets.orchestrator.orchestrator", "label": "agents" }
  ],
  "agentNamePrefix": "",
  "agents": [
    { "role": "orchestrator", "title": "Project orchestrator", "prompt": "agents/orchestrator.md",
      "max": 1, "autostart": true, "cli": "claude", "permissionMode": "auto" },
    { "role": "reviewer", "title": "Code reviewer", "prompt": "agents/reviewer.md",
      "max": 3, "autostart": true, "reportsTo": "orchestrator" }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `agentNamePrefix` | Optional, top level. Put before every session name, so two repos can both have a `reviewer` (for example `"shop-"` gives `shop-reviewer`). Letters, digits and `-`. |
| `agents[].role` | Required and unique: `a-z`, `0-9` and `-`. |
| `agents[].prompt` | Required. The role's standing instructions, a markdown file relative to `widgets.json`. It must be inside the repo. |
| `agents[].title` | Shown in the pane. Defaults to the role. |
| `agents[].max` | How many sessions of this role may run at once, 1 to 9. Default 1. |
| `agents[].autostart` | `true` (one session), a number (that many, up to `max`) or `false` (the default). Only the opener and the session hook act on it. |
| `agents[].cli` | `claude` (default), `codex` or `gemini`. Anything else is refused. |
| `agents[].model` | Passed as `--model`. |
| `agents[].permissionMode` | Claude's `--permission-mode`, such as `auto`. |
| `agents[].reportsTo` | The role this one reports to, by SendMessage as well as the reports file. |

The planner's `widgets.json` fields are in [the planner's README](../planner/README.md#widgetsjson-which-widgets-open-for-a-folder).
The orchestrator entry needs no `file`: it shows the `widgets.json` that declares it.

## What happens when you open the repo

`scripts/widgets-open.sh` (and the Claude Code SessionStart hook, which runs
it) opens the pane, then runs `scripts/agents-open.sh`:

1. **The first time, nothing starts.** The pane shows every prompt and the
   exact command each role runs, and waits for you to approve them with
   <kbd>A</kbd>. Changing a prompt or a role's settings asks again.

   ![The prompts, waiting for approval](screenshots/needs-approval.png)
   ![Reviewing the prompts](screenshots/prompts.png)

2. **Approving starts every `autostart` role** that isn't running yet, each
   in a tab named `agent: <name>`. The name is the prefix plus the role, with
   `-2`, `-3`... for further instances. It is also the Claude session name
   (`claude -n`), which other sessions use with SendMessage.
3. **Opening again starts nothing new.** Each role is checked first, and
   only missing instances start.
4. Autostart never runs from a file change, and never inside an agent's own
   session, so agents don't spawn agents.

### Running, and `max`

An instance counts as **running** when the Claude session recorded for it is
live (`~/.claude/sessions/<pid>.json` with a live process). That file also
gives its state: `busy`, `idle` or `waiting`. A tab opened in the last 90 seconds
whose session hasn't appeared yet counts as `starting`. A Claude tab still
open after its agent exited counts as `exited`, which isn't running. Codex and
Gemini sessions aren't visible this way, so their tab being open means
running.

Starting refuses to go past `max`. It also refuses a name that belongs to
someone else: a live Claude session with that name, or a pane with that label,
that this repo didn't record. It never adopts them, so set `agentNamePrefix`
instead. Two openers at once take a lock (`.agents/lock`), so they can't
both start the same role.

## Sessions keep their context

Closing an agent's tab doesn't lose it. Each role instance (repo id + role +
`n`) keeps one session:

- **First start:** a new UUID is minted, and the agent starts with
  `claude --session-id <uuid> -n <name> "<start prompt>"`. The start prompt
  names the role, its prompt file and the reports file, and, only when
  `reportsTo` is set, the session to SendMessage. It defers to the prompt file:
  where the role's prompt says otherwise (say, "send no messages"), the prompt wins.
- **Later starts:** if that session's transcript is still on disk, the agent
  resumes with `claude --resume <uuid> -n <name>` in **the same folder** it
  started in. Claude files transcripts by folder
  (`~/.claude/projects/<folder>/<uuid>.jsonl`), so the folder is recorded too.
- **Transcript gone:** it starts fresh, says so, and archives the old record.
  So does a recorded ID that isn't a UUID: only UUIDs reach `--resume`.
- **Start fresh on purpose:** <kbd>R</kbd> archives the old session and starts
  a new one. Archived sessions stay listed under **sessions**, with their IDs,
  so any of them can be reopened with `claude --resume <id>` from their folder.
- **Repo moved:** the repo id travels with it. A session made in the old
  folder resumes from the new one, after its transcript is copied to the new
  folder's transcript directory.

To go back to an agent by hand, from the repo: `claude --resume <id>` with the
ID from the sessions view, `.agents/sessions.json` or
`scripts/agents-open.sh --sessions`.

**Trust:** agents run in the repo root, and only once Claude Code trusts it.
Run `claude` there once and accept "trust this folder". Until then the pane
and the opener say so and start nothing. Nothing here answers or sidesteps
that prompt. It doesn't pass `--add-dir` from another folder or pre-grant the
repo in settings: that's your decision.

**Codex and Gemini:** declared roles start with their CLI, which must be
logged in. Gemini starts with `--session-id` and resumes with `--resume <id>`.
Codex can't be given a session ID up front, so a Codex role starts fresh each
time; it would need `codex resume <id>` with an ID recorded after it starts,
which isn't built yet. Only Claude is tested.

## Where everything lives: `.agents/`

Beside `widgets.json`, kept out of git through `.git/info/exclude` (no
tracked file changes):

| File | What |
| --- | --- |
| `.agents/id` | The repo's UUID, minted on first use. It isn't committed: a clone is another workspace with its own sessions, and a move keeps the folder, so the id goes with it. |
| `.agents/sessions.json` | One record per role instance: `{role, n, name, cli, sessionId, cwd, createdAt, lastOpenedAt, state: active\|archived, note, block_id, window_id}`. |
| `.agents/reports.jsonl` | The reports, one JSON object per line (below). |
| `.agents/transcripts/` | Symlinks to each session's Claude transcript, so the context is reachable from the project. |
| `.agents/approved.json` | The fingerprint of the prompts and settings you approved. |

Everything is kept in the project, so it travels with the folder; nothing is
written to the home folder. The transcripts themselves stay where Claude
writes them, and `.agents/transcripts/` links to them. A `git clean -fdx`
removes `.agents/`, and with it the session records. The transcripts survive
under `~/.claude/projects`.

**Why not a database?** Zed's [DeltaDB](https://zed.dev/blog/introducing-deltadb)
ties agent conversations to code, which is close to what this needs. It was
announced in June 2026, and the [Delta](https://zed.dev/blog/introducing-delta)
app built on it went into private beta in August 2026. Its
[site](https://delta.dev/deltadb) states no license and no public API or file
format, and it runs hosted by Delta or self-hosted on request. Claude Code
sessions sync into it through Delta's own integration. That makes it an
unreleased, closed dependency, so these plain files (JSONL plus symlinks) are
what works today. SQLite would add a dependency without making reports or
session records any easier to share between shell, Lua and agents.

## Reports

Agents append to `.agents/reports.jsonl`:

```json
{"time":"2026-12-23T14:24:00Z","role":"reviewer","session":"reviewer","kind":"done","text":"feat/cart-totals approved with 2 fixes","refs":["a1b2c3d"]}
```

`kind` is `status`, `finding`, `done` or `blocked`. Each agent also sends
its report by SendMessage to the role it `reportsTo`. The file is the
record: the orchestrator rereads it, so a missed message loses nothing. The
pane polls it every 2 seconds. Its time column shows times in UTC.
`.project-log.jsonl` (the planner's session log) stays separate: it records
which sessions worked on a plan, not what they reported.

## A live run (2026-12-23)

A scratch repo declaring an orchestrator (`max 1`) and a reviewer (`max 1`),
both `autostart`, with three-line prompts that write one report and stop:

1. In a folder Claude doesn't trust, approving starts nothing and says why.
   ![Untrusted repo: refused](screenshots/live-untrusted-refused.png)
2. In a trusted one, the first open shows the pane and waits for approval;
   approving starts both, and each writes its report.
   ![Both running, idle, with their reports](screenshots/live-running.png)
3. A second open starts nothing (`running agent: demo-orchestrator`,
   `running agent: demo-reviewer`); `--start orchestrator` and the pane's
   `start {"role":"reviewer"}` are refused with "already has 1 of 1 running".
4. Stopping the reviewer (<kbd>x</kbd>) and opening again resumed the same
   session ID, which still knew what it had been told and had done:
   ![The resumed reviewer remembers](screenshots/live-resumed-reviewer.png)

## Keys

| Key | Does |
| --- | --- |
| <kbd>j</kbd> <kbd>k</kbd> / arrows | Move between roles, or scroll the other views |
| <kbd>s</kbd> | Start the selected role's first instance that isn't running (resuming its session if it has one) |
| <kbd>Enter</kbd> | Focus the role's running tab |
| <kbd>r</kbd> | Restart: close the tab and resume the same session in a new one |
| <kbd>R</kbd> | Start fresh: archive the session and start a new one (asks first) |
| <kbd>x</kbd> | Stop: close the tab (asks first). The session is kept and resumes next time |
| <kbd>o</kbd> | Open the reports file in a new tab (`less +F`) |
| <kbd>/</kbd> | Filter roles (and reports) |
| <kbd>Tab</kbd> | Next view: roles, reports, sessions, prompts |
| <kbd>p</kbd> | The prompts, with each role's command |
| <kbd>A</kbd> | Approve the prompts (from the prompts view; asks first) |
| <kbd>g</kbd> | Reload now |
| <kbd>Esc</kbd> | Clear the message and the filter |

## The opener from a shell

```sh
scripts/agents-open.sh [DIR]                 # autostart (what the hook does)
scripts/agents-open.sh --dry-run [DIR]       # what would start, and the commands
scripts/agents-open.sh --status [DIR]        # each role: running/max, sessions and states
scripts/agents-open.sh --sessions [DIR]      # every recorded session, archived too
scripts/agents-open.sh --start reviewer [--n 2] [--fresh] [DIR]
scripts/agents-open.sh --stop reviewer [--n 2] [DIR]
```

`--start` refuses until the prompts are approved in the pane.

## Agents

Agents use the pane's methods (`get`, `start`, `stop`, `restart`, `reports`,
`sessions`, `report`, `refresh`); see [AGENTS.md](AGENTS.md). There is no
method to approve prompts: only a person can, with <kbd>A</kbd>.
