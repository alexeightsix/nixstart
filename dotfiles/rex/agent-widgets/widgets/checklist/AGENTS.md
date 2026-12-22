# Checklist widget: agent guide

A checklist block shows the user a live list of items with checkboxes, a
status per item, and a progress bar. You create it with the `rex` CLI, then add, check, and edit items
by calling its methods. The user sees every change at once and can check items
off with the keyboard.

Use it for a project or task checklist: the steps of a task you are working
through, a release or review checklist, or things the user needs to do. Give
items statuses as they change (`doing` while you work on one, `blocked` when
it waits on something) so the user sees where everything stands.

- **Flavor:** `com.agentwidgets.checklist.checklist`
- **Needs:** a Rex server 1.1.0-preview.2 or newer, with this repo's plugins
  loaded. `rex block types | grep checklist` shows whether it is available.

## Create one beside your pane

```sh
cl=$(rex block new com.agentwidgets.checklist.checklist \
  '{"title":"Fix login redirect","items":["Reproduce","Write a failing test","Fix","Run tests"]}' \
  -b "$REX_BLOCK" --split right --ratio 35 --focus=false --label plan)
echo "$cl"   # block:01a2...
```

- **Save the block ID.** Every later call needs it as `-b "$cl"`.
- **Pass `-b "$REX_BLOCK"` to place it beside you.** Use `--split below` for a
  wide, short list.
- **Pass `--focus=false`** so the user's typing stays where it was.
- **`--label` lets you find it again**, for example `-b plan` in later calls.
  Labels may be shared by several blocks, so prefer the ID.

Options, all optional:

| Option | Type | Meaning |
| --- | --- | --- |
| `title` | string | Shown at the top. Defaults to `Checklist`. |
| `items` | array | Strings, or `{"text": "...", "status": "doing"}` objects (`"done": true` also works). |
| `statuses` | array | The status names, in order. Defaults to `["todo","doing","blocked","done"]`. |

## Statuses

Every item has one status from the checklist's set. The **first** status is the
open one: new and unchecked items get it. `done` is the done status if the set
has it, otherwise the **last** one is. `check` sets the done status and
`uncheck` the open one, and the progress bar, `done` counts and `completed`
event follow the done status.

```sh
rex block call -b "$cl" set_status '{"text":"Fix","status":"doing"}'
rex block call -b "$cl" set_status '{"text":"Deploy","status":"blocked"}'
rex block call -b "$cl" set_statuses '{"statuses":["x","y","z"]}'   # your own set
```

An unknown status is an error that lists the valid ones. `set_statuses` gives
items whose status is no longer in the set the first status.

## Change it with methods

Always pass `-b`. Without it, `rex block call` targets `$REX_BLOCK`, which is
your own terminal.

```sh
rex block call -b "$cl" add '{"text":"Open a pull request"}'
rex block call -b "$cl" check '{"text":"Reproduce"}'
rex block call -b "$cl" get
```

Name an item with **one** of:

- `id`: stable for the item's lifetime. `add` and `get` return it.
- `index`: its 1-based position now. It shifts when items move or are removed.
- `text`: the exact text, or a unique case-insensitive prefix, such as
  `"write a"`. Ambiguous or unknown text is an error.

| Method | Args | Returns |
| --- | --- | --- |
| `get` | | `{title, done, total, statuses, counts: {status: n}, filter, items: [{id, index, text, status, done}]}` |
| `add` | `text` (+ `status`), or `items: [...]`; optional `index` to insert at | the new items, with ids |
| `check` / `uncheck` / `toggle` | `id` \| `index` \| `text` | the item |
| `set_status` | item ref + `status` | the item |
| `set_statuses` | `statuses: [...]` (at least two, in order) | `{statuses}` |
| `set_filter` | `status`, or `"all"` / omitted for every item | `{filter}` |
| `edit` | item ref + `new_text` | the item |
| `remove` | item ref | the removed item |
| `move` | item ref + `to` (1-based) | `{id, index}` |
| `set_title` | `title` | `{title}` |
| `set_items` | `items: [...]` (replaces all; ids restart at 1; statuses kept) | same as `get` |
| `clear_done` | optional `all: true` | `{removed}` |

A failed call exits non-zero, and its message says why, such as
`no item matches "deploy"`.

`rex block inspect "$cl" --json` lists the methods with their JSON schemas, so
the block always describes itself.

## Watch for the user's changes

The user can toggle, add, edit, reorder, delete items, change their status and
filter the view, so call `get` before you rely on what the list holds. The
filter only changes what the user sees; methods always see every item, and
`index` is always the position in the full list. Leave the filter to the user
unless they ask you to set it. To react as it happens, follow its events:

```sh
rex events --json | jq -c --arg b "$cl" \
  'select(.payload.event.type == "block_event" and .payload.event.payload.block_id == $b)
   | .payload.event.payload | {name, payload}'
```

| Event | Payload | When |
| --- | --- | --- |
| `changed` | `{done, total}` | after any change, by you or the user |
| `completed` | `{total}` | when the last open item is checked |

In a Lua script (`rex do`), wait for completion with:

```lua
local ev = rex.wait("com.agentwidgets.checklist.completed", { block_id = cl }, 3600)
```

## Good habits

- **Check items as you finish them**, not all at the end. The list exists so
  the user can see progress.
- **Keep item text short.** Each item is one line, and long text is cut at the
  pane's edge.
- **Reuse your checklist.** Before making another, look for one you made
  earlier: `rex block ls --json | jq -r '.blocks[] | select(.flavor ==
  "com.agentwidgets.checklist.checklist") | "\(.block_id) \(.label)"'`.
- **Close it when it no longer helps**, with `rex block close "$cl"`. Leave it
  open if the user may still want it.
- **State survives restarts.** The block keeps its items when Rex restarts or
  the plugin reloads.
