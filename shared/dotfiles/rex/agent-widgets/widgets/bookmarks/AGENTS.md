# Bookmarks widget: agent guide

Bookmarks are saved places in terminals, such as something you or another
agent said. They are global: one list in the user's home folder, shared by
every session and every bookmarks pane. Each bookmark records the text, the
Rex session, tab and pane, the folder, and the coding agent session in the
pane (Claude Code, Codex or Gemini), so the user can jump back even after the
pane is closed.

Use it when the user asks you to bookmark something, or to remember a passage
to come back to. Bookmark your own output when it is a result the user will
want later, such as a root cause, a command to run, or a decision. Use the
list when the user asks "where did we…" or wants to get back to a bookmark.

- **Flavor:** `com.agentwidgets.bookmarks.bookmarks`
- **Needs:** Rex 1.1.0-preview.2 or newer, with this repo's plugins loaded.
  It runs `sh` (transcript lookups; without it the context of a known
  transcript still shows), `git` (a bookmark's repo), `curl`
  (agentsview) and `setsid` and `xdg-open` (opening agentsview in a browser),
  each found by absolute path (`scripts/lib/find_program.lua`): on the Rex
  server's PATH or in the usual bin folders, since a Rex systemd service's
  PATH has none of them. `list` says which are missing in `problems` (xdg-open
  only while agentsview answers), and the pane shows the first one.
  `rex block types | grep bookmarks` shows whether it is available.
- **The file:** `~/.local/state/agentwidgets/bookmarks.jsonl`, one JSON object
  per line (`$AGENTWIDGETS_BOOKMARKS` overrides it). Read it, but change it
  through the methods or the CLI.

## Bookmark your own pane, without a widget

```sh
s=~/.config/rex/agentwidgets/scripts/bookmark.sh   # where scripts/install.sh links this repo
"$s" -t "The fix is to refresh the cookie in requireAuth before the redirect check." \
     -n "root cause of the login loop" -g "auth bug"
"$s" list agent:claude          # JSON lines, newest first
"$s" jump '#1'                   # the first line of that list: focus the pane, or resume
"$s" remove 2bd8f7af2           # or by id
```

`-b BLOCK` names another terminal; the default is `$REX_BLOCK`, your own.
Give `-t` the exact text as it appears on screen (one or more whole lines, or
part of one). It is used to find the line in the scrollback and the message
in your transcript. Without `-t`, the bookmark holds the bottom of the screen.

## Open the list beside your pane

```sh
bm=$(rex block new com.agentwidgets.bookmarks.bookmarks '{}' \
  -b "$REX_BLOCK" --split right --ratio 40 --focus=false --label bookmarks)
```

Options, all optional:

| Option | Type | Meaning |
| --- | --- | --- |
| `query` | string | Start filtered, for example `"agent:claude repo:app"`. |
| `view` | string | `"context"` with `id` opens straight into one bookmark. Jump uses it beside a resumed session. |
| `id` | string | The bookmark to show with `view`. |

The user can also open and close it with <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>Alt</kbd>+<kbd>B</kbd>.

## Methods

Always pass `-b "$bm"`. Without it, `rex block call` targets `$REX_BLOCK`,
your own terminal.

| Method | Args | Returns |
| --- | --- | --- |
| `add` | `block_id` (a terminal, such as `$REX_BLOCK`), `text?`, `note?`, `tags?` (a list, or words), `lines?` (screen lines when there is no text, default 6) | The bookmark, with its `id` |
| `list` | `query?`, `limit?` | `{ count, bookmarks: [...], problems, programs }`, newest first, each with its `index`. `problems`: a sentence per missing program (empty when none). `programs`: where `curl`, `setsid` and `xdg-open` were found (absent: not found) |
| `get` | `id` | The bookmark, plus `transcript_context` (the message and its neighbours) when the transcript is on disk |
| `jump` | `id` | `{ mode = "pane" \| "resumed" \| "gone", ... }` (see below) |
| `edit` | `id`, `note?`, `tags?` | The bookmark |
| `remove` | `id` | The deleted bookmark |
| `set_filter` | `query?` | `{ query, count }`: changes what the user sees |
| `show` | `id?` | Opens one bookmark in the pane; without `id`, back to the list |
| `open_agentsview` | `id` | `{ url, session_id, ordinal? }`. Opens a Claude Code bookmark's session in agentsview in the user's browser, at the bookmarked message (`ordinal`; absent when agentsview doesn't have it, and the page opens at the top). Fails with `agentsview isn't running at URL`, `agentsview links are made for Claude Code bookmarks only`, `refusing the session id …`, or `curl` / `xdg-open isn't on the Rex server's PATH or in the usual places …` |

**Naming a bookmark (`id`), one rule:** `#N` is the Nth bookmark of the last
`list` result, from these methods or `scripts/bookmark.sh list` (they share
it). Anything else is an id, or a unique prefix of one. A bare number such as
`3` is an id prefix, never a position. So call `list`, then use `#1`, `#2` and
so on from what it returned. Errors name the problem: `no bookmark has id "x"`,
`bookmark id "2b" is ambiguous`, `the last list has 2 bookmarks, so there is
no #5`, `nothing to bookmark: the screen is blank and nothing was selected`,
`block … is not a terminal`.

Every write takes a lock (`bookmarks.jsonl.lock`), and `edit` and `remove`
reread the file under it, so writers in several panes and the CLI never lose
each other's bookmarks.

```sh
rex block call -b "$bm" add "{\"block_id\":\"$REX_BLOCK\",\"text\":\"Tests pass: 212 passed\",\"tags\":\"ci\"}"
rex block call -b "$bm" list '{"query":"tag:ci"}'
rex block call -b "$bm" jump '{"id":"2bd8f7af2"}'
```

### What `jump` does

- `pane`: the pane is open. Rex focused it in the user's Rex app.
  `scrolled` says whether the view moved to the line. It can't, and `reason`
  says why, when the program draws on the alternate screen (Claude Code does).
- `resumed`: the pane was closed. A new tab runs the resume `command` in the
  bookmark's folder through the user's login shell (`$SHELL -lc`, so their
  PATH picks the agent; its pane is `block_id`), beside a bookmarks pane showing the message
  (`context_block_id`). When no transcript was ever found for the session, it
  resumes without that pane, and `context_block_id` is absent.
- `gone`: neither (or the transcript that was found is gone). `reason` says what is missing. The pane shows the saved text.
- `error`: a tab couldn't be opened. `reason` has Rex's message.

`jump` changes what the user is looking at. Call it only when the user asks.

### Bookmarks or agentsview

Bookmarks saves places and jumps back to them. To read a whole session or
search across sessions, the user has agentsview, a local web UI
(`$AGENTWIDGETS_AGENTSVIEW_URL`, default `http://127.0.0.1:8090`, loopback
only). `open_agentsview` opens a bookmark there, in the user's browser, so
call it only when the user asks. `get`'s `transcript_context` stays the
quick offline look at a few messages.

### A bookmark's fields

`id`, `created_at` (Unix seconds), `text`, `context` (`before`/`after` lines),
`note`, `tags`, `source` (`selection`, `screen` or `agent`),
`session_id`/`session_label`, `window_id`/`window_label`,
`block_id`/`block_label`, `title`, `line` (0-based row in the scrollback, or
none on the alternate screen), `screen` (`alternate` when the program used
it), `cwd`, `repo`, `agent` (`claude`, `codex`, `gemini`), `agent_session`,
`resume` (the command), `transcript` (path), `message_id`, `message_index`.

## How the agent session is found

Rex keeps the command that resumes the program in each terminal, as the
program reported it (Program Resume, OSC 7577). Claude Code, Codex and Gemini
CLI report one. The bookmark takes the agent, its session ID and the command
from there. If a terminal has no record, the bookmark looks at the foreground
process instead.

The transcript is found from the session ID and folder:

| Agent | Transcript |
| --- | --- |
| Claude Code | `~/.claude/projects/<folder with / and . as ->/<session>.jsonl` (`$CLAUDE_CONFIG_DIR`) |
| Codex | `~/.codex/sessions/YYYY/MM/DD/rollout-…-<session>.jsonl` (`$CODEX_HOME`) |
| Gemini CLI | `~/.gemini/tmp/<project>/chats/session-….json` (`$GEMINI_CLI_HOME`) |

Without a session ID, the newest transcripts in that folder that contain the
text are searched. The message is the one that holds the most of the text.

## Events

| Event | Payload | When |
| --- | --- | --- |
| `changed` | `{ count }` | After `add`, `edit`, `remove`, or a key that changes the list |
| `jumped` | `{ id, mode }` | After a jump |

```sh
rex events -s "$REX_SESSION" --json | grep com.agentwidgets.bookmarks
```

## Good habits

- **Bookmark the exact text** with `-t`, not a paraphrase, so it can be found
  in the scrollback and the transcript.
- **Add a note** that says why it matters ("root cause", "the command to
  rotate keys"). The note is searched too.
- **Tag by topic**, not by date. The list is already newest first.
- **Don't bookmark other agents' panes** unless the user asks.
- **Don't edit the file by hand.** Use the methods or `scripts/bookmark.sh`.
