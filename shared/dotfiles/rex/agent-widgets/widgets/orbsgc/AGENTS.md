# Orbs GC board: agent guide

A board of every orb with its GC countdown, state and priority, marked orbs
first. Use it to watch what is about to be deleted before the confirm popup, and
to keep an orb (take its mark away) or mark one. It never creates or destroys
orbs.

- **Flavor:** `com.agentwidgets.orbsgc.orbsgc`
- **Needs:** the `orbs` program on the machine where the block runs (the host
  that runs the orbs), and this repo's plugins loaded.
  `rex block types | grep orbsgc` shows whether it is available.

## Create one

```sh
gc=$(rex block new com.agentwidgets.orbsgc.orbsgc -b "$REX_BLOCK" --split below --ratio 30 --focus=false --label gcboard)
```

Save the ID. Pass `--focus=false`. Close it when you are done:
`rex block close "$gc"`.

| Option | Type | Meaning |
| --- | --- | --- |
| `title` | string | Shown at the top. Default `Orbs GC`. |
| `poll` | number | Seconds between looks, at least 1, default 5. |
| `orbs` | string | Full path of the `orbs` program. Default: found on PATH or in the usual places. |

## Methods

`rex block call -b "$gc" METHOD 'JSON'`

| Method | Args | Does |
| --- | --- | --- |
| `get` | | Title, poll, `error` (nil when the last look worked), `fetched_at`, `counts` (total, marked, kept, running, stopped, other) and `orbs`: each with `index`, `name`, `state`, `priority`, `marked`, `gc_left` (seconds until deletion, counting down; 0 when not marked) and `urgency` (`soon` 60 s or less, `close` 10 min or less, `later`, `kept`). |
| `refresh` | | Look now, return the same as `get`. |
| `keep` | `name` or `index` | Take the mark away (`DELETE /v1/orbs/NAME/gc`). Returns `{name, marked=false}`. |
| `mark` | `name` or `index`, `in?` | Mark it for deletion after `in` (30m, 2h; default 1h). The daemon deletes it only when no terminal in it was used for a while. |

`name` may leave out `orb-` or be a unique prefix. Errors say what is wrong: an
unknown or ambiguous orb, or a length that is not a duration.

## Events

`changed {total, marked}`: after a look that found a different list of orbs, a
different state, or a mark added or removed. Not for the countdown itself.

## Habits

- Only keep or mark orbs you made, or that the user asked you to.
- `get` after `keep` or `mark` shows the new state within a poll, or call
  `refresh`.
- The countdown in `get` is computed from the last look, so it keeps falling
  between polls.
