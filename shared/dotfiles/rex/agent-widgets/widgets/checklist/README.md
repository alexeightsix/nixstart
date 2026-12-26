# Checklist

A project or task checklist that lives in a Rex pane. Each item has a status
(`todo`, `doing`, `blocked`, `done` by default, or your own set), and you can
filter the list down to one status. Check items off with the keyboard, or let
an agent build and update the list while it works. Every change shows up
straight away, wherever the block is open.

![A release checklist, three of six items done](screenshots/in-progress.png)

## Open one

```sh
rex block new com.agentwidgets.checklist.checklist '{"title":"Groceries","items":["Oat milk","Eggs"]}'
```

Leave out the options for an empty list titled "Checklist". Add
`"statuses":["x","y","z"]` to use your own statuses instead of the default
four, and give an item one with `{"text":"Eggs","status":"y"}`. By default the new
pane opens to the right of the focused one. `--split below` puts it underneath,
and `--ratio 30` makes it narrower.

## Keys

| Key | Does |
| --- | --- |
| <kbd>j</kbd> / <kbd>↓</kbd>, <kbd>k</kbd> / <kbd>↑</kbd> | Move down / up |
| <kbd>g</kbd>, <kbd>G</kbd> | First item, last item |
| <kbd>Space</kbd>, <kbd>Enter</kbd>, <kbd>x</kbd> | Check or uncheck the selected item |
| <kbd>s</kbd> / <kbd>S</kbd> | Next / previous status for the selected item |
| <kbd>f</kbd> | Filter: all, then each status in turn, then all again |
| <kbd>a</kbd> | Add an item below the selected one |
| <kbd>e</kbd> | Edit the selected item |
| <kbd>d</kbd><kbd>d</kbd>, <kbd>Delete</kbd> | Delete the selected item |
| <kbd>u</kbd>, <kbd>Ctrl</kbd>+<kbd>r</kbd> | Undo, redo: the last 100 changes, also an agent's, until Rex restarts |
| Drag with the mouse | Give an item another priority: the first is number 1 |
| <kbd>J</kbd> / <kbd>K</kbd>, or <kbd>Shift</kbd>+<kbd>↓</kbd> / <kbd>↑</kbd> | Move the selected item down / up |
| <kbd>t</kbd> | Move the selected item to the top |
| Click | Select an item. On its box: check it |
| <kbd>c</kbd> | Clear checked items |

<kbd>a</kbd> and <kbd>e</kbd> ask for the text in a prompt at the bottom of the
pane. Press <kbd>Enter</kbd> to save or <kbd>Esc</kbd> to cancel.

## Statuses and filtering

Every item shows its status in a coloured column. Checking an item sets it to
`done`; unchecking sets it back to the first status. With your own statuses,
`done` counts as done if it is in the set, and otherwise the last one does, so
the progress bar and the `completed` event still work.

A filter bar under the progress bar lists `all` and every status with its count,
such as `[all 6]  todo 2   doing 1   blocked 2   done 1`; the active one is in
brackets. Press <kbd>f</kbd> to step through them and show only one status. Keys act on what is shown, and an item
you add while filtered gets the filtered status.

![Filtered to the blocked items](screenshots/filtered.png)

![Adding "Lemons" to a grocery list](screenshots/add-item.png)

## Working with agents

An agent creates the block and calls its methods, for example
`rex block call -b BLOCK check '{"text":"Eggs"}'`. You can keep using the keys
at the same time: the list belongs to both of you. When the last item is
checked, the header turns green and the block sends a `completed` event that
scripts can wait for.

![An agent's plan for fixing a bug, half done](screenshots/agent-plan.png)

![Every item done](screenshots/all-done.png)

[AGENTS.md](AGENTS.md) is the full guide agents use: every method, how to name
items, and the events.

## Saved with your session

Items with their statuses, the title, the status set, the filter and the
selection are saved with the block. Lists saved before statuses existed get
`todo` or `done` from their checkmarks. They come back
when Rex restarts, and when the plugin reloads after you edit its code.

## Files

| File | What it is |
| --- | --- |
| `checklist.lua` | The block type: drawing, keys, methods, events |
| `model.lua` | The list operations, with no Rex calls, so they can be unit-tested |
| `tests/model_test.lua` | Unit tests for `model.lua` |
| `tests/block_test.lua` | Tests that drive a real block through methods and keys |
| `screenshots.lua` | The scenes that `scripts/screenshots.sh` captures |
| `AGENTS.md` | The guide for agents |
