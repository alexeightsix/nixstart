# blockwire workspace widget: agent guide

The blockwire workspace mirrors a running blockwire editor (`blockwire serve`)
in Rex panes, read-only and live:

- the **workspace** pane (label `bw:canvas`) lists the project's routes and
  schedules, and shows a route's pipeline as boxes in data-flow order;
- the **tree** pane (label `bw:tree`) shows the project as a tree.

Both follow one shared place, the route and block. Use it when the user
works on a blockwire app from the terminal: they watch the project change as
you edit it through the editor's MCP (`/mcp`), and you move their view to the
block you're talking about with `place` or `select`.

It is **read-only** (M1). It never writes to the editor or to
`project.json`. Edit through the editor's MCP tools as usual; the panes update
within a second.

- **Flavors:** `com.agentwidgets.blockwire.workspace` and
  `com.agentwidgets.blockwire.tree` (plugin `com.agentwidgets.blockwire`,
  version 1.0.2).
- **Needs:**
  - a Rex server 1.1.0-preview.2 or newer with this repo's plugins;
  - `curl`, found by absolute path (`scripts/lib/find_program.lua`): on the
    Rex server's PATH, or in `/run/current-system/sw/bin`,
    `/etc/profiles/per-user/$USER/bin`, `~/.nix-profile/bin`, `/usr/local/bin`,
    `/usr/bin`, `/bin` or `~/.local/bin` (a Rex systemd user service's PATH has
    no curl). `get` gives its path as `curl`. Without it
    the pane says so instead of "editor down";
  - a blockwire editor on a loopback address.
  `rex block types | grep blockwire` shows whether the widget is available.
- **Design and milestones:** `docs/design/blockwire-workspace.md`.

## Open it

Prefer `widgets.json`. A workspace is a layout entry (§1 of the design doc),
which planner's opener turns into a session with the panes. Look before you
open another:

```sh
rex block ls --json | jq -r '.blocks[] | select(.flavor|startswith("com.agentwidgets.blockwire.")) | "\(.label) \(.block_id)"'
```

To open the two panes yourself, beside your own:

```sh
bw=$(rex block new com.agentwidgets.blockwire.workspace \
  "{\"project\":\"$PWD/project.json\",\"editor\":\"http://127.0.0.1:7070\"}" \
  -b "$REX_BLOCK" --split right --ratio 60 --focus=false --label bw:canvas)
tree=$(rex block new com.agentwidgets.blockwire.tree '{"editor":"http://127.0.0.1:7070"}' \
  -b "$bw" --split right --ratio 35 --focus=false --label bw:tree)
```

Workspace options:

| Option | Type | Default | Meaning |
| --- | --- | --- | --- |
| `editor` | string | `http://127.0.0.1:7070` | The editor's URL. Only a loopback `http` URL is accepted (127.0.0.1, localhost, [::1]); anything else is shown as an error and never polled |
| `project` | string | none | The project file's absolute path. Used only by "start it" on the editor-down screen. `widgets.json` sets it from the child's `file` |
| `serve` | array | `["blockwire","serve","-project","{project}","-addr","{addr}"]` | The argv that "start it" runs in a new tab, as a list (never a shell string). The tab runs it through the user's login shell (`$SHELL -lc`, each argument single-quoted), so their PATH finds `blockwire` and `node`, not the Rex service's bare one. `{project}` and `{addr}` are replaced inside each argument |
| `follow_editor` | boolean | `false` | Reserved for M2 (moving the web editor along) |
| `poll` | number | `1` | Seconds between version checks while the live stream is down |
| `title` | string | none | Reserved |

The tree takes `editor` and `poll`. Panes with the same `editor` share one
connection and one place.

## Methods (workspace pane)

| Method | Args | Returns |
| --- | --- | --- |
| `get` | none | `{status, editor, version, project, streaming, reason?, curl, place {route, block}, mode, routes, loads, polls, timing, confirm?, plugin}` |
| `place` | `route?`, `block?` | With no args, the shared place. With args, it moves every pane there and returns `{route, block}` |
| `select` | `block` | Moves to a block: its route is found for you. Returns `{route, block}` |
| `refresh` | none | Refetches now. Returns `{status}` |
| `open`, `start_agent`, `stop_agent` | | Declared now, so blocks keep them; they fail with "arrives in M2" or "arrives in M4" until then |
| `mark_reviewed`, `set_review_status` | | Fail until the editor has an author header (decision D3) |

`status` is `live`, `down`, `connecting`, `invalid`, or an error message.
`streaming` is true while the push channel (`/api/cc/events`) is connected.
Without it, the pane polls.

The tree pane has `get`, which returns `{status, row, row_id, place, loads}`.

```sh
rex block call -b "$bw" select '{"block":"query2"}'      # show query2 in its route's pipeline
rex block call -b "$bw" place '{"route":"route1"}'       # go to a route
rex block call -b "$bw" get | jq '{status, place, streaming}'
```

Block IDs are the editor's block ids (`get_block`, `get_project` in MCP).
Errors are plain messages, for example `no route or schedule contains block "x"`.

## Events (workspace pane)

- `changed {version, first}`: the project changed (or loaded, with `first`).
- `selected {route, block}`: the place moved.
- `opened {intent, block_id}`: the widget opened a pane, for example
  `intent = "server"`.
- `diagnostics {count}` and `review_changed {pending}`: declared for later
  milestones, not sent yet.

```sh
rex events --json | jq -c --arg b "$bw" \
  'select(.payload.event.type == "block_event" and .payload.event.payload.block_id == $b)
   | .payload.event.payload | {name, payload}'
```

```lua
-- rex do: wait until your MCP edit has reached the panes
local ev = rex.wait("com.agentwidgets.blockwire.changed", { block_id = BW }, 10)
```

## Good habits

- **Point, don't describe.** When you talk about a block, `select` it, so
  the user's canvas shows it.
- **Edit through the editor's MCP, never `project.json`.** The panes pick
  the change up within a second.
- **Never start the editor for the user from here.** If `get` says `down`,
  tell them. The pane has <kbd>s</kbd> to start it, which shows the command
  and needs Enter.
- **Don't open a second workspace for the same editor** in the same session.
  Check `rex block ls` first.
- Always pass `-b BLOCK` to `rex block call`.
