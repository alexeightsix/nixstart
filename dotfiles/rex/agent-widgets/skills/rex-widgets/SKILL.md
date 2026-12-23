---
name: rex-widgets
description: Show the user live widgets in Rex panes, such as a checklist of the steps you are working through, and update them as you go. Use when you run inside Rex (REX_BLOCK is set) and a task has several steps the user would like to watch, or the user asks for a checklist, todo list, or plan in a pane. Covers creating a widget with `rex block new`, changing it with `rex block call`, and reading what the user changed.
---

# Rex widgets

Widgets are Rex blocks written in Lua from nixstart's `dotfiles/rex/agent-widgets`. A widget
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
`widgets/checklist/AGENTS.md` in nixstart's `dotfiles/rex/agent-widgets`.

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
