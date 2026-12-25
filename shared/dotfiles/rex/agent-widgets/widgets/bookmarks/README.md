# Bookmarks

Bookmark a place in any terminal, such as something a coding agent said, and
jump back to it later. Bookmarks are global: one list in your home folder,
shown by every bookmarks pane in every session. They aren't tied to a repo.

Jumping takes you back to the pane if it is still open. If you closed it, the
agent session is resumed in a new tab, in the same folder, next to the
bookmarked message and the messages around it. This works for Claude Code,
Codex and Gemini CLI.

![Bookmarks from Claude Code, Codex, Gemini and a plain terminal](screenshots/list.png)

## Bookmark something

1. Select the text in the terminal with the mouse. In a program that uses the
   mouse itself, such as Claude Code, hold <kbd>Shift</kbd> while you drag.
2. Press <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>B</kbd>. Type a note if you like,
   and press <kbd>Enter</kbd>. <kbd>Esc</kbd> cancels.

If nothing was selected in that pane in the last 10 minutes, the bookmark
holds the bottom of the screen: the last few lines above the cursor.

Each bookmark keeps:

- the text, and a few lines before and after it;
- the Rex session, tab and pane, with their names;
- where the text is in the scrollback, if the program keeps one;
- the time, the folder, and its git repo;
- the coding agent in the pane, if any (Claude Code, Codex or Gemini), with
  its session ID, the command that resumes it, and the message in its
  transcript that holds the text.

Agents can bookmark too, with `scripts/bookmark.sh` or the pane's `add`
method. See [AGENTS.md](AGENTS.md).

## Open the list

Press <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>Alt</kbd>+<kbd>B</kbd> in any
pane. The bookmarks pane opens beside it, and the same keys close it again. You
can also run `Toggle Bookmarks` from the command palette, or open one
yourself:

```sh
rex block new com.agentwidgets.bookmarks.bookmarks '{}'
```

Add `'{"query":"agent:claude"}'` to open it filtered.

## Keys

| Key | Does |
| --- | --- |
| <kbd>j</kbd> / <kbd>↓</kbd>, <kbd>k</kbd> / <kbd>↑</kbd> | Move down / up |
| <kbd>g</kbd>, <kbd>G</kbd> | First, last |
| <kbd>Enter</kbd> | Jump to the bookmark |
| <kbd>Space</kbd> or <kbd>v</kbd> | Open the bookmark: its saved text, or its place in the transcript |
| <kbd>Esc</kbd> | Back to the list; in the list, clear the filter |
| <kbd>/</kbd> | Filter |
| <kbd>e</kbd> | Edit the note |
| <kbd>t</kbd> | Edit the tags, separated by spaces |
| <kbd>y</kbd> | Copy the text to the clipboard |
| <kbd>d</kbd> | Delete the bookmark (type <kbd>y</kbd> to confirm) |
| <kbd>o</kbd> | Open a Claude Code bookmark in [agentsview](#bookmarks-vs-agentsview), at the bookmarked message. The hint shows only while agentsview is running |
| <kbd>r</kbd> | Read the list again (it also reloads on its own when the file changes) |

### Filtering

Words match the text, note, tags, session and tab names, and folder. Narrow
by field with `tag:NAME` (or `#NAME`), `agent:claude`, `agent:codex`,
`agent:gemini` or `agent:none`, and `repo:NAME`. Every word must match.

![Filtered to Claude Code](screenshots/filtered.png)

## Jumping

<kbd>Enter</kbd> does the first of these that it can:

1. **The pane is still open.** Rex switches to its session and tab and
   focuses it. If the text is in the pane's scrollback, the view scrolls to
   it. Claude Code draws on the terminal's alternate screen, which has no
   scrollback, so for it Rex can only focus the pane, and the message in the
   pane says so. Codex and Gemini get the same check: Rex scrolls when their
   text is in the scrollback.
2. **The pane is closed, but the agent's session is on disk.** A new tab opens
   in the bookmark's session (or in a new session with its name, if that is
   gone too). It runs the agent's resume command in the original folder:
   `claude --resume ID`, `codex resume ID` or `gemini --resume ID`, with the
   same flags Rex recorded. The command runs through your login shell
   (`$SHELL -lc`), so your own PATH picks the agent, as when you type it.
   Beside it, a bookmarks pane shows the bookmarked message and the messages
   around it. If no transcript was ever found for the session, it resumes the
   agent without that pane.
3. **Neither.** The pane shows the saved text and says the session is gone.

![A Claude Code bookmark in its transcript](screenshots/transcript.png)

A bookmark of a plain terminal shows the saved text, with the lines around it:

![The saved text of a failing test](screenshots/saved-text.png)

![Adding a note](screenshots/note.png)

## Bookmarks vs agentsview

[agentsview](https://github.com/kenn-io/agentsview) is a local web UI for
reading and searching coding agent sessions. The two do different jobs:

- **Bookmarks** saves a place while you work, from any terminal, and takes
  you back to it: the pane, or the agent resumed where it was. The context
  view shows only a few messages around the bookmark, and it works offline.
- **agentsview** is for reading: the whole session, tool calls and all,
  search across every session, and stats. Use it when a few messages aren't
  enough, or when you're looking for something you never bookmarked.

Press <kbd>o</kbd> on a Claude Code bookmark to open its session in your
browser, scrolled to the bookmarked message. If agentsview doesn't know that
message yet, it opens at the top of the session. The <kbd>o</kbd> hint shows
only while agentsview answers; otherwise <kbd>o</kbd> says it isn't running.

Settings, in the Rex server's environment:

| Variable | Default | Meaning |
| --- | --- | --- |
| `AGENTWIDGETS_AGENTSVIEW_URL` | `http://127.0.0.1:8090` | Where agentsview runs. It must be on this machine: `127.0.0.1`, `localhost` or `[::1]`. Any other host is refused. |
| `AGENTWIDGETS_AGENTSVIEW_TOKEN` | none | A bearer token, if your agentsview requires one. curl reads it from its environment, so it never shows in a process list (needs curl 8.3 or newer). |

Opening uses `curl` and `xdg-open`.

## When a program is missing

The widget runs `sh` (to look up transcripts), `git` (to record a bookmark's
repo), `curl` (agentsview) and `setsid` and `xdg-open` (opening agentsview in
a browser). It finds each one by absolute path: on the Rex server's PATH,
then in the usual bin folders (`/run/current-system/sw/bin`,
`~/.nix-profile/bin`, `/usr/local/bin`, `/usr/bin`, `~/.local/bin`), since a
Rex server run as a systemd service has almost nothing on its PATH. A missing
one is said in the pane's bottom row, with what stops working: without `sh`,
transcript lookup is off, but the context of a bookmark whose transcript is
already known still shows (it reads the file). `list` returns every missing
one in `problems`, and where each of `curl`, `setsid` and `xdg-open` was
found in `programs`.

## Where bookmarks are kept

In `~/.local/state/agentwidgets/bookmarks.jsonl` (or
`$XDG_STATE_HOME/agentwidgets/`), one JSON object per line. They are kept
there, not in a repo, because a bookmark points into any session and should
outlive the repo it was made in. The XDG state folder is the place for data
like this that the user cares about but doesn't edit by hand. Every write
takes a lock (`bookmarks.jsonl.lock`), and edits and deletes read the file
again before changing it, so the key, the CLI and open panes can all write
at once without losing a bookmark. Set
`AGENTWIDGETS_BOOKMARKS` to use another file.

The last text you selected in each terminal is kept for 10 minutes in
`$XDG_RUNTIME_DIR/agentwidgets/selections.json`, which only you can read and
which is cleared when you log out. That is how the bookmark key knows what
you selected.

## Keys and how to change them

Installing the widgets adds two key bindings to Rex: <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>B</kbd>
(`bookmark`) and <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>Alt</kbd>+<kbd>B</kbd>
(`bookmarks_toggle`). They override whatever the Rex app binds to those keys.
To change them or turn them off, set this in `~/.config/rex/init.lua`
**before** `require("agentwidgets.plugins")`:

```lua
agentwidgets_bookmark_keys = { add = "ctrl+alt+b", toggle = false }  -- other keys
agentwidgets_bookmark_keys = false                                   -- no keys at all
```

Or remove them **after** the require, with `rex.unbind("ctrl+shift+b")` and
`rex.unbind("ctrl+shift+alt+b")`. Then run `rex config reload`. The actions
stay in the command palette either way.

## Limits

- Rex can't scroll a program's own screen. Claude Code draws on the
  alternate screen, so jumping to an open Claude pane focuses it but can't
  scroll to the message. The transcript view shows the message instead.
- **Claude Code is the only agent tested live.** Codex and Gemini support is
  built on the same resume records and checked only against recorded
  transcripts. Treat it as untested.
- Scrolling to a line works in programs that leave their output in the
  scrollback, such as a shell or a build. It needs a Rex app showing the pane.
- Selecting needs the Rex app. Rex learns the selection when the mouse
  selection ends, so selecting with the keyboard in copy mode doesn't count.
- Copying works through the Rex app's clipboard (OSC 52). For a moment, a
  one-line pane appears under the bookmarks pane while it copies.
