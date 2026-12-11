---
name: drawer
description: Drive or inspect the drawer, the side-panel Claude Code chat on this desktop ($mod+a), with `drawer ctl`. Use when asked to do anything in the drawer or one of its chats (open, rename, close, pin, export a chat, change its model or mode, type or send a prompt, search), to read what a drawer chat said or is doing, or to hand a task to a drawer chat and wait for Claude's reply.
---

# Driving the drawer

The drawer (`packages/drawer`) is a GPUI panel of chats with Claude Code,
each a tab. Everything the user can do in it with keys and clicks is also an
**action** over its control socket, and its state can be read with
**queries**. `drawer ctl` is the client.

## Rules

- **Never answer a permission prompt or a question in a chat (`answer`,
  `pick`, `answer_question`, `skip_question`) unless the user asked you to.**
  Those are the user's decisions about what Claude may do. Report them
  instead (`state` shows `chat.permission` and `chat.question`).
- Sending a prompt (`send`) runs Claude on the user's subscription: only
  when the user asked for it.
- Do not `delete`, `close`, `reload`, `hide` or `stop` unless asked: a
  reload loses any running turn, and the user may be mid-chat.
- Prefer passing `chat` explicitly. Without it an action goes to the chat
  on screen, which the user can change at any moment.
- Paths (`path`, `folder`, `files`) must be absolute.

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
  `folder`).
- A lone word fills the obvious field: `send`/`set_prompt` text, `rename`
  title, `search` query, `files` pattern, `shell` command, `keys` keys,
  `open` chat, `import` session, `export` path, `set_folder` folder.
- `--wait` after an action that answers with a `chat` (such as `send`)
  follows it with a `wait` on that chat and prints the wait's answer.

```sh
drawer ctl state
drawer ctl send "Summarise README.md" --chat 3 --wait --timeout 300
drawer ctl rename "Release notes" --chat 3
drawer ctl '{"action":"set","chat":3,"setting":"model","value":"opus"}'
```

The socket is `$XDG_RUNTIME_DIR/drawer.sock` (user-only). Any client can
write one JSON object per line and read one JSON line back per request.

## Queries

| Query | Fields | Answer |
|---|---|---|
| `state` | `chat?` | The window (`visible`, `push`, `width`, `percent`, `text_size`, `view`), `active`, `tabs` in order (`chat`, `title`, `pinned`, `busy`, `unread`, `waiting`), every chat in `chats` (open or in history, with `folder`), `stored` Claude Code sessions (after `toggle_history`), `renaming`, `search`, `focused`, `menu`, `footer_menu`, `completion`, `mcp`; and `chat`: that chat's `busy`, `waiting`, `queued` (prompts not answered yet), `prompt` (text, Neovim mode), `files`, `settings` (id, current, options), `permission`, `question`, `notes`, `expanded`, `meta` (model, context, tokens, limits), `messages` (count), `commands` |
| `messages` | `chat?`, `from?` | `messages`: each with `index`, `kind` (user, agent, thought, plan, question, tool, error) and `text` (what its copy button copies); tools add `title`, `tool_kind`, `status`, `waiting`, `parent`; questions add `answer`, `waiting`; user messages `files`; notes `noted` |
| `files` | `pattern`, `chat?`, `limit?` | `files`: what `@pattern` would offer: the chat folder's files, or any folder's entries for a path from `/` or `~` |
| `wait` | `chat?`, `timeout?` (s, default 600) | Blocks until the chat's turn ends or it needs the user. `reason`: `done`, `permission`, `question` or `timeout`; `permission`, `question`; `messages` since the last user message |

`wait` on a chat that is not working answers at once with `done` and the
last turn's messages.

## Actions

`chat` is optional where shown as `chat?`: it defaults to the chat on
screen. Actions marked *on screen* work on the chat on screen only (`open`
it first). Actions that make a chat answer with its id: `{"ok":true,"chat":5}`.

**Window**

| Action | Fields | Does |
|---|---|---|
| `show` | `push?` | Shows the drawer (`push`: tiled windows make room) |
| `hide` | | Hides it (it keeps running) |
| `toggle` | `push?` | Shows or hides, as $mod+a |
| `new_chat_or_show` | | Shows it, or starts a chat if shown, as $mod+n |
| `attend` | | Shows the chat waiting on the user, else one with an unread answer |
| `resize` | `percent` | Width, 25 to 75 % of the workspace |
| `text_size` | `size` | Text size in px, 12 to 24 (16 default) |
| `reload` | | Saves and restarts the drawer in place; running turns are lost |

**Tabs and chats**

| Action | Fields | Does |
|---|---|---|
| `new_chat` | | A new chat in the folder of the one on screen; answers `chat` |
| `open` | `chat` | Shows a chat, giving it a tab again if it was in history |
| `step_tab` | `by` | The tab `by` places along (wraps) |
| `close` | `chat?` | Closes the tab; the chat stays in history (an empty one is deleted). Pinned tabs refuse |
| `close_tabs` | `chat?`, `side` (`right`, `left`, `all`) | Closes the tabs to the right or left of the chat's tab, or all tabs; pinned ones stay |
| `delete` | `chat?` | Deletes the chat and its session |
| `start_rename` / `cancel_rename` | `chat?` / | Opens / closes the in-place title editor |
| `rename` | `chat?`, `title` | Sets the title (whitespace collapsed; blank refused) |
| `fork` | `chat?` | Copies the chat and its session; answers the copy's `chat` |
| `pin` | `chat?`, `pinned` | Pins or unpins |
| `move_tab` | `chat`, `to` | Puts `chat`'s tab where chat `to`'s is |
| `toggle_history` | | Shows or leaves the history view (and lists `stored` sessions) |
| `import` | `session` | Opens a stored Claude Code session (from `state.stored`) as a chat |
| `export` | `chat?`, `path?` | Writes the chat as markdown to `path`; without one, a save dialog asks the user |
| `set_folder` | `chat?`, `folder?` | The folder Claude works in, only before the first message; without one, a dialog asks |

**Prompt and sending**

| Action | Fields | Does |
|---|---|---|
| `set_prompt` | `chat?`, `text` | Replaces the prompt's text (the draft) |
| `keys` | `keys` | Keys for the prompt's Neovim in its notation (`<Esc>`, `dd`, `ihi<Esc>`, `<C-CR>`), into the buffer being typed in |
| `send` | `chat?`, `text?`, `files?` | Sends `text` (or, without it, the prompt's text) with the attached files plus `files`. While Claude works it joins the running turn, as in the UI. `!cmd` runs a shell command instead. Answers `chat` |
| `stop` | `chat?` | Stops the turn |
| `retry` | `chat?`, `message` | Rewinds to before user message `message` and sends it again |
| `edit` | `chat?`, `message` | Rewinds the same way and puts the message back in the prompt |
| `shell` | `chat?`, `command` | Runs a command in the chat's folder; its output goes with the next message |
| `attach` | `chat?`, `files` | Attaches files (a list) to the next message |
| `remove_file` | `chat?`, `index` | Removes an attached file |
| `complete` | `index` | *On screen*: writes completion `index` of the `/` or `@` menu into the prompt (`state.completion`) |
| `play` | `path` | Plays a sound file, or stops it |

**Answering Claude** (only when the user asked you to, see Rules)

| Action | Fields | Does |
|---|---|---|
| `answer` | `chat?`, `message?`, `choice?` | Answers the permission request (latest, or on `message`) with `choice`: its number from 1, as the pills show, or its `id`. Without `choice`: allow once |
| `pick` | `chat?`, `message?`, `field`, `option` | Picks or unpicks an option of a question's field (by its value) |
| `answer_question` | `chat?`, `message?`, `text?` | Answers with what is picked, and `text` (else the prompt's text) for a free-text field |
| `skip_question` | `chat?`, `message?` | Skips the question |
| `cycle_mode` | `chat?` | The next permission mode, as Alt+M |
| `set` | `chat?`, `setting`, `value` | Sets a setting chip (`model`, `effort`, `mode`, …) to one of its option values (`state.chat.settings`) |
| `toggle_menu` | `setting` | Opens or closes a setting chip's menu |

**Conversation**

| Action | Fields | Does |
|---|---|---|
| `expand` | `chat?`, `message`, `expanded` | Shows a tool card or thought whole, or collapses it |
| `copy_message` | `chat?`, `message` | Copies a message to the clipboard |
| `copy_selection` | | *On screen*: copies the text selected with the mouse |
| `note` | `chat?`, `message`, `noted` | Adds a message to the chat's notes, or removes it |
| `focus` | `message?` | *On screen*: picks a message as j/k do; without one, back to the prompt |
| `scroll` | `by` | *On screen*: scrolls `by` px, down for positive |
| `search` | `query?` | *On screen*: opens the search, with `query` typed in |
| `search_step` | `by` | -1 older match, 1 newer |
| `close_search` | | Closes it |
| `toggle_footer_menu` | `menu` | Opens or closes the footer's `mcp` or `notes` list |
| `close_menus` | | Closes the right-click, footer and setting menus |

Message indices are positions in `messages`; they shift when `retry` or
`edit` cuts a chat, so read them again afterwards.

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
