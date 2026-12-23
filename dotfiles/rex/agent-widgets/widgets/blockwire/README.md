# blockwire workspace

A blockwire project in Rex panes, read-only and live. It mirrors a running
blockwire editor (`blockwire serve`) the way the web editor lays it out:

- the **workspace** pane in the middle shows the routes, then a route's
  pipeline as boxes;
- the **tree** pane on the right shows the whole project.

Selecting in one moves the other. Edits made in the web editor or by an
agent show up within a second.

This is milestone **M1** of
[the design](../../docs/design/blockwire-workspace.md). M2 adds navigation,
search, the Inspector and mouse support. M3 adds the review flow. M4 adds
logs and the agent switcher.

![Routes](screenshots/routes.png)
![A pipeline, following the tree](screenshots/synced.png)
![The tree](screenshots/tree.png)

## Open it

From a repo's `widgets.json`, as a layout entry. planner's opener turns this
into a session named after the repo, with the panes it lists:

```json
{ "version": 1,
  "widgets": [
    { "children": [
        { "flavor": "com.agentwidgets.blockwire.workspace", "label": "bw:canvas", "file": "project.json",
          "options": { "editor": "http://127.0.0.1:7070" } },
        { "flavor": "com.agentwidgets.blockwire.tree", "label": "bw:tree",
          "split": "right", "ratio": 22, "anchor": "bw:canvas" } ] } ] }
```

Or by hand:

```sh
rex block new com.agentwidgets.blockwire.workspace '{"project":"/path/to/project.json"}' --label bw:canvas
```

The editor must be on a loopback address (`http://127.0.0.1:PORT`,
`localhost` or `[::1]`). Anything else is refused on screen.

## Keys

Workspace pane:

| Key | Does |
| --- | --- |
| <kbd>↑</kbd> <kbd>↓</kbd> / <kbd>k</kbd> <kbd>j</kbd> | Move through the routes, or through a pipeline's steps |
| <kbd>enter</kbd> | Go into the selected route |
| <kbd>esc</kbd> | Back to the routes |
| <kbd>ctrl+r</kbd> | Fetch the project again now |

Tree pane: <kbd>↑</kbd> <kbd>↓</kbd> / <kbd>k</kbd> <kbd>j</kbd> move,
<kbd>enter</kbd> goes there (the workspace pane follows), and
<kbd>ctrl+r</kbd> fetches again.

When the editor isn't running, both panes say so and every other key does
nothing. In the workspace pane:

| Key | Does |
| --- | --- |
| <kbd>s</kbd> | Start it: shows the exact command (the `serve` option, an argv) and the folder it runs in |
| <kbd>enter</kbd> / <kbd>esc</kbd> | Run it in a new `bw:server` tab / cancel |
| <kbd>r</kbd> | Check again now |

The `bw:server` tab runs the command through your login shell
(`$SHELL -lc`, each argument quoted), so your own PATH finds `blockwire` and
the `node` it needs, as when you type the command yourself.

![Editor down](screenshots/editor-down.png)
![Start the editor?](screenshots/start-confirm.png)

The widget reads the editor with `curl`, which it finds by absolute path: on
the Rex server's PATH, then in the usual bin folders, since a Rex server run
as a systemd service has almost nothing on its PATH. Without curl, the pane
says so in red instead of "editor down", and `get` gives the message as
`reason` (and curl's path, when found, as `curl`).

## How it stays live

All panes for one editor share a single connection. While the editor's event
stream (`/api/cc/events`) is connected, a change arrives as a push and the
panes refetch at once. The header shows `● live`. Without the stream, they
check `X-Project-Version` with a `HEAD` request every second and show
`○ polling`. The widget only reads: it never writes to the editor or to
`project.json`. Closing every pane stops the polling and the stream.

## With agents

Agents move your view with `select {block}` and `place {route}`, and wait for
`changed` after their edits. See [AGENTS.md](AGENTS.md).

## Tests

```sh
BLOCKWIRE=/path/to/blockwire scripts/test.sh blockwire
```

The block tests start a **throwaway** `blockwire serve` on a temporary copy
of `tests/fixtures/hello.json`, on a free port. They never use the editor at
:7070. Without `BLOCKWIRE` (or `blockwire` on PATH) the live tests are
skipped, and the run says so. `scripts/screenshots.sh blockwire` reads the
editor at :7070 (read-only) for realistic screenshots.
