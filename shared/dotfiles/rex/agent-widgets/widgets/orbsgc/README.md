# Orbs GC board

A live board of every orb with the time left before the daemon deletes it. Marked
orbs come first, the nearest deadline at the top, so you can see what is about to
go before the confirm popup appears. Keep an orb from the keyboard, or mark one.
It never creates or destroys orbs.

![Five orbs, one about to be deleted in 39 seconds](screenshots/board.png)

## Open one

```sh
rex block new com.agentwidgets.orbsgc.orbsgc
```

Options, all optional: `title` (default "Orbs GC"), `poll` (seconds between
looks, default 5), `orbs` (the full path of the `orbs` program; by default it is
found on the Rex server's PATH or in the usual places).

It runs `orbs api GET /v1/orbs` on the machine where the block runs, so open it
on the host that runs the orbs.

## Keys

| Key | Does |
| --- | --- |
| <kbd>j</kbd> / <kbd>↓</kbd>, <kbd>k</kbd> / <kbd>↑</kbd> | Move down / up |
| <kbd>g</kbd>, <kbd>G</kbd> | First orb, last orb |
| <kbd>p</kbd> | Keep the selected orb: take its GC mark away |
| <kbd>m</kbd> | Mark the selected orb: asks when to delete it (30m, 2h; empty is 1h) |
| <kbd>r</kbd> | Look at the orbs now |

Countdown colors: red is a minute or less, yellow ten minutes or less, green
later, grey is not marked ("kept").

## When the orbs can't be read

If the daemon is down or `orbs` can't be found, the pane says so and keeps
trying every few seconds. <kbd>r</kbd> tries at once.

![The daemon is not running](screenshots/daemon-down.png)

![No orb is marked](screenshots/all-kept.png)

## With agents

Agents read it with `get` and can `keep` or `mark` orbs. See [AGENTS.md](AGENTS.md).
