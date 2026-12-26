# Design: the blockwire workspace widget

Status: **M1 built** (December 23, 2026), on branch `feat/blockwire-m1` (§11).
The design was approved after nixstart-reviewer's review and merged to main
(`56bf071`). The layout entry, `requires`, the options and the flavor names
are decided (§1, §2.4), and so are D1–D6 (§9).
This widget mirrors the blockwire web editor in a Rex session: three panes laid
out like the editor, live updates, keyboard and mouse, the review flow, the
standing role agents, and project info such as Docker logs.

Facts marked **verified** were checked on December 23, 2026. They were checked
against Rex 1.1.0-preview.2 (a throwaway server on a private socket) and
against the live editor at `127.0.0.1:7070`, which serves
`my-app/project.json` with 59 routes and schedules, 318 blocks and 740 wires.
The editor's project is about 520 KB. Everything else is a plan.

## 0. What the web editor is today (confirmed in code)

| Area | Web editor (`docs/editor.md`, `editor/src/App.tsx`) |
| --- | --- |
| Header | The project name, the save state, a breadcrumb (Routes › All blocks › route › container), the URL bar and Search (Ctrl+K), the problem count (opens **Problems**), **Review** (with a change count), Agent, Undo and Redo, Types, Docs, More, Lock, **Run/Stop**, and the sidebar toggle. |
| Left | The **Agent** panel, open by default: up to 8 Claude Code tabs (`editorapi/claude.go`). Each tab has a conversation, Allow/Deny permission prompts, unread state, prompts, and voice. |
| Middle | The canvas. It opens on **Routes** (one line per route, grouped by workspace). Enter goes into a route's pipeline (blocks, ports, wires). Also: **All blocks**, focus mode, collapsing, and the **minimap** in the canvas's bottom-right corner. The **Inspector** is a right-hand drawer over the canvas. **Problems** is a dialog, and the **Dev panel** shows run, traces and debug. **Block tests** is a tab in the Inspector. |
| Right | The sidebar: **Blocks / Library / Tree** (Tree by default), plus a **Queue** tab on `feat/work-queue`. The **Review** panel opens to the right of it. |
| Review | Review mode (Shift+R): changed blocks get a ring, the panel lists changes in pipeline order with a diff, J/K walks them, each change has a status (Pending/Done/Needs changes/Skipped) and comments, and there's Revert, Approve all, and Commit reviewed. On `feat/work-queue` (not merged, so `GET /api/workqueue` answers 404 on the live editor) the **Work queue** is review mode's front end: items carry who changed them and when, and **Mark reviewed** is R. |

## 1. The `widgets.json` entry

The workspace is a **layout entry**: a container with **no flavor of its own**,
shaped `{session?, children, requires?}` (decided by nixstart-pm on December
23, 2026). The children decide which panes open; there is no `panes` toggle.

```json
{ "version": 1,
  "widgets": [
    { "session": "my-app",
      "requires": {
        "com.agentwidgets.blockwire.workspace": "^1",
        "com.agentwidgets.composelogs.composelogs": "^1",
        "com.agentwidgets.agentroles.switcher": "^1"
      },
      "children": [
        { "flavor": "com.agentwidgets.blockwire.workspace", "label": "bw:canvas",
          "file": "project.json",
          "options": { "editor": "http://127.0.0.1:7070",
                       "serve": ["blockwire", "serve", "-project", "{project}", "-addr", "{addr}"],
                       "follow_editor": false } },
        { "flavor": "com.agentwidgets.blockwire.tree", "label": "bw:tree",
          "split": "right", "ratio": 22, "anchor": "bw:canvas",
          "options": { "editor": "http://127.0.0.1:7070" } },
        { "flavor": "com.agentwidgets.agentroles.switcher", "label": "bw:agents",
          "split": "left", "ratio": 24, "anchor": "bw:canvas" },
        { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "bw:logs",
          "split": "below", "ratio": 30, "anchor": "bw:canvas", "options": { "title": "logs" } }
      ] }
  ] }
```

Layout entry fields:

| Field | Default | Meaning |
| --- | --- | --- |
| `session` | see §2.1 | The Rex session name. |
| `children` | (required) | The panes, `[{flavor, label, split, ratio, anchor, file?, options}]`. `anchor` is the label of the pane to split, and the first child opens as the session's first window. To leave a pane out, leave out its child. planner's opener implements this generically on branch `feat/widgets-layout`. |
| `requires` | none | **Decided**: per entry, `{"flavor": "semver range"}` with `^`, `~` or an exact version. Each widget's version is the **`version` field of its entry in `plugins.lua`** (for example `{ name = "com.agentwidgets.blockwire", module = …, version = "1.0.0" }`), so the opener can check installed versions without opening a block. |

`com.agentwidgets.blockwire.workspace` child (the canvas). **All widget
settings go under `options`**; the project file is the child's `file`, which
the opener maps through `FILE_OPTION` to the `project` option, with
`FILE_DEFAULT` `"project.json"`:

| Option | Default | Meaning |
| --- | --- | --- |
| `project` (from `file`) | `project.json` | Relative to `widgets.json`. The widget reads it only to name things and to check that it's the project the editor serves. Every read and write goes through the editor. |
| `editor` | `http://127.0.0.1:7070` | Must be a loopback `http` URL (reviewer commit `c30edb7` enforces this in the spike). |
| `serve` | `["blockwire","serve","-project","{project}","-addr","{addr}"]` | The argv behind the "start it" key. See §2.5 for how it runs. A repo that runs blockwire through a flake writes `["nix","develop","-c","blockwire","serve","-project","{project}","-addr","{addr}"]`. |
| `follow_editor` | `false` | When true, moving in Rex also moves an open web tab (`navigate`). See decision D2. |

The `com.agentwidgets.blockwire.tree` child takes `options.editor` with the
same default. All children of one session that use the same `editor` share
one hub (§3).

**When a required widget is missing**, or its version doesn't match the range:
the opener skips the children with that flavor and reports them, and the rest
of the entry still opens. The canvas status bar shows `logs: composelogs ^1
not installed` or `agents: agentroles switcher not installed`, with the
install hint. A missing dependency never fails the whole entry.

## 2. Startup and idempotency

1. **The session name**: the layout entry's `session` if given, otherwise the repo's GitHub name,
   which is the last path segment of `git remote get-url origin` with `.git`
   stripped (both `git@github.com:o/name.git` and `https://…/o/name` work).
   With no remote it's the basename of the folder that holds `widgets.json`.
   my-app has no remote, so it gets `my-app`.
2. **Reuse**: if a session with that name exists, the opener works inside it.
   Otherwise it creates the session (`rex session new NAME`). Opening twice
   never creates a second session.
3. **Only missing panes**: panes are found by **label** inside that session.
   The opener lists the blocks (`rex block list -s NAME --json`) and creates
   only the children whose label is missing, anchored on the panes that exist.
   With the example in §1:
   - `bw:canvas` first, as the session's first window.
   - `bw:tree`, split right of the canvas at 22%.
   - `bw:agents`, split left of the canvas at 24%.
   - `bw:logs`, split below the canvas at 30%.
   A pane the user closed comes back on the next open. A pane the user moved
   stays where it is, because only its label matters. The `bw:server` tab
   (§2.5) isn't a child: the canvas opens it on demand.
4. **Who does it (decided)**: planner's opener (`scripts/widgets-open.sh` and
   `widgets-plan.lua`) implements the declarative `session` plus `children`
   entry generically, on the follow-up branch `feat/widgets-layout`. This
   widget only declares its children in `widgets.json`, and there is **no**
   `layout`-method fallback. A missing required widget skips its pane with a
   message and never fails the entry. The opener should reuse the default
   shell pane that `rex session new` creates (§10).
5. **The editor isn't running**: every pane checks `GET {editor}/api/health`.
   If it fails, the canvas shows one clear message:
   `blockwire editor not reachable at 127.0.0.1:7070 (connection refused)`
   with two keys:
   - <kbd>s</kbd> **start it**: opens (or reuses) a `bw:server` tab in the
     session that runs `options.serve`. The pane then polls health every
     second and loads when the editor is up. `blockwire serve` is the
     headless mode: its `/mcp` edits the saved project when no browser tab is
     open. How it runs:
     - `serve` is an **argv array, never a shell string**, and it never goes
       through `sh -c`. An option that isn't an array of strings is refused,
       with a message.
     - `{project}` (the absolute project path) and `{addr}` (host:port from
       `editor`) are substituted **inside each element separately**, as plain
       text. A substituted value can never add or split arguments.
     - Before it runs, the pane shows **the full command** (each argument
       quoted) and the folder it will run in, and waits for
       <kbd>enter</kbd> to run it or <kbd>esc</kbd> to cancel.
     - It runs as the terminal block's `command` argv (no shell), labelled
       `bw:server`.
   - <kbd>r</kbd> retry.
   Neither the opener nor the widget starts the server unasked (decision D4).
6. **The wrong project**: if `GET /api/project` returns a `name` that isn't
   the project's, the status bar warns `editor serves "x", not my-app` and
   editing turns off.

## 3. The panes, feature by feature

Legend: **K** keep, **S** simplify, **O** omit for the MVP, **L** later.

### Plugin shape

There is one plugin, `com.agentwidgets.blockwire`, with these flavors (the
same names everywhere: in `widgets.json`, in code and in docs):
- `com.agentwidgets.blockwire.workspace`: the middle pane (the canvas). There's
  no separate `blockwire.canvas` flavor; "canvas" is only the pane's name and
  its label `bw:canvas`.
- `com.agentwidgets.blockwire.tree`: the right pane.
- `com.agentwidgets.blockwire.agents`: the left pane, a thin fallback used only
  if the agent-roles switcher isn't installed (M4).

All blocks of a plugin run
in **one Lua process**, so the module holds a **hub** per editor URL:
- one data source (§4) and one decoded project, shared by every pane;
- the shared **place**: view, route, selected block, and open Inspector.

Panes subscribe to the hub. When the hub changes, it marks each pane dirty, and
a 0.15 s `self:every` timer bumps `self.state.rev` so Rex redraws. This is the
pattern composelogs uses. This needs no hidden controller block. M1 must
**verify** that two blocks of one plugin share module state. If they don't,
the fallback is a hub block plus `rex.wait` events. Each pane keeps its own
view state (scroll, expanded nodes, filter) in `self.state`, so a restart
restores it.

### Left: agents (`bw:agents`)

Per the user's clarification, this isn't one chat. It's an **agent switcher**
for the standing role agents that `agent-roles` builds:

| Role | Max | Notes |
| --- | --- | --- |
| Orchestrator | 1 | Owns the plan and checklist, assigns work |
| Builder | n | Builds app features through the editor API or MCP |
| Framework smith | n | Extends the blockwire framework itself |
| Reviewer | n | Reviews every branch or change before merge |
| Integrator | 1 | Merges, runs the gates, pushes main |
| Tester/QA | n | Block tests, conformance, e2e, flaky-test hunting |
| Doc keeper | 1 | Docs, spec and site with no drift |
| Watcher/ops | 1 | Tails composelogs and errors, files findings to the orchestrator |
| Plan keeper | 1 | haiku, checklist upkeep |

- **The list**: each role shows its status dot (running / idle / waiting /
  stopped), `count/max`, and a one-line **last report** from `.agents/`. K.
- <kbd>Enter</kbd> or a click: focus that role's live session. Each role is a
  **real `claude` running in its own Rex tab** (resumable with `--resume`),
  opened by agent-roles' opener when it's missing. Embedding a real Claude
  Code in a pane works, because it's just a shell block. K.
- <kbd>n</kbd> starts another instance (up to max). <kbd>x</kbd> stops one
  after a confirmation. K.
- **The roster** comes from `agents.roster` once headless-ui P0 ships. Until then it is read directly from the `widgets.json` `agents` section and `.agents/sessions.json`. The Rex orchestrator owns start and stop (see §4.1).
- **The preferred implementation**: `requires` the agent-roles switcher
  widget, and this plugin's `com.agentwidgets.blockwire.agents` stays a thin
  fallback. Contract
  questions are out to `agent-roles`: the flavor, the `role_selected` event,
  `get`, and the roster fields.
- **The web sidebar's own agents** (`claude.go`, up to 8 tabs): a second
  section, "Editor agents", mirrors them **read-only**. It shows each tab's
  state and last message, taken from the `state` and `msg` events on
  `/api/cc/events`. <kbd>Enter</kbd> on one shows its stream in a text view,
  and <kbd>m</kbd> sends a message (`POST /api/cc/send`). S in M4.
  Permission prompts (Allow/Deny) stay in the web editor for now (O).
- Prompts, voice and the prompt editor: O.

### Middle: canvas (`bw:canvas`)

The top line is the header, the bottom line holds key hints and status, and
the body has one of these modes. The keys for each mode are in
[Key tables](#key-tables).

| Web | Terminal | |
| --- | --- | --- |
| Breadcrumb and URL bar | The top line shows `my-app › GET /api/mixes › ListMixes`. An address prompt has completion from `/api/nav/complete`, and Enter resolves it with `/api/nav/resolve`. | K |
| Save state, problem count, review count, Run state | Right-aligned badges: `● saved`, `⚠ 3`, `Review 5`, `▶ dev :8088`. | K |
| **Routes** list | The default mode: rows show method, path and description, grouped by workspace, with a problem count. Filtering is a <kbd>/</kbd> prompt, not type-to-filter, so letters stay free for commands. | K |
| **Pipeline** canvas | A route as a **vertical box graph** in data-flow order: request, then the steps, then the response. Each block is a 3-line box (kind badge, name, a one-line description, the in/out port names). Wires are drawn as `│ ├─ └─▶`, and a branch fans out into side-by-side columns, up to 3 wide, collapsing beyond that. A gate or condition is a label on the edge. Nested containers show indented. Problems color the box border. | S |
| All blocks, workspaces | A list by workspace and kind (no free 2D layout). | S |
| Minimap | Omitted. The header shows `step 4/11 · route 12/59` instead. | O |
| Focus mode, collapse, LOD | Collapsing a container is K. The others don't apply in a terminal. | O |
| **Inspector** drawer | A right-hand drawer (`cut_right` 45%) showing name, description, tags, kind, inputs and outputs with types and validation, config fields, timeout, problems, and a **Tests** tab. SQL and Go show in a scrollable `text_view`. | K (read in M1/M2, edit in M3) |
| **Problems** dialog | A list of diagnostics; Enter jumps to the block. | K |
| **Review / Work queue** | Its own mode. See below. | **K (required)** |
| Block tests | The Inspector's Tests tab lists cases and their last result, and can run them (`POST /api/blocks/test`, NDJSON streamed through `curl -N`). | K (M3) |
| Dev panel, Run/Stop, traces, debugger | Run and stop (MCP `run`/`stop`). Traces are a list. Debugging is O. | S (M4) |
| Types dialog, Project settings, Docs, page builder, custom block UIs | Omitted. A one-line note says "open in web editor". Opening the web editor at the current place uses the `#/` deep link. | O |

**The review flow** is required, because the user asked for parity with the
web editor:
- **The queue**: a list grouped by route in pipeline order. Each item shows
  its status (pending / reviewed / needs changes / skipped), its change type
  (Added / Edited / Deleted / Moved / Rewired), who changed it (Agent / You)
  and when, and its comment count. The header shows "3 of 12 · 9 pending".
  The filter chips become one key that cycles All / Pending / per type.
- **The item**: a before/after **diff** of name, description, config (SQL and
  Go as a unified line diff, colored green and red), ports, wires in and out,
  timeout, tags and test cases, plus the comment thread. The canvas focuses
  the block in its pipeline.
- **Actions**: mark reviewed (then go to the next item), comment, needs
  changes (with a comment, which hands the item back to the agents), skip,
  next and previous, revert this change (after a confirmation), approve all,
  and commit reviewed (with a message prompt). The keys are in the Review
  table of [Key tables](#key-tables). The commit is enabled only when nothing
  is Pending or Needs changes, otherwise it says what's left.
- **Data**: `GET /api/review` (the changed and deleted lists and the baseline)
  plus `GET /api/review/notes` today. `GET /api/workqueue` (with `source`,
  `createdAt` and `commit`) once `feat/work-queue` merges. The Lua model takes
  either, so it works now and gets better later. The diff is computed from
  `GET /api/history/{sha}` (the base snapshot) against the current project.
  Ask `work-queue` for a server-side diff endpoint, so the Lua side doesn't
  have to diff configs.
- Read-only mode (`GET /api/mode`) hides the actions, as on the web.

### Right: tree (`bw:tree`)

| Web Tree | Terminal | |
| --- | --- | --- |
| Workspaces › routes and schedules › request, steps, response; nested blocks under their containers; **Shared** and **Not used by any route** | The same structure, built in `model.lua` from the decoded project (a port of `editor/src/outline.ts`). Problem counts show at the right. | K |
| Click or Enter goes there | Enter (or a click) sets the hub's **place**: a route goes in, a step centers its block in the canvas pane. | K |
| ↑↓ ←→, a letter jumps, Space opens the Inspector, 0/D disables, Delete deletes, Shift+F10 opens the menu | Arrows are K. Space opens the Inspector in the canvas pane, K. Disable and delete are M3, with a confirmation. Letter jumps are O, because letters are commands and filtering is `/`. The menu is O. | K/S |
| Search filters as you type, keeps matching branches open | A <kbd>/</kbd> prompt (not type-to-filter). The local filter runs over name, path, kind and description, keeping matching branches open. Below it, server hits from `GET /api/search?q=` (fields, code at `file:line`) go to the place they resolve to. | K |
| Follows you (lights up the current route or block) | Follows the hub place, so it lights up what the canvas or a web tab shows. | K |
| Tags filter and Group by | A key cycles a tag filter. Group by is O. | S |
| Blocks and Library tabs (palette, drag to add) | Omitted, because adding blocks is an agent's job here. | O |
| Queue tab | Lives in the canvas pane's review mode. The tree shows a `Review 5` row at the top that jumps to it. | S |
| Minimap | The tree's bottom 6 rows show a **mini-outline** of the current pipeline (step names with the cursor), which stands in for the minimap's "where am I". | S |

### Key tables

Rules:
- Rex names keys as `rex send-key` does: <kbd>shift+r</kbd> **is** the
  capital R; there's no separate `R` binding. This doc writes capitals as
  `shift+letter` and binds each physical key once per mode.
- Filtering and search are always <kbd>/</kbd> (a `self:input` prompt). No
  pane filters as you type, so letters stay free for commands.
- A mode's own table wins over the global one. The only global letters are
  <kbd>g</kbd>, <kbd>o</kbd>, <kbd>p</kbd>, <kbd>w</kbd> and <kbd>u</kbd>,
  and no mode rebinds them.
- The hint bar (`frame:hints`) shows the current mode's keys.

**Canvas, global** (every mode, unless a prompt is open):

| Key | Does |
| --- | --- |
| <kbd>g</kbd> | The address prompt (`/api/nav/complete`, Enter resolves) |
| <kbd>p</kbd> | Problems mode |
| <kbd>w</kbd> | Review / Work queue mode on or off (the web's Shift+R) |
| <kbd>o</kbd> | Open the web editor at the current place |
| <kbd>u</kbd> / <kbd>shift+u</kbd> | Undo / redo (the server's undo, M3). Never "revert" |
| <kbd>shift+r</kbd> | Run or stop the dev API (M4). The only binding of R |
| <kbd>shift+f</kbd> | Follow the web editor on or off (D2) |
| <kbd>ctrl+r</kbd> | Refetch now (the spike used <kbd>r</kbd>; M1 moves it here) |
| <kbd>?</kbd> | Show every key |
| <kbd>esc</kbd> | Back one level: Inspector → Pipeline → Routes |

**Routes**:

| Key | Does |
| --- | --- |
| <kbd>↑↓</kbd> <kbd>j</kbd> <kbd>k</kbd> | Move |
| <kbd>enter</kbd> | Go into the route (Pipeline) |
| <kbd>/</kbd> | Filter by method, path, name or description (<kbd>esc</kbd> in the prompt clears it) |

**Pipeline**. The **act-on-block keys** (headless-ui §5.4) apply to the
selected block:

| Key | Does |
| --- | --- |
| <kbd>↑↓</kbd> <kbd>j</kbd> <kbd>k</kbd> | Previous or next step |
| <kbd>←→</kbd> | Move between branches; <kbd>→</kbd> on a container goes in |
| <kbd>enter</kbd> / <kbd>i</kbd> | Open the Inspector |
| <kbd>z</kbd> | Fold or unfold a container |
| <kbd>/</kbd> | Search this pipeline (then the project, via `/api/search`) |
| <kbd>c</kbd> | Act: open its code (`$EDITOR +line file`) |
| <kbd>t</kbd> | Act: its tests (`blockwire test -block X`) |
| <kbd>l</kbd> | Act: logs |
| <kbd>a</kbd> | Act: the agent session working on it |
| <kbd>e</kbd> | Act: edit a field (opens the Inspector on it; M3) |
| <kbd>d</kbd> / <kbd>delete</kbd> | Disable or enable / delete, after a confirmation (M3) |

**Inspector** (drawer focused):

| Key | Does |
| --- | --- |
| <kbd>↑↓</kbd> | Move between fields |
| <kbd>enter</kbd> / <kbd>e</kbd> | Edit the field (M3) |
| <kbd>[</kbd> <kbd>]</kbd> | Settings tab / Tests tab |
| <kbd>t</kbd> | Run this block's tests (same as Pipeline <kbd>t</kbd>) |
| <kbd>c</kbd> | Open its code |
| <kbd>esc</kbd> | Close the drawer |

**Problems**: <kbd>↑↓</kbd> move, <kbd>enter</kbd> jumps to the block,
<kbd>/</kbd> filters, <kbd>esc</kbd> closes.

**Review / Work queue**. Letters here are review verbs; the act-on-block keys
are **off**:

| Key | Does |
| --- | --- |
| <kbd>↑↓</kbd> <kbd>j</kbd> <kbd>k</kbd> | Previous or next item |
| <kbd>r</kbd> | Mark reviewed, then the next item |
| <kbd>n</kbd> | Needs changes (prompts for a comment) |
| <kbd>s</kbd> | Skip |
| <kbd>m</kbd> | Comment (a message; not <kbd>c</kbd>, which is code elsewhere) |
| <kbd>x</kbd> | Revert this change, after a confirmation (not <kbd>u</kbd>, which stays undo) |
| <kbd>f</kbd> | Cycle the filter: All / Pending / per type |
| <kbd>shift+a</kbd> | Approve all |
| <kbd>shift+c</kbd> | Commit reviewed (prompts for a message) |
| <kbd>enter</kbd> | Show the item's block in the Pipeline (review mode stays on) |
| <kbd>i</kbd> | Open the Inspector on the item's block |
| <kbd>w</kbd> / <kbd>esc</kbd> | Leave review mode |

How the act-on-block keys and review mode overlap, explicitly:
- <kbd>c</kbd>, <kbd>t</kbd>, <kbd>l</kbd>, <kbd>a</kbd>, <kbd>e</kbd> and
  <kbd>d</kbd> act on the block only in Pipeline and the Inspector. In review
  mode they do nothing (comment is <kbd>m</kbd>). To act on a review item's
  block, press <kbd>enter</kbd> or <kbd>i</kbd> first.
- <kbd>u</kbd> is undo in every mode. In review mode, revert is <kbd>x</kbd>.
- <kbd>r</kbd> is "mark reviewed" in review mode, "retry" on the editor-down
  screen, and nothing elsewhere. Run/Stop is <kbd>shift+r</kbd> only.
- <kbd>s</kbd> is "skip" in review mode and "start it" on the editor-down
  screen; the two screens are never shown at once.

**Editor down**: <kbd>s</kbd> shows the start command (then <kbd>enter</kbd>
runs it, <kbd>esc</kbd> cancels), <kbd>r</kbd> retries.

**Tree pane**:

| Key | Does |
| --- | --- |
| <kbd>↑↓</kbd> <kbd>j</kbd> <kbd>k</kbd> | Move |
| <kbd>←→</kbd> | Close or open a branch |
| <kbd>enter</kbd> | Go there (sets the shared place) |
| <kbd>space</kbd> | Open the Inspector in the canvas pane |
| <kbd>/</kbd> | Filter plus server search |
| <kbd>shift+t</kbd> | Cycle a tag filter |
| <kbd>d</kbd> / <kbd>delete</kbd> | Disable / delete, after a confirmation (M3) |
| <kbd>esc</kbd> | Clear the filter |

**Agents pane**: <kbd>↑↓</kbd> move, <kbd>enter</kbd> focuses the role's
tab, <kbd>n</kbd> starts another instance, <kbd>x</kbd> stops one (after a
confirmation), <kbd>m</kbd> messages an editor agent, <kbd>/</kbd> filters.

### Interaction

- **Keyboard first**, with the tables above. <kbd>tab</kbd> is left to Rex
  for moving focus between panes.
- **Mouse is available** (verified). A Lua block's `on = { mouse =
  function(self, e) }` receives `{ button = "left", kind = "press", mods = "",
  x = 5, y = 2 }` with 1-based cells. `keys.mouse` and `on.click` don't exist,
  and Rex warns about them. Each draw records each row's hit target in
  `self.cache.hits[y]`, so a click selects a row, a double click (a second
  press within 400 ms) goes there, and the wheel scrolls. Wheel event names
  need checking in M2.
- **Cross-pane selection sync**: every pane writes the **place** to the hub
  and redraws from it. Tree Enter sets `{route, block}`, the canvas focuses
  that block, and its Inspector (if open) switches to it. The canvas selection
  lights up the tree row. With `follow_editor` on, a place change also calls
  MCP `navigate {path}`, which moves an open web tab. Following the web tab's
  place back into Rex needs a server-side "place" resource (asked of
  headless-ui), so it's L.

## 4. Real time

What a Lua block can do (verified): run processes (`rex.exec`, and
`rex.exec.start` with streaming `stdout` callbacks), use JSON (`rex.json`),
and set timers (`rex.after`, `self:every`). It has **no sockets and no HTTP
library**, so all HTTP is `curl`. A process has to start from a `rex.after`
coroutine, because a command ends when the callback that started it returns
(a lesson from composelogs).

- **The push channel**: one `curl -sN {editor}/api/cc/events` per hub, read
  line by line. **Verified**: it's allowed from a non-browser client (no
  `Origin` header, loopback), and without `?page=` plus a `POST
  /api/cc/tools` it never becomes the tool page, so MCP calls never route to
  Rex. Events used:
  - `project-changed` (the version) → refetch;
  - `review-changed` → refetch the review and the queue;
  - `state` and `msg` → the editor-agents mirror.
  On connect it replays every sidebar agent's log, so the parser skips `msg`
  until `ready` (or keeps only the last N).
- **A cheap check and fallback**: `curl -sI {editor}/api/project` returns
  `X-Project-Version` (**verified**: HEAD works, and the server answers
  without sending the body). The hub polls it every 2 s only while the stream
  is down, and also once after a reconnect.
- **Fetching**: on a version change, `GET /api/project` (520 KB for my-app) →
  `rex.json.decode` → derive routes, pipelines and the tree in `model.lua`.
  M1 measures the decode and derive time. If it's over 150 ms, switch to MCP
  `get_project` (the summary) plus `get_block` per opened route, and ask
  headless-ui for view-model endpoints.
- **Other streams**: `/api/dev/events` (dev API status and traces) and test
  NDJSON, the same way, started only while their view is open.
- **Reconnects**: exponential backoff from 0.5 s to 10 s. The status badge
  shows `⟳ reconnecting` or `✕ editor down`.
- **Risk: the stream and the poll loop may not coexist.** The spike found that
  a second `rex.after` coroutine never ran while another one sat in
  `rex.sleep` (§10). The SSE reader is a `rex.exec.start` handle whose
  `stdout` callback must keep firing while the plugin-wide poll loop sleeps,
  and while `h:wait()` blocks in its own coroutine. That combination is
  untested. **M1 verify item**: one block test starts the cc/events reader
  and the poll loop together, triggers a `project-changed` (an edit on a
  throwaway `blockwire serve`), and checks that the event arrives within 1 s
  while the loop keeps ticking. If they don't coexist, the fallbacks in order
  are:
  1. Make the stream reader the single loop: its callback does the HEAD
     checks, and there's no `rex.sleep` loop.
  2. Poll only (HEAD every 1 s), as the spike does today.
  3. Move to `blockwire rpc --stdio` early.
- **Shaped for headless-ui later**: all I/O goes through one `transport.lua`
  with `subscribe(on_event)`, `get(path)`, `call(tool, args)` and
  `intent(name, args)`. Today it maps to the routes above. When the
  headless-ui protocol lands, only `transport.lua` changes. My requirements
  are with headless-ui (summarized in §8).


### 4.1 Migration path to the headless-ui protocol (`blockwire rpc --stdio`)

headless-ui's design (`docs/design/headless-editor.md` §5 and §5.5, branch
`docs/headless-ui`) adopts all six asks from §8. Its long-term transport for
Lua is **`blockwire rpc --stdio`**: NDJSON JSON-RPC on one subprocess,
started with `rex.exec.start(argv, {stdout = fn, stdin = true})`. The same
methods and events as the WebSocket.

- **Today (MVP)**: `transport.lua` uses HTTP and curl:
  - `HEAD /api/project` for the version;
  - `/api/cc/events` with no `?page`;
  - `POST /mcp` for headless tools;
  - `/api/nav/*` and `/api/search`.
- **Swap, P0/P2 of their plan**: a `transport_rpc.lua` with the same four
  functions over `rpc --stdio`. In `create` it sends `hello {client: "rex",
  wants: ["workspace"]}`, then `subscribe ["rev", "routes", "tree", "scene",
  "review", "queue", "diagnostics", "dev", "agent", "place", "workspace"]`.
  The hub prefers rpc when `blockwire rpc --help` exits 0, and otherwise falls
  back to HTTP.
- **What moves server-side** when it lands, deleting Lua code:
  - the routes, tree and pipeline derivations become `routes.rows`, `tree
    {parent?}` and `scene {route}` (with `{rank, order}`, so the box graph
    needs no layout code);
  - the Inspector becomes `inspector {block}` fields;
  - the review diff becomes a server-side diff on review items;
  - the place becomes `place.get` and `place.set` plus the `place` event,
    which makes follow bidirectional with no tab needed;
  - edits become intents (`block.rename`, `block.set_field`, `review.mark`,
    `review.set_status`, `tags.set`) returning `{rev, step}`, with `undo
    {scope:"user"}`, and the actor `rex:<pid>` fixes attribution (D3).
- **Workspace control**: the widget announces the `workspace` capability and
  executes `workspace.open {intent, placement}`. It maps `open.resolve`
  intents to Rex:
  - `file` → a split running `$EDITOR +line path`;
  - `command` → a terminal split;
  - `logs` → composelogs;
  - `agent` → a split running the `attach` argv;
  - `url` → `xdg-open`.
  Opened panes are remembered in `self.state` and focused, not duplicated.
  Panes are created natively with `rex.session.new_window` / `new_split` /
  `set_block_label`. M1 verifies that from a plugin, for the
  panes the widget opens on demand (`workspace.open`). The session layout itself
  belongs to the opener (§2.4).
- **Standing agents**: the Rex orchestrator owns their lifecycle (their
  decision 2). The workspace reads `agents.roster` (today the `widgets.json`
  `agents` section plus `.agents/sessions.json`, read directly). It
  starts and stops through `rex.block(orch):call("start", {role})`, or
  `scripts/agents-open.sh --start <role>` when no orchestrator block is open.
- **Act on the selected block** (their §5.4, adopted):
  - <kbd>c</kbd> code;
  - <kbd>t</kbd> its tests;
  - <kbd>l</kbd> logs;
  - <kbd>a</kbd> the agent session working on it;
  - <kbd>o</kbd> open in the web editor;
  - <kbd>e</kbd> edit a field;
  - <kbd>u</kbd> undo the widget's own last step.
  Until `open.resolve` exists, the widget builds these intents locally: Go
  `config.file` plus the line, `blockwire test -block X`, and composelogs.
- **The methods are stable from day one**, because a block keeps the method
  names it was created with:
  - `get`, `select {block}`, `place {route?, block?}`, `open {target, what}`;
  - `start_agent {role}`, `stop_agent {role}`;
  - `refresh`;
  - `mark_reviewed {block}`, `set_review_status {block, status, comment?}`.
  **Events**: `changed {rev}`, `selected {route, block}`, `diagnostics
  {count}`, `opened {intent, block_id}`, and `review_changed {pending}`.
- **Where it differs from headless-ui's §5.4**: their MVP leaves out review
  mode and the box graph. Per the user, **review is required**, so it stays in
  M3 here. The box graph stays S in M1/M2 as a simple vertical layout, and
  becomes `scene`-ranked once P2 ships. The flavor stays
  `com.agentwidgets.blockwire.workspace` (this repo's naming), not
  `com.blockwire.workspace`. A `bw.lua` protocol library lives in blockwire,
  and this widget vendors it.

## 5. Project info panes

- **Docker logs**: `bw:logs`, a `com.agentwidgets.composelogs.composelogs`
  block split below the canvas (30%), with options `{ dir = <repo root>, title
  = "logs" }`. It's declared in `requires`. Its `error_logged` event becomes a
  red `logs ⚠ N` badge in the canvas header, and Watcher/ops subscribes to the
  same event. If the repo has no compose project, the pane shows
  composelogs' own empty state, which is fine. Where it opens is its child's
  placement: a split below the canvas, or its own tab if planner's opener
  supports a tab placement for children (D6). To have no logs pane, leave out
  the child.
- **Later candidates**, each its own pane or tab and off by default:
  - **Tests**: a project-wide block test runner (`POST /api/tests`) plus e2e
    and conformance output.
  - **Build**: `POST /api/build` and `validate` output with jump-to-block.
  - **Git**: the autocommit history (`GET /api/history`), unreviewed commits,
    and the branch.
  - **Dev API**: traces (`/api/dev/traces`) as a live request log.
  - **Agent sessions**: the `.agents/` reports feed.
  - **Search index status** (`/api/search/status`).

## 6. Editing

The MVP edits only through the server, so undo and redo, Git autocommit, the
review baseline and an open web tab all stay consistent:

| Edit | How | Undo |
| --- | --- | --- |
| Rename, description, tags | MCP `update_block` (`name`, `description`, `tags`) | MCP `undo` / `redo` |
| A config field (scalar) | MCP `update_block` with the patched `config` (or `patch_project` with a `test` guard) | `undo` |
| Disable or enable | MCP `set_disabled` | `undo` |
| Mark reviewed, a status, a comment | MCP `set_review_status` and `reply_review_comment` (or `POST /api/review/notes {id, hash, status}`); `mark_reviewed` once the work queue merges | Set the status again |
| Approve all, commit reviewed | `POST /api/review/approve-all`, then `PUT /api/project?message=…` (sending `X-Project-Version`) | History restore |
| Run and stop the dev API | MCP `run` / `stop` | n/a |

- **Getting a non-browser client in** (checked in `editorapi/server.go`):
  - the guard refuses a non-loopback `Host`, and an `Origin` that isn't the
    editor's own on writes and streams;
  - **curl sends no Origin, so it passes**;
  - state-changing requests must be `Content-Type: application/json` (or
    carry no Content-Type);
  - `localOnly` routes (`/mcp`, `/api/cc/*`, `/api/review/notes`) need a
    loopback peer, which curl is.
  The transport always sends `Content-Type: application/json` and never an
  `Origin`.
- **An open web tab**: MCP calls run on the **tab's live canvas** when a tab is
  registered, so its own undo stack applies there. With no tab, they edit the
  saved project under the save lock (headless undo, up to 200 steps).
  Either way the edit shows on the web and in Rex at once.
- **Attribution**: MCP edits count as `agent` in the work queue. Edits made
  from Rex should read as `you`. Asked headless-ui/work-queue for an author
  header (`X-Blockwire-Author: rex|you`) on `/mcp`. Until then, see decision D3.
- **Read-only mode** (`/api/mode` → `readOnly`) hides every edit key. 403
  answers show in the status bar.
- Never write `project.json` directly.

## 7. Milestones

| | Scope | Effort | Risks | Proof (tests and screenshots) |
| --- | --- | --- | --- | --- |
| **M1** read-only, live | The plugin, the hub, `transport.lua` (curl, SSE plus HEAD fallback), `model.lua` (the routes, pipeline and tree derivations from project JSON); the canvas panes Routes and Pipeline as text and the Tree; the "editor not reachable" screen with start/retry; the session and pane plan with planner's opener. | 2–3 days | Decoding 520 KB in Lua (measure); whether module state is shared between blocks (verify); the cc/events replay size; layout widths below 80 columns. | `model_test.lua`: routes, pipeline order, tree, and the parsing of fixture projects (copies of the example and my-app). `block_test.lua`: against a **throwaway `blockwire serve`** on a temp copy of a fixture project (never :7070), panes render and update after a `project-changed`. Opening twice creates no new panes. **Verify items:** (a) the SSE reader and the poll loop coexist (§4); (b) **closing a pane stops polling**, because the `close` field is untried: close every pane of a hub, then check that no `curl` child of the plugin remains and the hub's `loads` and poll counter stop growing, and that closing one of two panes keeps the other live. The serve argv substitution has a unit test, including a `{project}` path with spaces and a `;`, which stays one argument. Screenshots: Routes, Pipeline, Tree, editor down, and the start-command confirmation. M1 ships `AGENTS.md`, `README.md`, the SKILL.md row, a `version` in its `plugins.lua` entry, and block tests; only then does it go back into `plugins.lua` (§10). |
| **M2** navigation and sync | Place sync tree ↔ canvas; Enter, Esc and breadcrumb; address bar `g` with completion; `/` search (local plus `/api/search`); mouse click, double click and wheel; Problems view; read-only Inspector drawer; `follow_editor`. | 2 days | Wheel event names; mouse hit-testing after resize; `navigate` with no tab open. | Block tests: tree Enter → the canvas shows the block; a mouse event (sent as an SGR sequence through `input`, which is verified to work) selects a row; search hits; Problems jump. Screenshots: synced selection, Inspector, search, Problems. |
| **M3** review flow and edits | The Work queue / review mode end to end (queue, diff, mark reviewed, needs changes, comment, skip, revert, approve all, commit); Inspector edits (rename, description, tags, scalar config, disable); undo and redo; block tests tab and run. | 3–4 days | Diff fidelity versus the web (ask for a server diff); `feat/work-queue` merge timing; MCP attribution; the commit gate's 409 handling. | Against a **throwaway `blockwire serve`** on a temp copy of an example project (never :7070): edit → the version bumps → the screen updates → `undo` restores; mark reviewed changes `review.json`; commit clears the queue. Screenshots: the queue, a diff, comment entry, commit dialog. |
| **M4** logs and agents | `bw:logs` through composelogs (the `requires` path plus the missing-dependency message); the agent switcher (agent-roles widget or the thin fallback) with role tabs; the editor-agents mirror with send; Run/Stop plus the dev status badge; `bw:server` start flow. | 2–3 days | Contracts with agent-roles and planner `requires`; many Rex tabs (9 roles); the `claude` resume reliability. | Block tests: a missing dependency shows the message; the switcher lists the roles from fixture `.agents/`; Enter focuses the role tab (checked with `rex block list`). Screenshots: the full session layout, the switcher, the logs pane, server start. |

Every milestone follows the repo rules: tests, `README.md`, `AGENTS.md`, a
`skills/rex-widgets/SKILL.md` row, screenshots, and `scripts/test.sh` green.

## 8. Requirements sent to headless-ui (summary; all adopted in their §5.5)

1. One resumable SSE stream (Last-Event-ID), with no unbounded replay, and one
   JSON object per `data:` line.
2. Server view models: route rows, a pipeline with layered ranks, lazy outline
   nodes, Inspector fields with their editability, and review items with a
   server-side diff.
3. Shared **place** as a resource that every client can read and set
   (bidirectional follow).
4. Edits as intents with undo ids, and an author header.
5. Non-browser auth: keep "loopback, no Origin" working, or put a token file
   next to the project.

## 9. Decisions (made by nixstart-pm on December 23, 2026)

- **D1, agents pane: both.** Role tabs, each a real `claude` run by
  agent-roles' orchestrator, plus a read-only mirror of the web sidebar's
  agents (M4).
- **D2, follow: off by default**, toggled with <kbd>shift+f</kbd>
  (`options.follow_editor`), in M2.
- **D3, attribution: editing from Rex waits** for the editor's author header
  (`X-Blockwire-Author`). Until blockwire ships it, the M3 edits are out of
  scope: Inspector edits, mark reviewed and review statuses. M1 and M2 are
  read-only anyway. `mark_reviewed` and `set_review_status` exist and fail
  with that reason.
- **D4, start server: only on <kbd>s</kbd>**, after the command is shown.
  Never automatically.
- **D5, merge order: `feat/work-queue` merges before M3**, with
  `/api/review` as the fallback.
- **D6, logs: a split below the canvas.**
- Codex and Gemini are out of scope entirely (a user decision). Plan and test
  with Claude only.

## 10. M1 spike results (December 23, 2026)

A thin read-only prototype is in `widgets/blockwire/`. It has
`com.agentwidgets.blockwire.workspace` (the canvas) and
`com.agentwidgets.blockwire.tree`, polling `127.0.0.1:7070` with HEAD and
never writing. Model tests pass (`scripts/test.sh blockwire`). Screenshots:
`widgets/blockwire/screenshots/{routes,pipeline,tree,synced,editor-down}.png`.

Verified:
- **Panes share module state.** Two blocks of one plugin share one hub: both
  report `loads: 1`, and Enter in the tree moved the canvas to that step. The
  hub design in §3 works, with no hidden controller block.
- **Decoding is cheap.** my-app's 511 KB `project.json` decodes in 9–113 ms
  (82 ms typical with the screenshot server busy) and indexes in under 10 ms.
  A full refetch on each version change is fine for M1. headless-ui's view
  models remain the long-term answer.
- **A three-pane session works.** A session named `my-app` with labelled
  `bw:canvas`, `bw:tree` and `bw:agents` splits was built through `rex block
  new --split --label`. `rex session new` also creates a default shell pane,
  and the opener should reuse it (relabel it to `bw:agents`) instead of
  leaving it.
- **Only one sleep loop.** A second `rex.after` loop started while another is
  in `rex.sleep` never ran, so the second hub stayed "connecting". The fix is
  one plugin-wide poll loop that serves every hub. Recorded in
  `docs/lua-block-api.md`.
- **Mouse**: `on.mouse` handlers are wired (see §3, Interaction).

Not in the spike: the SSE push channel (polling only), the agents pane, the
Inspector, review, the start-server key, and labels-based idempotency.

**The spike isn't registered in `plugins.lua`** (removed after the design
review). Every Claude session in Rex is briefed from the registered widgets'
descriptions, and a prototype without AGENTS.md or block tests shouldn't be
advertised. To try it, add `{ name = "com.agentwidgets.blockwire", module =
"widgets.blockwire.blockwire" }` to the `widgets` table in a local checkout
(keeping every other line). `scripts/screenshots.sh blockwire` needs that
line, and `scripts/test.sh blockwire` (model tests) doesn't. M1 adds the
entry back, with `version`, once its AGENTS.md and block tests exist.

## 11. M1 results (December 23, 2026)

Built on `feat/blockwire-m1`, against the contract in §1. planner's
`feat/widgets-layout` (which implements `children` and `requires`) isn't
merged yet, so the layout entry is untested end to end, and main gets merged
in when it lands. The plugin is registered again in `plugins.lua` with
`version = "1.0.0"`, now that it has AGENTS.md, README.md, the SKILL.md
section and block tests (§10).

Scope delivered:
- `com.agentwidgets.blockwire.workspace`: Routes, then a route's pipeline as
  boxes.
- `com.agentwidgets.blockwire.tree`.
- One shared hub per editor URL (place, decoded project, views cached per
  version so `draw` stays cheap).
- The live stream (`/api/cc/events`) with the HEAD fallback, run by one
  plugin-wide loop.
- The editor-down screen with <kbd>s</kbd> (shows the quoted argv and its
  folder; <kbd>enter</kbd> runs it in a `bw:server` tab, <kbd>esc</kbd>
  cancels) and <kbd>r</kbd>.
- The stable method set and events from §4.1. The later ones fail with the
  milestone or reason.

The reviewer's two M1 nits:
- **Global keys are inert while the editor is down or still connecting.**
  Only the down screen's keys (<kbd>s</kbd>, <kbd>r</kbd>, and
  <kbd>enter</kbd>/<kbd>esc</kbd> in the confirmation) do anything. There's a
  block test for this.
- **Refresh is <kbd>ctrl+r</kbd>**; <kbd>r</kbd> is retry on the down screen
  only.

Verify items, all checked by `widgets/blockwire/tests/block_test.lua`
against a throwaway `blockwire serve` (`-no-dev -meili off`, a free port, a
temp copy of `tests/fixtures/hello.json`; never :7070):
- **The SSE reader and the sleeping poll loop coexist.** An MCP
  `update_block` on the throwaway editor shows on the canvas in under 1 s, and
  the hub's push counter proves it came over the stream. `rex.exec.start`
  stdout callbacks fire while the loop is in `rex.sleep`, so no fallback was
  needed.
- **Closing panes stops polling.** Closing one of two panes keeps the other
  live (a second edit still arrives). Closing the last one empties the hub:
  the stream process is killed (no `curl …/api/cc/events` left), and its
  poll counter stays the same for 2.5 s. An observer pane on another editor
  URL reads the plugin's stats.
- **The serve argv**: unit tests cover substitution per element in one pass,
  so a `{addr}` inside the project path isn't expanded and `%` stays as is.
  They also cover a path with spaces and `;` staying one argument, and the
  refusal of anything that isn't a list of strings. The block test checks
  the on-screen confirmation and a real start.

Tests: `BLOCKWIRE=/path/to/blockwire scripts/test.sh blockwire` gives 15
block tests and 13 model tests. Without a blockwire binary, the 8 live tests
are skipped with a message. Screenshots in `widgets/blockwire/screenshots/`:
`routes`, `pipeline`, `tree`, `synced`, `editor-down` and `start-confirm`.

Found while building it (recorded in `docs/lua-block-api.md`):
- A plugin labels a pane it opens with `rex.layout.block{ …, label = "bw:server" }`.
  Setting `.label` on the returned layout afterwards is ignored.
- A substitution bug: replacing `{project}` then `{addr}` in turn expanded an
  `{addr}` that came in with the project path. It's fixed by a single-pass
  `gsub`.

Not in M1 (M2 and later): `/` filter and search, the address bar, the
Inspector, Problems, mouse, `follow_editor`, the act-on-block keys, review,
logs and agents.
