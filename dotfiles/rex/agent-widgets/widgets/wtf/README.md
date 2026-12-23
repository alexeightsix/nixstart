# WTF

"What's this ticket about?" WTF lists every ticket in your Linear workspace in
a Rex pane. Pick one, and it gathers everything about it: the ticket and its
comments and history, the GitHub pull requests linked to it, the Fathom
meetings where it came up, and a short brief that says what it is, where it
stands, what was decided, what's blocking, and who's involved, with a source
for each claim.

It only reads. It never changes, comments on, or posts anything in Linear,
GitHub or Fathom, and everything it gathers stays on your machine.

![A ticket's brief, with the ticket list on the right](screenshots/brief.png)

*The screenshots use made-up data from `fixtures/`.*

## Open one

```sh
rex block new com.agentwidgets.wtf.wtf \
  '{"root":"'"$PWD"'","github":{"repos":["acme/shop"]}}' \
  -b "$REX_BLOCK" --split right --ratio 60 --focus=false --label wtf
```

Give it a wide pane: at 100 columns or more, the list sits on the right and
the selected ticket on the left. In a narrower pane they take turns.

From a project's `widgets.json`, which opens widgets for a folder:

```json
{ "flavor": "com.agentwidgets.wtf.wtf", "label": "wtf", "split": "right", "ratio": 60,
  "options": { "github": { "repos": ["acme/shop"] }, "linear": { "team": "ACME" } } }
```

## Options

| Option | Default | What it does |
| --- | --- | --- |
| `root` | none | The project folder. The cache goes in `ROOT/.agents/wtf`. |
| `cache` | `ROOT/.agents/wtf`, else `~/.local/state/agentwidgets/wtf` | Where gathered data goes. |
| `linear.team` | every team | A team key such as `DEV`, to list only that team's tickets. |
| `linear.max_pages` | `6` | Pages of 50 tickets to list, newest updates first. |
| `github.repos` | repos linked from Linear | `owner/repo` names to search for PRs and commits that mention the ticket, and to show in the overview. |
| `fathom` | `true` | `false` skips the meeting search. |
| `models.fetch` | `haiku` | The model that fetches from Linear and Fathom. |
| `models.brief` | `sonnet` | The model that writes the brief. |
| `refresh_minutes` | `10` | How often the ticket list refreshes. `0` turns it off. |
| `max_budget_usd` | `2` | The spending cap for each headless Claude run. |
| `autostart` | `true` | `false` stops the widget from fetching on its own; it then only uses the cache and what you ask for. |
| `gatherer` | `bin/wtf-gather` | Another gatherer program (tests use a fake one). |

## Keys

| Key | Does |
| --- | --- |
| <kbd>j</kbd> <kbd>k</kbd> / arrows, <kbd>g</kbd> <kbd>G</kbd> | Move in the ticket list |
| <kbd>Enter</kbd> | Open the ticket: from the cache at once, or gather it |
| <kbd>1</kbd>–<kbd>5</kbd>, <kbd>Tab</kbd> <kbd>Shift+Tab</kbd> | Brief, Ticket, GitHub, Meetings, Overview |
| <kbd>J</kbd> <kbd>K</kbd>, <kbd>Ctrl+D</kbd> <kbd>Ctrl+U</kbd>, <kbd>Space</kbd> <kbd>b</kbd> | Scroll the left side |
| <kbd>/</kbd> | Search the list (every word must match the ID, title, status, people, project or labels) |
| <kbd>Esc</kbd> | Clear the search; in a narrow pane, back to the list |
| <kbd>f</kbd> | Scope: open tickets, mine, or all |
| <kbd>r</kbd> | Gather the open ticket again (on Overview: refresh the overview) |
| <kbd>R</kbd> | Refresh the ticket list |
| <kbd>o</kbd> | Overview |
| <kbd>h</kbd> <kbd>l</kbd> | In a narrow pane: list or detail |

In the list, ● is started, ○ not started, ◇ triage, ✓ done and × canceled.
The column after the title holds the assignee's initials. A green • marks
tickets that already have context, and ▸ marks the one that's open.

## The tabs

| Tab | Shows |
| --- | --- |
| Brief | What it is, where it stands, what was decided, what's blocking, who's involved. Every claim names its source: `[Linear]`, `[comment by …]`, `[PR #…]`, `[review by …]`, `[meeting … MM:SS]`. |
| Ticket | Status, priority, people, team, project, milestone, cycle, labels, dates and branch; parent, sub-issues, blocking and related issues; links, attachments and documents; the description; status history; every comment; the activity timeline. |
| GitHub | Each linked PR: state, author, branches, size, review decision, every check, the description, reviews, comments and inline review comments in order, commits and changed files. Then commits elsewhere that mention the ticket ID. |
| Meetings | The Fathom meetings that discussed the ticket, with why each matches, a summary, and quoted excerpts with timestamps and links. |
| Overview | Recent Linear activity, recent PRs and recent commits across the repos, and any connector that isn't connected. |

![GitHub tab](screenshots/github.png)
![Meetings tab](screenshots/meetings.png)
![Overview, when nothing is open](screenshots/overview.png)

While a ticket is being gathered, the third row shows each source's progress
(`linear✓ github… fathom· brief·`), and each tab fills in as its source
arrives:

![Gathering a ticket](screenshots/gathering.png)

A narrow pane shows the list or the detail, and <kbd>h</kbd>/<kbd>l</kbd>
switch between them:

![Searching in a narrow pane](screenshots/search.png)

## How it works

The widget never talks to the services itself. It starts `bin/wtf-gather` in
the background and reads what it writes:

- **Linear and Fathom** come from a headless Claude Code run (`claude -p`)
  that uses your claude.ai connectors. The run gets only an allow-list of
  read-only tools, every other MCP server and every built-in tool is turned
  off, and `--permission-mode dontAsk` refuses anything not on the list. The
  data is read from the tool results in the run's output, so the model never
  retypes it. A cheap model (`models.fetch`) does the fetching.
- **GitHub** comes from the `gh` CLI, with reads only: `gh pr view`,
  `gh pr list`, `gh search prs`, `gh search commits` and `gh api` GETs. PRs are
  found through Linear's GitHub integration, the ticket's branch name, and the
  ticket ID in PR titles, bodies and commit messages.
- **The brief** is one more run (`models.brief`) with no tools at all, given
  the gathered JSON.

A ticket takes about a minute to gather. Listing 300 tickets takes about ten
seconds.

### The cache

```
ROOT/.agents/wtf/
  .gitignore           "*": git never sees any of it
  config.json          the options the gatherer reads
  tickets.json         the ticket list, with fetched_at
  overview.json        recent activity, with fetched_at
  connectors.json      Linear and Fathom connector status, with when checked
  status/JOB.json      each job's progress (list, overview, ticket-ID)
  logs/JOB.log         claude's and gh's errors (no tokens)
  ABC-123/
    ticket.json        the issue and its activity, with fetched_at
    github.json        PRs and commits, with fetched_at
    meetings.json      meetings and excerpts, with fetched_at
    brief.md           the brief
    brief.json         when it was written, and by which model
```

Opening a ticket that has a folder shows it at once, and <kbd>r</kbd> gathers
it again. The ticket list refreshes every `refresh_minutes`.

### When something is missing

WTF needs `claude`, `jq` and `setsid` (util-linux) to gather anything, and
`gh` for the GitHub tab. It checks for them when it opens: a missing one is
named in the list pane and on the Overview tab, with how to install it, and
`get` reports it under `problems`.

The Linear and Fathom connectors come from your claude.ai account
(Settings › Connectors). Check what a headless run sees with:

```sh
claude mcp list        # expect "claude.ai Linear ... Connected" and "claude.ai Fathom ..."
```

If Linear isn't connected, the list says so and how to connect it. If Fathom
isn't, the Meetings tab says so and the other tabs still work. Without `gh`
(or `gh auth login`), the GitHub tab says so.

## With agents

Agents use `select`, `context` and `refresh`; see [AGENTS.md](AGENTS.md).
`context` returns the brief and links from the cache without fetching, which
makes WTF a cheap way for an agent to get up to speed on a ticket.

## Develop

```sh
REX=rex scripts/test.sh wtf          # model, gatherer (fake claude and gh) and block tests
REX=rex scripts/screenshots.sh wtf   # scenes from fixtures/, never real data
```
