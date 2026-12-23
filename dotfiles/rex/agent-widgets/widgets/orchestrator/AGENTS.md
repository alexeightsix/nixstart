# Project orchestrator: for agents

The pane that shows and manages a repo's standing agents: the `agents`
section of `widgets.json`. People read [README.md](README.md) for the
design: running and `max`, resume, `.agents/` and trust.

## Opening one

The opener (and the SessionStart hook) opens it when `widgets.json` lists it:

```json
{ "flavor": "com.agentwidgets.orchestrator.orchestrator", "label": "agents" }
```

To open one by hand, beside you:

```sh
orch=$(rex block new com.agentwidgets.orchestrator.orchestrator \
  "{\"path\":\"$PWD/widgets.json\"}" -b "$REX_BLOCK" --focus=false --label agents)
```

| Option | Type | Meaning |
| --- | --- | --- |
| `path` | string | Required. The absolute path of the `widgets.json` that declares the agents. |
| `title` | string | Optional pane title. |

Don't open a second pane for the same `widgets.json`. `rex block ls` shows the
one that is open (label `agents`), and the opener skips it.

## Methods

Always pass `-b "$orch"`.

| Method | Args | Returns |
| --- | --- | --- |
| `get` | | `{path, repo, repo_id, approved, problems, clis, roles:[{role, title, max, running, autostart, cli, model, permissionMode, prompt, prompt_rel, reportsTo, instances:[{n, name, state, running, session_id, cwd}]}], last_reports:{role: report}}` |
| `start` | `role`, `n?`, `fresh?` | `{kind: resume\|fresh, role, n, name, session_id, cwd, window_id, block_id, note, command}`. It fails past `max`, before the prompts are approved, when the repo isn't trusted, or when the name is taken. |
| `stop` | `role`, `n?` (default 1) | `{name, session_id, closed}`. It closes the tab and keeps the session, so the next start resumes it. |
| `restart` | `role`, `n?` | It closes the tab, then resumes the same session in a new one. |
| `reports` | `role?`, `since?` (ISO 8601), `limit?` (default 50) | `{reports:[{time, role, session, kind, text, refs}], total}`, oldest first. |
| `sessions` | | `{repo_id, sessions:[record]}`, archived ones included. |
| `report` | `role`, `text`, `kind?`, `session?`, `refs?` | It appends one report. `kind` is `status`, `finding`, `done` or `blocked`. |
| `refresh` | | It reads everything again now (the pane polls every 2 s). |

`state` is `busy`, `idle` or `waiting` (from the live Claude session),
`starting` (tab opened under 90 s ago), `open` (a Codex or Gemini tab),
`exited` (the tab is open, the agent isn't), `stopped` (no tab) or `none`
(never started).

`clis` maps each agent CLI the roles use (`claude`, `codex`, `gemini`) to
where the user's login shell finds it (`$SHELL -lc 'command -v NAME'`),
since tabs run the agent through that login shell with the user's own PATH;
`false` when the login shell can't find it, and `problems` then says so (with
the path the finder knows, if any). A CLI the Rex server's PATH lacks is not
a problem: a Rex systemd service's PATH has none of them. Without an
absolute `$SHELL`, the finder (`scripts/lib/find_program.lua`: the server's
PATH, then the usual bin folders) decides. The other tabs the pane opens
(`o`, the reports in `less +F`) also run through the login shell.

There is deliberately no method to approve prompts. If `start` says they
aren't approved, tell the person to press <kbd>A</kbd> in the pane.

```sh
rex block call -b "$orch" get | jq '.roles[] | {role, running, max}'
rex block call -b "$orch" start '{"role":"reviewer"}'
rex block call -b "$orch" reports '{"role":"reviewer","since":"2026-12-23T12:00:00Z"}'
rex block call -b "$orch" report '{"role":"orchestrator","kind":"status","text":"handing feat/x to reviewer"}'
```

## Events

| Event | Payload |
| --- | --- |
| `changed` | `{running, roles}`, when the running count changes |
| `report` | `{role, kind, text, session}`, for each new report |
| `started` | `{role, name, kind, session_id}` |
| `stopped` | `{role, name}` |

## If you are one of the standing agents

Your first message names your role, your session name, your prompt file, the
reports file and who you report to.

- **Report by appending** one JSON line to `.agents/reports.jsonl`
  (`{"time","role","session","kind","text","refs"}`), and send the same text
  by SendMessage to the session you report to. The file is the record.
- **Read the file when you're resumed**: what happened while your tab was
  closed is there.
- **Don't start agents**, and never more than a role's `max`. If you're the
  orchestrator and a role isn't running, report `blocked` and say which role.
  The person starts it from the pane.
- Your session survives a closed tab; you'll be resumed with your context.

## Good habits

- Use `get` before `start`: a role at `max` is refused anyway, and its tab
  may only need focusing.
- Keep report texts to one line, with refs (branches, hashes, file:line) in
  `refs`.
- Use `stop`, not closing the tab by hand, when you mean it: both keep the
  session, but `stop` also updates the pane at once.
