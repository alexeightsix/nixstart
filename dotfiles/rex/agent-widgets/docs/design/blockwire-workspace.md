# Design: the blockwire workspace widget

Status: **plan** (December 23, 2026). Branch `feat/blockwire-workspace`. The layout entry and `requires` are decided (§1, §2.4). M1 waits for the user's answers to D1–D6 (§9) and a design review.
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

```json
{ "version": 1,
  "widgets": [
    { "flavor": "com.agentwidgets.blockwire.workspace",
      "project": "project.json",
      "editor": "http://127.0.0.1:7070",
      "session": "my-app",
      "serve": ["blockwire", "serve", "-project", "{project}", "-addr", "{addr}"],
      "panes": { "agents": true, "logs": true, "tests": false },
      "follow_editor": false,
      "requires": {
        "com.agentwidgets.composelogs.composelogs": "^1",
        "com.agentwidgets.agentroles.switcher": "^1"
      },
      "children": [
        { "flavor": "com.agentwidgets.blockwire.workspace", "label": "bw:canvas" },
        { "flavor": "com.agentwidgets.blockwire.tree", "label": "bw:tree", "split": "right", "ratio": 22, "anchor": "bw:canvas" },
        { "flavor": "com.agentwidgets.agentroles.switcher", "label": "bw:agents", "split": "left", "ratio": 24, "anchor": "bw:canvas" },
        { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "bw:logs", "split": "below", "ratio": 30, "anchor": "bw:canvas", "options": { "title": "logs" } }
      ] }
  ] }
```

| Field | Default | Meaning |
| --- | --- | --- |
| `flavor` | (required) | Makes this entry a **layout entry**: it opens a session of panes, not one pane beside `$REX_BLOCK`. |
| `project` | `project.json` | Relative to `widgets.json`. The widget reads it only to name things and to check that it's the project the editor serves. Every read and write goes through the editor. |
| `editor` | `http://127.0.0.1:7070` | Must be loopback (the editor's guard refuses anything else). |
| `session` | see §2 | The Rex session name. |
| `serve` | `["blockwire","serve","-project","{project}","-addr","{addr}"]` | The command behind the "start it" key. A repo that runs blockwire through a flake writes `["nix","develop","-c","blockwire","serve",…]`. |
| `panes` | `{agents:true, logs:true, tests:false}` | Which optional panes to open. The three core panes always open. |
| `follow_editor` | `false` | When true, moving in the Rex tree also moves an open web tab (`navigate`). See decision D2. |
| `requires` | as above | **Decided** (nixstart-pm, December 23, 2026): per entry, `{"flavor": "semver range"}` with `^`, `~` or an exact version. The planner opener resolves the dependencies, checks that they're installed, and opens each required widget once, as one of the `children`. |
| `children` | as above | **Decided**: the panes of a layout entry, `[{flavor, label, split, ratio, anchor, options}]`. `anchor` is the label of the pane to split, and the first child opens as the session's first window. planner's opener implements this generically on branch `feat/widgets-layout`. |

**When a required widget is missing**, or its version doesn't match: the opener
skips that pane and reports it, and the workspace still opens. In the slot, the
canvas status bar shows `logs: composelogs ^1 not installed` or `agents:
agentroles switcher not installed`, with the install hint. A missing
dependency never fails the whole entry. The core panes need nothing beyond
this plugin.

## 2. Startup and idempotency

1. **The session name**: `session` if given, otherwise the repo's GitHub name,
   which is the last path segment of `git remote get-url origin` with `.git`
   stripped (both `git@github.com:o/name.git` and `https://…/o/name` work).
   With no remote it's the basename of the folder that holds `widgets.json`.
   my-app has no remote, so it gets `my-app`.
2. **Reuse**: if a session with that name exists, the opener works inside it.
   Otherwise it creates the session (`rex session new NAME`). Opening twice
   never creates a second session.
3. **Only missing panes**: panes are found by **label** inside that session:
   `bw:canvas`, `bw:tree`, `bw:agents`, `bw:logs` and `bw:server`. The opener
   lists the blocks (`rex block list -s NAME --json`) and creates only the
   labels that are missing, anchored on the panes that exist:
   - `bw:canvas` first, as the session's first window.
   - `bw:tree`, split right of the canvas at 22%.
   - `bw:agents`, split left of the canvas at 24%.
   - `bw:logs`, split below the canvas at 30%.
   A pane the user closed comes back on the next open. A pane the user moved
   stays where it is, because only its label matters.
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
     session that runs the `serve` command in a shell block. The pane then
     polls health every second and loads when the editor is up. `blockwire
     serve` is the headless mode: its `/mcp` edits the saved project when no
     browser tab is open.
   - <kbd>r</kbd> retry.
   The opener never starts the server on its own (decision D4).
6. **The wrong project**: if `GET /api/project` returns a `name` that isn't
   the project's, the status bar warns `editor serves "x", not my-app` and
   editing turns off.

## 3. The panes, feature by feature

Legend: **K** keep, **S** simplify, **O** omit for the MVP, **L** later.

### Plugin shape

There is one plugin, `com.agentwidgets.blockwire`, with three block types:
`blockwire.canvas` (the middle, also the `workspace` flavor named in
`widgets.json`), `blockwire.tree` (right) and `blockwire.agents` (left, used
only if the agent-roles switcher isn't installed). All blocks of a plugin run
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
  widget, and this plugin's `blockwire.agents` stays a thin fallback. Contract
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
the body has one of these modes:

| Web | Terminal | |
| --- | --- | --- |
| Breadcrumb and URL bar | The top line shows `my-app › GET /api/mixes › ListMixes`. <kbd>g</kbd> opens an address prompt with completion from `/api/nav/complete`, and Enter resolves it with `/api/nav/resolve`. | K |
| Save state, problem count, review count, Run state | Right-aligned badges: `● saved`, `⚠ 3`, `Review 5`, `▶ dev :8088`. | K |
| **Routes** list | The default mode: rows show method, path and description, grouped by workspace, with a problem count. Type to filter. ↑↓ and Enter. | K |
| **Pipeline** canvas | A route as a **vertical box graph** in data-flow order: request, then the steps, then the response. Each block is a 3-line box (kind badge, name, a one-line description, the in/out port names). Wires are drawn as `│ ├─ └─▶`, and a branch fans out into side-by-side columns, up to 3 wide, collapsing beyond that. A gate or condition is a label on the edge. ↑↓ moves between blocks, ←→ moves between branches, and Enter opens the Inspector. Nested containers show indented, with <kbd>→</kbd> to open them. Problems color the box border. | S |
| All blocks, workspaces | A list by workspace and kind (no free 2D layout). | S |
| Minimap | Omitted. The header shows `step 4/11 · route 12/59` instead. | O |
| Focus mode, collapse, LOD | Collapse is K: <kbd>z</kbd> folds a container. The others don't apply in a terminal. | O |
| **Inspector** drawer | <kbd>Enter</kbd> or <kbd>i</kbd> opens a right-hand drawer (`cut_right` 45%) showing name, description, tags, kind, inputs and outputs with types and validation, config fields, timeout, problems, and a **Tests** tab. SQL and Go show in a scrollable `text_view`. | K (read in M1, edit in M3) |
| **Problems** dialog | <kbd>p</kbd> lists diagnostics, and Enter jumps to the block. | K |
| **Review / Work queue** | <kbd>shift+r</kbd> or <kbd>q</kbd>. See below. | **K (required)** |
| Block tests | The Inspector's Tests tab lists cases and their last result. <kbd>t</kbd> runs them (`POST /api/blocks/test`, NDJSON streamed through `curl -N`). | K (M3) |
| Dev panel, Run/Stop, traces, debugger | <kbd>R</kbd> runs and stops (MCP `run`/`stop`). Traces are a list. Debugging is O. | S (M4) |
| Types dialog, Project settings, Docs, page builder, custom block UIs | Omitted. A one-line note says "open in web editor (o)". <kbd>o</kbd> opens the browser at the current place (`#/` deep link). | O |

**The review flow** is required, because the user asked for parity with the
web editor:
- **The queue**: a list grouped by route in pipeline order. Each item shows
  its status (pending / reviewed / needs changes / skipped), its change type
  (Added / Edited / Deleted / Moved / Rewired), who changed it (Agent / You)
  and when, and its comment count. The header shows "3 of 12 · 9 pending".
  The filter chips become <kbd>f</kbd>, which cycles All / Pending / per type.
- **The item**: a before/after **diff** of name, description, config (SQL and
  Go as a unified line diff, colored green and red), ports, wires in and out,
  timeout, tags and test cases, plus the comment thread. The canvas focuses
  the block in its pipeline.
- **Actions**:
  - <kbd>r</kbd> mark reviewed, then go to the next item;
  - <kbd>c</kbd> comment (`self:input`);
  - <kbd>n</kbd> needs changes, with a comment, which hands the item back to
    the agents;
  - <kbd>s</kbd> skip;
  - <kbd>j</kbd>/<kbd>k</kbd> next and previous;
  - <kbd>u</kbd> revert this change, after a confirmation;
  - <kbd>A</kbd> approve all;
  - <kbd>C</kbd> commit reviewed, with a message prompt.
  The commit is enabled only when nothing is Pending or Needs changes,
  otherwise it says what's left.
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
| ↑↓ ←→, a letter jumps, Space opens the Inspector, 0/D disables, Delete deletes, Shift+F10 opens the menu | ↑↓ ←→ and letter jumps are K. Space opens the Inspector in the canvas pane, K. Disable and delete are M3, with a confirmation. The menu is O. | K/S |
| Search filters as you type, keeps matching branches open | <kbd>/</kbd> opens a prompt. The local filter runs over name, path, kind and description. Below it, server hits from `GET /api/search?q=` (fields, code at `file:line`) go to the place they resolve to. | K |
| Follows you (lights up the current route or block) | Follows the hub place, so it lights up what the canvas or a web tab shows. | K |
| Tags filter and Group by | <kbd>T</kbd> cycles a tag filter. Group by is O. | S |
| Blocks and Library tabs (palette, drag to add) | Omitted, because adding blocks is an agent's job here. | O |
| Queue tab | Lives in the canvas pane's review mode. The tree shows a `Review 5` row at the top that jumps to it. | S |
| Minimap | The tree's bottom 6 rows show a **mini-outline** of the current pipeline (step names with the cursor), which stands in for the minimap's "where am I". | S |

### Interaction

- **Keyboard first.** Each pane has its own keys (above). The hint bar on the
  bottom line comes from `frame:hints`. <kbd>tab</kbd> moves Rex focus to the
  next bw pane.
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
  composelogs' own empty state, which is fine. If the user prefers, a tab
  instead of a split is `"panes": {"logs": "tab"}`.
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
| **M1** read-only, live | The plugin, the hub, `transport.lua` (curl, SSE plus HEAD fallback), `model.lua` (the routes, pipeline and tree derivations from project JSON); the canvas panes Routes and Pipeline as text and the Tree; the "editor not reachable" screen with start/retry; the session and pane plan with planner's opener. | 2–3 days | Decoding 520 KB in Lua (measure); whether module state is shared between blocks (verify); the cc/events replay size; layout widths below 80 columns. | `model_test.lua`: routes, pipeline order, tree, and the parsing of fixture projects (copies of the example and my-app). `block_test.lua`: against a **throwaway `blockwire serve`** on a temp copy of a fixture project (never :7070), panes render and update after a `project-changed`. Opening twice creates no new panes. Screenshots: Routes, Pipeline, Tree, editor down. |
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

## 9. Open decisions for the user

- **D1, agents pane**: build on agent-roles' switcher with one real `claude`
  per role tab (proposed), *and* mirror the web sidebar's agents read-only, or
  only one of the two?
- **D2, follow**: should moving in Rex move an open web editor tab
  (`follow_editor`)? Proposed: off by default, on with <kbd>F</kbd>.
- **D3, attribution**: until the author header exists, should edits made in
  Rex show as "agent" in the Work queue, or should Rex editing wait for the
  header?
- **D4, start server**: should a missing editor start automatically, or only
  on the <kbd>s</kbd> key (proposed)?
- **D5, merge order**: should `feat/work-queue` merge before M3? The review
  flow targets its API, with today's `/api/review` as the fallback.
- **D6, logs placement**: a split below the canvas (proposed) or its own tab?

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
