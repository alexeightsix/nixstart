---
name: drawer
description: Drive or inspect the drawer, the side-panel Claude Code and Codex chats on this desktop ($mod+a), with `drawer ctl`. Use when asked to do anything in the drawer or one of its chats (open, rename, close, pin, export a chat, change its model or mode, type or send a prompt, search), to read what a drawer chat said or is doing, or to hand a task to a drawer chat and wait for Claude's reply.
---

# Driving the drawer

The drawer (`packages/drawer`) is a GPUI panel of chats with Claude Code or
Codex (OpenAI's models), in tabs that hold one or several. Everything the user can do in it with keys and clicks is also an
**action** over its control socket, and its state can be read with
**queries**. `drawer ctl` is the client.

## Rules

- **Never answer a permission prompt or a question in a chat (`answer`,
  `pick`, `answer_question`, `skip_question`, or the answer card's
  `fill_answer`, `use_recommended`, `submit_answers`) unless the user asked
  you to.** Those are the user's decisions about what Claude may do. Report
  them instead (`state` shows `chat.permission`, `chat.question`, and
  `chat.answers`: the questions the latest reply asks in its text, a row
  each with its `options`, `recommended` and `answer`).
- Sending a prompt (`send`) runs Claude or Codex on the user's subscription:
  only when the user asked for it. Neither switch a chat to another agent
  (`agent`) unasked.
- Do not `delete`, `close`, `reload`, `hide` or `stop` unless asked: a
  reload interrupts the drawer (and, when Rex is not running, loses any
  running turn), and the user may be mid-chat.
- Prefer passing `chat` explicitly. Without it an action goes to the chat
  on screen, which the user can change at any moment.
- Paths (`path`, `folder`, `files`, `before`, `after`) must be absolute.
- Where things go is the user's: do not file chats in folders (`file_chat`,
  `folder`), schedule, unschedule or mark chats read-only (`schedule`,
  `read_only`), move widgets (`move_widget`) or change the layout
  (`todo_sidebar`, `tab_bar`) unasked. A read-only or scheduled chat
  refuses `send`; `run_schedule` runs its schedule's text, only when asked.
- Changes you make to files outside Edit and Write go into the chat's
  Changes filter with `change`: see the `drawer-changes` skill.

## Using `drawer ctl`

```sh
drawer ctl '<json>'                      # one request, as JSON
drawer ctl <name> [<word>] [--<field> <value>]... [--wait [--timeout <s>]]
```

It prints one JSON line, `{"ok":true,...}` or `{"ok":false,"error":"..."}`,
and exits 1 when `ok` is false, 2 on bad arguments. With no drawer running
it says so and exits 1; it never starts one.

- `<name>` is an action or a query; `--field value` adds a field. A value
  that reads as JSON (a number, `true`, a list, `null`) is sent as that,
  except fields that are always text (`text`, `title`, `query`, `pattern`,
  `command`, `keys`, `setting`, `value`, `option`, `session`, `path`,
  `folder`, `before`, `after`, `patch`, `id`, `item`, `widget`).
- A lone word fills the obvious field: `send`/`set_prompt`/`say`/`notify` text, `widget` id, `rename`
  title, `search` query, `files` pattern, `shell` command, `keys` keys,
  `open` chat, `import` session, `export` path, `set_folder` folder.
- `--wait` after an action that answers with a `chat` (such as `send`)
  follows it with a `wait` on that chat and prints the wait's answer.
- A chat you start (`new_chat`, `fork`) is linked to yours by itself:
  `drawer ctl` sends your chat (`DRAWER_CHAT`) as its `parent`. The user
  then sees it listed under your chat and in its "Related chats" list,
  and steps through them with Ctrl+B ] and [. Give `--parent` only to link
  it elsewhere; `state` shows each chat's `parent` and `children`.

```sh
drawer ctl state
drawer ctl send "Summarise README.md" --chat 3 --wait --timeout 300
drawer ctl rename "Release notes" --chat 3
drawer ctl '{"action":"set","chat":3,"setting":"model","value":"opus"}'
```

The socket is `$XDG_RUNTIME_DIR/drawer.sock` (user-only). Any client can
write one JSON object per line and read one JSON line back per request.

## Queries and actions

Every query and action, with its fields and what it does, comes from the
drawer's code, so it is never out of date: `drawer api` prints it as the
tables below, `drawer api --json` as JSON Schema (`queries` and `actions`,
each a `oneOf` with the code's descriptions). In a drawer chat the tables
follow here; elsewhere, run `drawer api` before driving the drawer.

<!-- drawer api -->

## Getting Claude's reply

```sh
drawer ctl send "What does flake.nix pin?" --chat 3 --wait --timeout 600
```

or in two steps, with JSON:

```sh
drawer ctl '{"action":"send","chat":3,"text":"What does flake.nix pin?"}'
drawer ctl '{"query":"wait","chat":3,"timeout":600}'
```

Then look at `reason`:

- `done`: the turn ended. The reply is the `agent` messages in `messages`
  (tool calls and thoughts in between). An `error` message means it failed.
- `permission` or `question`: Claude is waiting on the user. Stop and tell
  the user what it asks (`permission.title`, `permission.input`,
  `permission.choices`, or `question.fields`); answer only if they told you
  to, then `wait` again.
- `timeout`: still working. `wait` again, or `stop` if the user wants.

Pass `text` to `send` when you will `wait` right after: a `send` without
`text` goes through Neovim and the turn may not have started yet when the
`wait` arrives.

## Errors

Unknown actions, queries and fields are refused with serde's message,
which lists the valid names. Other refusals name the cause, such as
`no chat 9`, `chat 2 is pinned: unpin it to close it`, `no permission
request is waiting`, or `effort cannot be "warp"; it can be [...]`.
