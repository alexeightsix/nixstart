# WTF: notes for agents

WTF gives context on any Linear ticket: the ticket with its comments and
history, its GitHub PRs (reviews, checks, commits, files), the Fathom meetings
where it came up, and a cited brief. Use it to get up to speed on a ticket
before working on it, or to show the user one. It only reads; it never changes
anything in Linear, GitHub or Fathom.

## Open one

Look for an open one first (`rex block ls --json`, flavor
`com.agentwidgets.wtf.wtf`), and reuse it. Otherwise:

```sh
wtf=$(rex block new com.agentwidgets.wtf.wtf \
  '{"root":"'"$PWD"'","github":{"repos":["owner/repo"]}}' \
  -b "$REX_BLOCK" --split right --ratio 60 --focus=false --label wtf)
```

Give it at least 100 columns so the list and the ticket show side by side.

## Options

| Option | Type | Default | Notes |
| --- | --- | --- | --- |
| `root` | string | none | Project folder; the cache is `ROOT/.agents/wtf`. |
| `cache` | string | see README | Cache folder, overriding `root`. |
| `linear` | object | `{}` | `team` (a key like `DEV`), `max_pages` (50 tickets each, default 6). |
| `github` | object | `{}` | `repos`: `owner/repo` list to search by ticket ID and for the overview. |
| `fathom` | boolean | `true` | `false` skips meetings. |
| `models` | object | `{fetch:"haiku", brief:"sonnet"}` | Models for fetching and for the brief. |
| `refresh_minutes` | number | `10` | Ticket list refresh; `0` is off. |
| `max_budget_usd` | number | `2` | Dollar cap per source (Linear, Fathom, brief), shared by retries: a ticket gather costs at most 3× this. |
| `autostart` | boolean | `true` | `false`: no fetching unless asked. |
| `gatherer` | string | `bin/wtf-gather` | Replacement gatherer (tests). |
| `start_timeout` | number | `20` | Seconds before a job with no readable status fails. |

## Methods

Always pass `-b "$wtf"`.

| Method | Args | Returns |
| --- | --- | --- |
| `get` | `limit?` (50) | `{dir, scope, query, tab, selected, total, visible, tickets:[{identifier,title,status,assignee,project,updatedAt,cached}], listed_at, jobs:[{job,step,message,steps}], connectors, problems, programs}`. `problems` lists missing programs (claude, jq, setsid, sh, gh), each "isn't installed (not on the Rex server's PATH or in the usual places)". `programs` maps each of them to the absolute path it was found at (absent: not found). |
| `select` | `ticket`, `tab?` | Opens the ticket for the user. `{ticket, cached, gathering, dir}`. When nothing is cached, it starts gathering. |
| `context` | `ticket?` (default: selected) | `{ticket, cached, cached_at, gathering, title, status, assignee, brief, links:{linear, prs:[{number,repo,url,state,title}], meetings:[{title,date,url}]}, files, dir}`. Reads the cache only; never fetches. |
| `refresh` | `ticket?` | Gathers that ticket again, or the ticket list when omitted. Returns at once. Fails if the same job is already running. |
| `set_filter` | `scope?` (`open`, `mine`, `all`), `query?` | `{scope, query, visible}` |
| `show` | `tab` (`brief`, `ticket`, `github`, `meetings`, `overview`) | `{tab}` |

Errors are plain: `"nope" isn't a ticket ID like ABC-123`,
`ticket-ABC-1 is already running`, `tab must be one of …`.

## Events

| Event | Payload | When |
| --- | --- | --- |
| `selected` | `{ticket}` | A ticket was opened (by you or the user). |
| `gathered` | `{ticket, ok, message}` | A ticket's gather finished. `ok = false` names what failed. |
| `listed` | `{count, ok, message}` | The ticket list refresh finished. |

## Getting context on a ticket

```sh
rex block call -b "$wtf" context '{"ticket":"ACME-142"}'      # cheap: cache only
# cached = false? Gather it, and poll until it is no longer gathering:
rex block call -b "$wtf" select '{"ticket":"ACME-142"}'
until rex block call -b "$wtf" context '{"ticket":"ACME-142"}' | grep -q '"gathering": *false'; do sleep 5; done
```

From Lua (`rex do`), call first and then wait, since events queue for the
script:

```lua
local b = rex.block(wtf)
b:call("select", { ticket = "ACME-142" })
rex.wait("block_event", function(e) return e.block_id == b.id and e.name == "gathered" and e.payload.ticket == "ACME-142" end, 300)
print(b:call("context", { ticket = "ACME-142" }).brief)
```

The files behind `context` are in `dir`: `ticket.json`, `github.json`,
`meetings.json` and `brief.md`. Read them when you need more than the brief.

## Good habits

- **Use `context` before `refresh`.** A gather costs a minute and a few cents;
  the cache is free. Refresh when `cached_at` is old or the user asks.
- **Don't gather tickets in a loop.** Gather the ones you need.
- **Cite the brief's sources** when you pass its claims on; it marks each one.
- **Missing connectors are reported, not fatal.** `get().connectors` and the
  Overview tab say which is missing. Tell the user how to connect it (claude.ai
  › Settings › Connectors, then `claude mcp list`).
- **The data is private.** It stays in `.agents/wtf`, which ignores itself in
  git. Don't paste it into commits, PRs or public places.
