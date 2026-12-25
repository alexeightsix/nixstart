# Compose logs widget: agent guide

A Compose logs block follows the logs of a Docker Compose project in a pane.
Each service is coloured and prefixed, levels are highlighted, and JSON lines
are shown on one line. The header shows each service's status. Use it when
you work on a project that runs under Docker Compose: the user watches the
stack, and you read its logs with `tail` without opening a terminal or
running `docker compose logs` yourself.

It is **read-only**. It never starts, stops or changes containers. If the
stack is down, ask the user (or run `docker compose up -d` yourself, if that
is part of your task). The pane attaches when the stack comes up.

- **Flavor:** `com.agentwidgets.composelogs.composelogs`
- **Needs:** a Rex server 1.1.0-preview.2 or newer with this repo's plugins,
  and `docker` (with the compose plugin), found by absolute path
  (`scripts/lib/find_program.lua`): on the Rex server's PATH or in the usual
  bin folders, since a Rex systemd service's PATH has no docker. Without it
  the pane says "docker unavailable" and `docker_error` says docker isn't on
  the Rex server's PATH or in the usual places.
  `rex block types | grep composelogs` shows whether it is available.

## Create one beside your pane

Prefer `widgets.json`. If the project already has one with a composelogs
entry, the opener has probably opened it, so look first:

```sh
rex block ls --json | jq -r '.blocks[] | select(.flavor=="com.agentwidgets.composelogs.composelogs") | .block_id'
```

To open one yourself:

```sh
logs=$(rex block new com.agentwidgets.composelogs.composelogs \
  "{\"dir\":\"$PWD\"}" -b "$REX_BLOCK" --split below --ratio 40 --focus=false --label logs)
```

| Option | Type | Meaning |
| --- | --- | --- |
| `dir` | string | Folder to find `compose.yaml` / `compose.yml` / `docker-compose.yml` / `docker-compose.yaml` in |
| `compose` | string | Compose file, absolute or relative to `dir` |
| `project` | string | Follow a project by name (no file needed) |
| `containers` | array | Follow these container names instead |
| `services` | array | Only these services |
| `tail` | integer | History lines per container on attach (default 100) |
| `max_lines` | integer | Scrollback size (default 2000) |
| `timestamps` | boolean | Show times |
| `poll` | number | Seconds between `docker ps` checks (default 2) |
| `title` | string | Header title |

The precedence is `containers`, then `project`, then `compose`, then a file found in `dir`.

In `widgets.json` (format: `widgets/planner/README.md`), the entry is:

```json
{ "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs" }
```

You can add `"file": "docker-compose.yml"` (relative to widgets.json; it
becomes `compose`), or `"options": { "project": "…" }`, or
`"options": { "containers": [...] }`. The opener sets `dir` to the widgets.json
folder.

**If it finds nothing, it doesn't guess.** `get` returns `problem` with the
text the pane shows: what it looked for, where, and an example entry. Fix the
settings (or the compose file), then call `rescan`.

## Read the logs

```sh
rex block call -b "$logs" tail '{"lines":40}'
rex block call -b "$logs" tail '{"service":"api","grep":"error","lines":20}'
rex block call -b "$logs" tail '{"grep":"/timeout after %d+ms/","timestamps":false}'
```

`tail` returns `{ text, count }`. `text` holds lines like
`api | 14:34:51.963 ERROR payment failed err.code=card_declined order=7`, oldest
first. `grep` is a case-insensitive substring, or a Lua pattern in slashes.
`tail` reads the whole scrollback, whatever the pane's filter shows.

## Methods

| Method | Args | Returns |
| --- | --- | --- |
| `get` | | `mode`, `project`, `path` (the compose file it was given, else null), `compose_file` (the one in use, given or found), `dir`, `status` (`resolving`, `starting`, `running`, `not running`, `docker`, `problem`), `problem`, `docker_error`, `docker` (the absolute path of the docker program; absent when it can't be found), `note` (set when `docker compose config` failed and the files were read directly), `counts {running, exited, restarting, other}`, `services [{name, index, status, exit_code, shown, containers}]`, `lines`, `dropped`, `paused`, `timestamps`, `search`, `filter` |
| `tail` | `service?`, `lines?` (50), `grep?`, `timestamps?` (true) | `{ text, count }` |
| `set_filter` | `services?` (names to show; `[]` = all), `hide?`, `search?` (`""` clears) | `{ services, hidden, search }` |
| `toggle_service` | `service?` or `index?` | `{ service, shown }` |
| `pause` | | `{ paused = true }` |
| `resume` | | `{ paused = false }` (jumps to the newest line) |
| `clear_logs` | | `{ removed }` (empties the pane only) |
| `set_timestamps` | `on` | `{ timestamps }` |
| `rescan` | | `{ started = true }`: look for the project again |

`clear` is a Rex terminal method name, so emptying the pane is `clear_logs`.
Unknown services, bad patterns and a block that is still starting fail with a
clear message.

## Events

| Event | Payload | When |
| --- | --- | --- |
| `service_exited` | `service, container, exit_code` (-1 if unknown) | A running container stopped, or was removed |
| `service_restarted` | `service, container, recreated` | It runs again: stopped then running, a new StartedAt or RestartCount in `docker inspect`, or (`recreated`) a new container. `docker logs` ending on its own is not a restart |
| `error_logged` | `service, text, count` | An ERROR or FATAL line arrived. At most one per service every 10 s; `count` includes the ones folded in. The history loaded on attach doesn't count. |
| `status_changed` | `running, exited, restarting` | The header counts changed |

```lua
-- rex do: wait for a crash
local ev = rex.wait("com.agentwidgets.composelogs.service_exited", { block_id = LOGS }, 600)
```

## Good habits

- **Read with `tail` before guessing.** After a change, `tail` with
  `{"grep":"error"}` is the quickest check of whether the stack is happy.
- **Don't start or stop containers through this widget.** It can't. Say so
  if the user expects it to.
- **Filter for the user, not for yourself.** `set_filter` changes what the
  pane shows; `tail` takes its own `service` and `grep`.
- **One pane per project.** Give a second pane (one service, say) its own `label`.
- **Close it** with `rex block close` only if you opened it and the user is
  done. A pane from widgets.json belongs to the user.
