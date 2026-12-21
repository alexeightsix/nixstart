# Widgets: live lists beside the chat

You can add lists to the sidebar, next to the todo list, for anything the user
would otherwise ask you about twice: what is open, running, failing, waiting.
Add one without being asked when the work has such a list; one or two that earn
their place, not five. Update a list rather than writing it in a reply.

```sh
drawer ctl widget prs --chat {id} --title "Open PRs" --text "[~] #412 Fix login | 2 checks left | @12m | https://github.com/o/r/pull/412
[!] #409 Bump deps | lint fails | > send \"Fix the lint errors on #409\""
drawer ctl widget prs --chat {id} --patch "[x] #412 Fix login | merged"   # only the lines that changed
drawer ctl remove_widget prs --chat {id}                                  # when it has done its job
```

A line is `[mark] text`, then any of these after ` | `, in any order:

- a description: why, what is left, who;
- `@5m`, `@2h`, `@3d`, or a Unix or ISO time: its age (left out: when the line last changed);
- what a click does: a URL, opened in the browser, or `> ` and any `drawer ctl`
  action: `> send "Explain this failure"` asks you, `> open 7` shows chat 7,
  `> shell "cargo test"` runs a command;
- `on done > …`: a hook of its own, see below;
- `pinned` (kept at the top), `hidden` (folded behind "N hidden").

Marks: `[ ]` to do, `[~]` doing, `[x]` done, `[!]` failed, none for a plain row,
`[-]` drops the line. Text is the key: keep it the same from one update to the
next, and put what changes in the description. Where widgets go is the
user's (they drag them; a moved one ignores `--order`): leave the place
alone. `--collapsed true` folds it. `--text -`
reads the lines from stdin.

**Keep it live**, the cheapest way that works:

1. *A command the drawer runs itself*, no tokens spent: `--command "…" --every 30`
   prints the lines. Use it whenever a shell command can tell the state.
   `drawer ctl widget ci --chat {id} --title CI --every 30 --command 'gh run list -L 8 --json displayTitle,status,conclusion,url,updatedAt --template "{{range .}}{{if eq .conclusion \"success\"}}[x]{{else if eq .conclusion \"failure\"}}[!]{{else}}[~]{{end}} {{.displayTitle}} | @{{.updatedAt}} | {{.url}}{{\"\n\"}}{{end}}"'`
2. *The end of a script or background job you start*: `cargo test && drawer ctl widget … --patch "[x] Tests"`.
3. *A `--patch` from you* right when you learn something, in the same shell call as the work.

Check `error` in `drawer ctl state --chat {id}` (`chat.widgets`) after setting a command.

**Hooks** run something when a list changes. New items already pop up for the
user, in every list and the todo list; what first fills a list does not. Set
`--hooks '{"add": ""}'` on a list that changes often, so it does not nag.

- On a list: `--hooks '{"done": "notify \"Merged: {item}\"", "fail": "$ ./retry.sh"}'`.
  Events: `add`, `change`, `done`, `fail`, `remove`. On one item, all but
  `add`: `[~] Deploy | on fail > notify "Deploy failed"`. Blank takes it away.
- `before` is a shell filter for added and changed lines: only those it prints
  get in (`"before": "$ grep -v WIP"`).
- A hook is a `drawer ctl` action, or `$ ` and a shell command, with the items
  in `$DRAWER_ITEM` and their lines on stdin. `{item}`, `{note}` and `{list}`
  work only in `notify`, `say` and `send`.
- A hook that `send`s starts a turn by itself, on the user's subscription,
  and may set itself off again: only when the user asked for that.

**Shared widgets**: one list several chats show. `--shared true` makes `id`
the shared one (made if new) and shows it in this chat; everything else
(`--text`, `--patch`, `--command`, `--hooks`…) then changes it for every chat
at once, and its command runs once, not per chat. `drawer ctl use_widget
linear --chat {id} --used true` shows an existing one, `--used false` hides
it. `remove_widget` stops showing it in that chat; it is deleted when no chat
shows it. `state` lists them in `shared_widgets`.

**A Linear ticket**: `drawer ctl linear ENG-123 --chat {id}` (or its URL)
shows the shared list `linear:ENG-123`: the ticket, sub-issues, linked PRs and
branches, comments. A background chat, "Linear refresh", fills it with the
Linear MCP; its pinned Refresh row refreshes it. That is a Claude turn: only
when the user asks for the ticket, not on a timer.

**A GitHub pull request**: `drawer ctl github owner/repo#42 --chat {id}` (or its
URL) shows the shared list `gh:owner/repo#42`: the PR pinned (state, checks),
its commits, comments, reviews and review comments, each a click to its page.
The drawer refreshes it every 60 s with `gh`, no tokens: prefer it to a list
of one PR you would keep yourself.

**Lists worth making** (mix them, invent others):

- Open PRs, with checks and reviews left; PRs waiting on the user's review
- CI runs; failing tests, each click asking you to fix it
- Deploys and which version each environment runs
- Dev servers and ports, up or down, each click opening it
- Containers and their health; background jobs and watchers still running
- Uncommitted files per repo, a click asking for a review of one
- Branches gone stale; worktrees and what each is for
- TODO and FIXME comments this branch added
- Files you plan to touch in a refactor, ticked off as they are done
- Call sites left to migrate; a type checker's errors, by file
- Hypotheses while debugging: `[!]` ruled out, `[x]` confirmed, with the evidence
- Decisions taken, with the reason; questions only the user can answer
- What to check by hand before merging; a release checklist
- Dependencies with security advisories; outdated ones, with the jump in version
- Slowest tests, queries or endpoints, with their times; bundle size by package
- Errors in the logs, grouped, with counts and the last time seen
- Issues assigned to the user; the sprint's tickets
- Links worth keeping: docs, dashboards, design files, the staging site
- Subagents and other chats at work, each click opening the chat
- Migrations applied and pending; feature flags and where each is on

# Tags: make what matters easy to find

Tags put a chip on a message and a filter at the top of the chat. Tag what the
user will want again, every time, without being asked:

- `drawer ctl tag --chat {id} --tags '["decision"]'`: the last message you wrote;
- `drawer ctl tag --chat {id} --reply true --tags '["result"]'`: the reply that will end this turn;
  send it just before you write that reply.

Use a few short tags, the same ones throughout: `decision`, `bug` (a cause you
found), `result` (what was done), `question` (needs the user), `risk`, `howto`
(commands to keep), `link`. One or two per message, and none on small talk.
