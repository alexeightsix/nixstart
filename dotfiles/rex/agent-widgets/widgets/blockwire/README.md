# blockwire workspace (M1 spike)

A read-only prototype of the blockwire workspace. It mirrors a running
blockwire editor (`blockwire serve`) in Rex panes. The design and the
milestones are in [docs/design/blockwire-workspace.md](../../docs/design/blockwire-workspace.md).
This spike isn't the finished widget: it has no AGENTS.md yet, no edits, no
SSE and no agents pane.

It isn't registered in `plugins.lua`, so Rex sessions aren't briefed about it.
To try it, add `{ name = "com.agentwidgets.blockwire", module =
"widgets.blockwire.blockwire" }` to the `widgets` table locally (see §10 of the
design doc).

| Flavor | Pane |
| --- | --- |
| `com.agentwidgets.blockwire.workspace` | The canvas: Routes, then Enter shows the route's pipeline as boxes |
| `com.agentwidgets.blockwire.tree` | The tree: routes by path, the open route's steps, and Shared. Enter moves the canvas there |

Options: `editor` (default `http://127.0.0.1:7070`) and `poll` (seconds,
default 1).

![Routes](screenshots/routes.png)
![Pipeline following the tree](screenshots/synced.png)
![Tree](screenshots/tree.png)
![Editor down](screenshots/editor-down.png)
