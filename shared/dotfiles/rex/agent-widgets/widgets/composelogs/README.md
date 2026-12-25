# Compose logs

The logs of a Docker Compose project in a Rex pane, as they happen. Every
service gets its own stable colour and a `service |` prefix. ERROR, WARN, INFO
and DEBUG are highlighted, and JSON log lines are shown on one line as
`LEVEL message key=value …`. The header shows each service's status, with
counts of running, exited and restarting containers. When a container
restarts or is recreated, the pane picks it up again. When the stack is down,
it waits for it to come up.

It only reads. It runs `docker compose config`, `docker ps` and `docker logs`,
and never starts, stops or changes a container.

![Following a three-service project](screenshots/following.png)

## Open one

Usually you don't open it by hand: you list it in a `widgets.json` next to your
compose file, and the opener puts it beside your agent's pane. See
[widgets.json](#widgetsjson) below.

By hand:

```sh
rex block new com.agentwidgets.composelogs.composelogs '{"dir":"/path/to/project"}' --split below --ratio 40
```

Options:

| Option | Meaning |
| --- | --- |
| `dir` | The folder to look in for `compose.yaml`, `compose.yml`, `docker-compose.yml` or `docker-compose.yaml`, in that order. widgets.json sets it to its own folder. |
| `compose` | A compose file to use, absolute or relative to `dir`. widgets.json sets it from the entry's `file`. |
| `project` | Follow a compose project by name, with no compose file. |
| `containers` | Follow these containers by name. Each one is shown as its own "service". |
| `services` | Show only these services. |
| `tail` | Lines of history to load per container when it attaches (default 100). |
| `max_lines` | Lines kept in the pane's scrollback (default 2000). |
| `timestamps` | Start with times shown. |
| `poll` | Seconds between status checks (default 2). |
| `title` | Header title (default "Compose logs"). |

`containers` wins over `project`, and `project` wins over a compose file.

### How it finds the project

With a compose file, the widget asks Docker Compose itself
(`docker compose config`). That way the project name and services are exactly
what `docker compose` would use: `.env`, `COMPOSE_PROJECT_NAME`, `COMPOSE_FILE`,
`compose.override.yaml` and a top-level `name:` all count. If that command
fails, the widget reads the files itself: the top-level `name:`, the keys
under `services:`, the override file next to the auto-found one, and
`COMPOSE_PROJECT_NAME` from `.env`. Failing those, the project name is the
folder's name.

### When nothing is found

If there's no compose file, or none was given, or the file can't be read, the
pane doesn't guess. It says what it looked for and where, and shows the
settings to add. Then it waits until you say what to follow: a `file`, a
`project` or `containers`. Press <kbd>r</kbd> to look again after fixing the file.

![No compose file: the pane shows what it looked for and an example entry](screenshots/needs-settings.png)

### When docker is missing

The pane runs `docker` by absolute path: on the Rex server's PATH, then in
the usual bin folders (`/run/current-system/sw/bin`, `~/.nix-profile/bin`,
`/usr/local/bin`, `/usr/bin`, `~/.local/bin`), since a Rex server run as a
systemd service has almost nothing on its PATH. Without it, the header says
"docker unavailable", the row under it says docker can't be found, and `get`
gives the message as `docker_error` (and docker's path, when found, as
`docker`).

## widgets.json

`widgets.json` is the per-folder list of widgets to open, documented in
[the planner's README](../planner/README.md#widgetsjson-which-widgets-open-for-a-folder). A Compose logs entry:

```json
{ "version": 1,
  "widgets": [
    { "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs" }
  ] }
```

With no `file`, it finds the compose file next to `widgets.json`. To be
explicit:

```json
{ "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs", "file": "deploy/docker-compose.yml" }
{ "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs", "options": { "project": "shop" } }
{ "flavor": "com.agentwidgets.composelogs.composelogs", "label": "logs", "options": { "containers": ["shop-web-1", "shop-db-1"] } }
{ "flavor": "com.agentwidgets.composelogs.composelogs", "label": "api", "options": { "services": ["api"], "tail": 500 } }
```

`file` is relative to `widgets.json` and becomes the `compose` option. The
`widgets.json` folder becomes `dir`. Anything under `options` is passed as it
is. Give two entries different labels to open two panes.

## Keys

| Key | Does |
| --- | --- |
| <kbd>1</kbd>–<kbd>9</kbd> | Hide or show that service (numbered in the header) |
| <kbd>0</kbd> | Show every service |
| <kbd>/</kbd> | Search: text (case-insensitive), or `/lua pattern/`; empty clears |
| <kbd>Space</kbd> or <kbd>p</kbd> | Pause the view, or follow again |
| <kbd>j</kbd> / <kbd>↓</kbd>, <kbd>k</kbd> / <kbd>↑</kbd> | Scroll down / up a line (scrolling up pauses) |
| <kbd>Ctrl</kbd>+<kbd>d</kbd> / <kbd>PgDn</kbd>, <kbd>Ctrl</kbd>+<kbd>u</kbd> / <kbd>PgUp</kbd> | Scroll 10 lines |
| <kbd>g</kbd> | Oldest line |
| <kbd>G</kbd> or <kbd>End</kbd> | Newest line, and follow |
| <kbd>t</kbd> | Show or hide times |
| <kbd>c</kbd> | Clear the pane (the containers' logs are untouched) |
| <kbd>r</kbd> | Look for the compose file again (when it needs settings) |

While paused, lines keep arriving and the bar counts them (`paused +13 new`).
Times are UTC, as Docker records them. The search is a Lua pattern, not a
regex, when it is wrapped in slashes. For example, `/[EW][RA][RN]/` matches
ERROR and WARN.

![Errors and warnings of two services, with times](screenshots/filtered.png)

![A service exited, and the view is paused](screenshots/exited-paused.png)

![The stack is down: the pane waits for it](screenshots/not-running.png)

## How it streams

Every two seconds the widget runs `docker ps` for the project, using the
`com.docker.compose.project` label (or the container names). It runs one
`docker logs --follow --timestamps` per container. Lines from all
containers are merged by their timestamps. When a container stops, its
`docker logs` ends, and the service shows as exited. When the container runs
again, a new follower starts with `--since` set to the last line seen, so
nothing is shown twice. A recreated container (a new ID) is followed from
its start. A stopped container's last lines are fetched once, so you can see
how it ended.

A restart counts only when Docker records one: `docker inspect` shows a new
`StartedAt` or a higher `RestartCount`, or the state goes from stopped to
running. If `docker logs` exits while its container keeps running (a
logging driver that can't be read, say), that isn't a restart. The follower
is tried again after 2 s, then 4 s, 8 s and so on, up to 60 s. A line longer
than 16 KB arrives in pieces, and the pieces are joined back into one entry
(up to 64 KB). If `docker compose config` fails and the widget falls back to
reading the files itself, the bar under the header says so.

## Working with agents

Agents call methods on the block. `tail` returns recent lines as plain text,
so an agent can read the logs without opening a terminal:

```sh
rex block call -b BLOCK tail '{"service":"api","lines":30,"grep":"error"}'
```

The block also sends events: `service_exited`, `service_restarted`,
`error_logged` (at most one per service every 10 seconds) and
`status_changed`. See [AGENTS.md](AGENTS.md).

## Not yet

- TODO(v2): starting the stack from the pane (`docker compose up -d`), opt-in.
- The search is a Lua pattern, not a full regex.
- Remote Docker contexts work only if the `docker` it finds (on the Rex
  server's PATH, else in the usual bin folders such as
  `/run/current-system/sw/bin`) points at them.
