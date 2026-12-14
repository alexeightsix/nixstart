# The drawer: product and technical spec (v1 as built, v2 direction)

Status: written 2026-12-11, at commit 5e204aa. It describes v1 as built and
records what was learned. It is the reference for a v2 rewrite from first
principles.

Sources, in order of authority:
1. What the user asked for and complained about across the chat history.
2. The code and git log of `packages/drawer`.

Anything marked "(inferred)" is a reading of the code or transcript, not
something the user said.

---

## 1. Purpose and principles

The drawer is a side panel for chatting with Claude Code on the user's
NixOS/i3 desktop. `$mod+a` opens it. It is written in Rust with GPUI.

What the user wants from it, from their own requests:

- **Parity with Claude Code.** "make sure all the same things in cc work
  here...", "make sure MCP works", "i can connect any MCP", "make sure slash
  commands, skills everything works", "never happened in claude code...". A
  gap with the terminal Claude Code counts as a bug.
- **Subscription auth only.** "i want to use my existing claude sub (not pay
  per use)". Never pass `ANTHROPIC_API_KEY`. Pi was considered and rejected
  for Claude (see 5.7).
- **Keyboard and vim first.** The prompt must be real Vim ("can't we just use
  real neovim as a backend"), in a clean text area with no Vim chrome. The
  user asked for keys for most actions: tabs, resize, text size, search,
  rename, message navigation (j/k/yy/b).
- **Look.** "you are an APPLE senior designer". Translucent frosted glass,
  Rosé Pine colours, Inter for the interface, mono for code and the prompt.
  The user repeatedly flagged padding, wrapping and overflow bugs from
  screenshots. Polish matters.
- **Always there, never in the way.** It floats over every window, on every
  workspace. It never covers the i3 bar. Only one instance runs. Closing it
  (Ctrl+Q, i3 kill, `$mod+a`) hides it. It keeps running in the background
  ("when i close the AI window it should still run in the BG").
- **Multi-chat.** Tabs, history, rename, pin, fork, delete, export, and chats
  that persist across restarts ("typical agent stuff").
- **Tells you when it needs you.** Desktop notifications when Claude asks
  something. Working/waiting/done marks in the i3 bar, as for herdr, and on
  the tabs.
- **Clean code.** "DRY, EASY to MAINTAIN, EASY TO EXTEND". "the UI components
  should have no knowledge of anything about the app, they are DUMB". "all UI
  components should be abstracted out in their own pkg". "remove the
  assistant / logo stuff its bloat".
- **v2 direction (stated 2026-12-11):** a Rex server runs Claude, the drawer
  is a UI client to it, and libghostty is the renderer. See section 8.

---

## 2. Window, placement and i3

| Behaviour | Value / detail |
|---|---|
| Edge | Right edge of the area of the workspace shown on the primary output ("always shows in the primary monitor (not the laptop monitor)"; `i3::drawer_area`), or of the focused workspace's when no output is primary. Read once at start. The area stops at the bar, so the bar stays full width. Notification banners go on the same output. |
| Opening width | 50% of the workspace, until the user resizes it. After that, the saved width is used. |
| Width range | 25% to 100% (`MIN_PERCENT`, `MAX_PERCENT`). |
| Presets | 25 / 33 / 50 / 75 / 100% on the settings page. The current one is lit. |
| Resize | Drag the left edge. Ctrl+Shift+Left makes it 5% wider, Ctrl+Shift+Right 5% narrower (the edge moves the way the arrow points). |
| Height | The full workspace height (for example 1056 px on a 1080 screen with the bar). |
| Slide-in | From the right, 220 ms, `ease_out_quint`, replayed on every show. |
| Floating | `WindowKind::PopUp` (notification type), so i3 floats it. The i3 rule `for_window [class="^drawer$"] floating enable, sticky enable, border pixel 0` applies. |
| All workspaces | Sticky. Opened on workspace 1, it is still there on 2. |
| Cannot be moved | If i3 (for example `$mod`+drag) moves it, it snaps back within about 150 ms (`SETTLE`, checked every 50 ms). |
| Hide | `move scratchpad`. GPUI ends the app when its last window closes, so the window is never closed. |
| Show | `scratchpad show, sticky enable`, then resize and move into place. |
| Push mode | `$mod+Shift+a`: also sets `gaps right all set <width>` on all workspaces, so tiled windows make room. The gap is removed when it hides. If the drawer crashes while pushed, the gap stays (`i3-msg 'gaps right all set 0'`). |
| Single instance | Unix socket `$XDG_RUNTIME_DIR/drawer.sock`, mode 0600. Later starts send one line: `toggle`, `toggle-push`, `new-chat` or `attend`, then exit. The same socket takes JSON requests (section 11). |
| Normal mode on show | Every show sends `<C-\><C-n>` to Neovim ("when i toggle the sidebar it should always go back to normal mode"). |
| Reload | A header button saves, then re-executes `/proc/self/exe` in place. Sessions resume. A running turn is lost. |

CLI: `drawer` (toggle), `drawer --push` (toggle with push), `drawer --new`
(show, or new chat if shown), `drawer --attend` (show the chat that wants the
user: the first waiting, else the first unread, else just show), `drawer
ctl …` (any action or query on the running drawer, section 11).

i3 bindings (`home/desktop/wm/i3.nix`): `$mod+a`, `$mod+Shift+a`, `$mod+n`.
Launcher entry: "Drawer" (`makeDesktopItem`, icon `view-right-pane`).

---

## 3. Features (user-visible behaviour)

### 3.1 Tabs, chats, history, persistence

- **Tabs** show the open chats. Pinned tabs come first. The strip scrolls
  sideways with the wheel and brings a newly shown tab into view.
- **Tab marks**, the bar's colours: waiting on the user `󰝥` love (red);
  working `󰝦` gold with a pulsing ring; unread answer `󰝥` foam (blue).
- **New chat**: `+`, Ctrl+N or `$mod+n`. It starts in the folder of the chat
  on screen. Default title: "Chat N".
- **Title**: the first message's first line, cut to 32 chars plus "…", until
  Claude's own title arrives (`session_info_update`). A user rename wins over
  both (`named`).
- **Close**: `×`, Ctrl+W, or the menu. The chat stays in history; an empty
  one (no messages, no draft) is deleted instead. A pinned tab has no `×`
  and Ctrl+W leaves it alone. The last tab closes too, and a fresh chat
  takes its place, unless it is already empty: then closing does nothing.
- **Closing a busy tab** lets Claude finish the turn in the background. The
  session ends when the turn does. Otherwise closing ends the session.
- **Rename**: double-click the tab, Ctrl+R, the tab menu, or history. The
  title is edited in place in a Neovim buffer: Enter saves, Esc in normal mode
  cancels. Whitespace is collapsed and blank titles are ignored.
- **Reorder**: drag a tab onto another.
- **Pin**: tab menu or history. Pinned chats sort first in tabs and history.
- **Tab context menu** (right-click): Rename (Ctrl+R), Fork, Pin/Unpin,
  Export as markdown…, Close (Ctrl+W; hidden when pinned), Close tabs to
  the right / to the left (shown when there is an unpinned tab there), Close
  all tabs. Pinned tabs never close this way.
- **Fork**: copies the chat as "<title> (fork)", unpinned, with its own copy
  of the session (ACP `session/fork`). The original continues untouched.
  Verified: the fork remembered the earlier context.
- **History view** (`󰋚`): every chat, pinned first, then newest first. Each
  row shows "N messages · age". Actions are always visible (dimmed until
  hover): pin, fork, rename, export, delete. Esc returns to the chat.
- **Claude Code sessions**: history also lists Claude Code's stored sessions
  (from terminal use) that are not chats yet, with folder and date. Opening
  one creates a chat and replays its history (`session/load`).
- **Export**: zenity save dialog, default `~/<title>.md`. It writes markdown
  with "## You" and "## Claude" sections, thinking in `<details>`, plans as
  checklists, tools as code blocks, questions as quotes and errors.
- **Share**: not possible. Claude Code has no public share link over ACP or
  in its slash commands. The user said to skip it.
- **Delete**: removes the chat, its session and its Neovim buffer.
- **Persistence**: `$XDG_STATE_HOME/drawer/chats.json` (default
  `~/.local/state/drawer/`). It holds the chats (messages, draft, files,
  pin, session id, meta, folder, shell context, bookmarks), the active chat,
  the width as a fraction, and the text size. It is written 1 s after things
  settle, and on hide, via a temp file and rename. A file that does not parse
  is moved to `chats.json.bad`. Old field names load through serde aliases.
- **Per-chat folder**: a `󰉋` chip under the prompt opens a zenity folder
  picker. It can only be changed before the first message, because the
  session restarts there. The default is `~`.

### 3.2 The prompt (embedded Neovim)

- A real `nvim --embed --headless --clean -n -i NONE`, one for the whole
  drawer, with one buffer per chat (`chat-<id>`) plus `rename` and `search`
  buffers. Neovim's screen is never drawn. Only the text, caret and visual
  selection are drawn in the drawer's own text field.
- No mode label. The mode shows as the colour of the caret and the composer
  border: iris = insert, foam = normal, gold = visual or select, love =
  replace. Insert uses a bar caret; the other modes use a block. The search
  field's border shows the mode the same way.
- The prompt has a fixed height of 6 rem. Text scrolls inside it to keep the
  caret's line in view. It never grows.
- `clipboard=unnamedplus`: `y`/`p`/`P` use the system clipboard through
  xclip. `ttimeoutlen=0`, so Esc is immediate. `undolevels=1000`.
- A draft is kept per chat and restored into the buffer the first time the
  chat is shown after a start.
- If Neovim exits (for example `:q!`), a new one starts and each chat's draft
  is put back as it is shown.
- Switching chats keeps insert or normal mode. Showing the drawer always
  lands in normal mode.
- **Vim on or off, per chat** ("i should also be able to turn on and off vim
  mode somewhere", "PER instance"): the `vim` chip under the prompt (3.7) or
  `vim {chat, on}`. On by default; saved with the chat. Off, the chat's
  buffer (and the rename and search fields while over it) stays in insert
  mode as a plain text field: Esc does nothing in the prompt (it stops a busy
  turn instead, 4.2) and cancels in rename and search, and anything that ends
  in normal mode goes straight back to insert (a `ModeChanged` autocmd).
  Neovim is still underneath, so insert-mode keys still work.

| Key (Neovim) | Effect |
|---|---|
| Enter | New line. It never sends. |
| Ctrl+Enter (normal or insert) | Send. |
| `:q`, `:qa`, `:quit`, `:qall` | Hide the drawer. |
| Ctrl+V (insert) | Paste the clipboard text (`<C-r><C-o>+`). The drawer intercepts it first when the clipboard holds files or an image (3.8). |
| Ctrl+A (insert) | Select all ("when i do ctrl+a it pastes text": vim's own Ctrl+A inserts the last typed text). With vim on it is visual mode (`<Esc>ggVG`); with vim off, select mode (`<C-g>`), so typing replaces it. Select mode is drawn as visual mode. |
| Everything else | Neovim, unmodified (counts, operators, text objects, undo, registers, macros, visual mode). |
| Rename/search buffer: Enter | Save / step the search. Esc in insert mode goes to normal mode, as in the prompt; Esc in normal mode cancels. With vim off, Esc cancels at once. |

History: v1 started with a hand-written `vim.rs` of about 25 commands. The
user asked how it was done ("it includes all the vim keybinds?"), then
"can't we just use real neovim as a backend". It was replaced. Zed's vim mode
could not be extracted: it is tied to Zed's editor and a newer GPUI.

### 3.3 Sending, queueing, stopping

- The prompt box sits 12 px under the conversation ("add spacing between
  the bottom chat window and text area").

- The send button sends when there is text or a file. While Claude works, a
  written prompt is still sent: it joins the running turn ("i want to be able
  to send stuff even though its working like claude"). While Claude works a
  red stop button shows beside send ("i should be able to interupt the agent
  by pressing a BTN"); it used to be the send button itself, and only with
  an empty prompt.
- Esc in normal mode while busy stops the turn. The first Esc only leaves
  insert mode.
- "Thinking…" shows while busy until the first text or thought arrives,
  unless Claude is waiting on the user.
- The conversation follows new output only while scrolled to within 48 px of
  the bottom. Scrolled up, it stays put.

### 3.4 Conversation rendering

- **User messages**: an iris bubble with plain, selectable text, plus
  attachments (images as 120 px thumbnails, other files as chips, sounds as
  play chips).
- **Agent messages**: in a bubble for contrast ("add some contrast on the
  agent messages / add a bubble"), rendered as markdown:
  - headings, paragraphs, lists (nested), quotes, rules;
  - bold, italic, strikethrough, inline code, links;
  - tables as aligned columns;
  - code blocks with syntax colours (syntect plus bat's grammars via
    two-face, in Rosé Pine colours), a language label and a copy button. 23
    languages are covered by a test, including TS, JS, Rust, PHP, Go, Python,
    Nix, shell, SQL, Java, C/C++, Kotlin and Swift.
  - Bare `http(s)://` URLs are linked too. Links are underlined, show a
    pointing-hand cursor on hover, and open on a click that selected nothing.
  - **Links to tabs** ("make it so tab names in the chat are hyper linked and
    when i click them it goes to that tab"): a `drawer://chat/N` link opens
    chat N (`open {chat}`) instead of the browser. Every chat's Claude is told
    to write chat names that way (11.5). `SelectableText::on_link` takes the
    click; without a handler links go to `cx.open_url`.
- **Thinking**: one line, "Thinking" plus the first line in italics. A click
  expands it.
- **Plans** (ACP `plan`): a checklist with pending, in-progress and
  completed entries. There is one plan card per turn, updated in place.
- **Todo list sidebar**: the chat's latest plan (`Chat::todo`) as a sidebar
  beside the conversation, inside each pane, while any entry is not
  completed. It began as a floating card ("add a todo list component, should
  be floating somewhere"); then "make it a sidebar inside the agent window on
  the right or left", "i can expand/collapse it and the collapsed view shows
  progress", and "there should be more contrast between the agent and todo
  list" (it shared the bubbles' overlay colour).
  - On the right by default; a button moves it left and back. 240 px wide,
    on the darkest theme colour with an iris edge, scrolling when long.
  - Collapsed, a 36 px strip: a check icon, "done/total" and a bar filling
    from the bottom; a click expands it. Side and collapsed are drawer-wide
    and saved (`todo_left`, `todo_collapsed`); `todo_sidebar {collapsed?,
    left?}` sets them, `state.todo_sidebar` reads them.
  - **Editing** ("I can also edit the plan in real time, any edits
    automatically get sent as a prompt to the working agent saying hey this
    was changed (diff only)"): the edit button (or `start_todo_edit`) opens
    the list in a Neovim buffer (`todo`) as checkbox lines, `- [ ]` pending,
    `- [~]` in progress, `- [x]` done, with the chat's vim setting.
    Ctrl+Enter saves; Esc in normal mode (any Esc without vim) cancels. On
    save the list is set and the chat is sent only what changed (`+ added`,
    `- removed`, `~ step: pending → completed`; a reworded step is a removal
    and an addition), as a user message that joins a running turn
    (`todo::diff`, `edit_todo {items}` does the same through the API).
  - Claude Code's own todo tool is not offered to these sessions, so Claude
    fills the list through `drawer ctl todo` (11.2), told to in its prompt
    (11.5). The list is a `Message::Plan`, so it is saved and survives
    restarts; `state.chat.todo` reads it back.
- **Tool cards**: an icon by kind (execute 󰆍, edit/delete/move 󰏫, read 󰈙,
  search 󰍉, fetch 󰖟, think 󰋗, other 󰒓), the title, and the input on one
  line (truncated, at most 400 chars).
  - Collapsed, a card shows the first output line plus "N more lines", or
    "running…".
  - A click on the header expands it to the whole output, which scrolls
    within 320 px.
  - Failed calls are drawn in love (red).
  - Edits show a diff: one hunk from the first to the last change, with one
    line of context, red/green backgrounds and syntax colours taken from the
    file extension ("should be rust colors"). Collapsed cards show 12 diff
    lines.
  - Tool input and output text are selectable ("i cant select tool output").
- **Subagents**: tool calls with `parentToolUseId` are not drawn on their
  own. They are listed as steps inside their Task card. A subagent's own text
  and thinking are dropped; its result arrives as the Task's output.
- **Permissions** (`session/request_permission`): the card shows the whole
  command on its own lines, "Allow this?", and one pill per choice from
  Claude ("1  Yes", "2  Always", "3  No"). Allow-once is the lit pill.
  Answering clears the buttons. Any pending approval is cleared when the turn
  ends.
- **Plan approval** (ExitPlanMode): the card body is the plan, rendered as
  markdown (from `rawInput.plan`), with "Start on this plan?" and the
  choices.
- **Questions** (AskUserQuestion via `elicitation/create`): a card with the
  message and one row of option pills per field. Option descriptions go one
  per line. Fields are single or multi select. A free-text "Other" field is
  answered with whatever is typed in the prompt (the prompt is then cleared).
  Answer and Skip buttons. The answered card shows a summary ("A · B",
  "Skipped", "No answer"). An unanswered question becomes "Not answered" when
  the turn ends.
- **Errors**: red text in the conversation: agent failed to start, turn
  error, process died mid-turn (with the last 5 stderr lines), "Could not
  continue the earlier session; this is a new one."
- **Scrolling**: the wheel works (it needed a GPUI patch, see 7.3). There is
  a scrollbar you can click and drag. Up/Down scroll by 60 px unless the caret
  is inside a multi-line prompt (not on its first or last line).
  PageUp/PageDown scroll by 90% of the height.
- **Filters** ("each component... should be filterable to remove noise",
  "add filters at the top of the chat, eg: i only want to see tool calls"):
  a row at the top of the chat: "Show", then "All" (`󰈲`) and a chip per
  kind the chat has, each with an icon and its count: `󰀄` You, `󰚩` Claude,
  `󰛨` Thinking, `󰋗` Questions, `󰒓` Tools, `󰅚` Errors ("just make sure
  they have icons and it's clear"). A picked chip is lit with an iris icon.
  A click adds the kind to those shown or takes it away; "All" clears the
  filter. A chip dragged onto another takes its place ("i should be able to
  re-arange the filter tabs by draggin"); the order is the drawer's, saved
  (`filter_order`), for every chat: `move_filter {kind, to}`,
  `state.filter_order`. Saved per
  chat (`Chat::filter`, kind names as the API's `kind`); `filter {chat?,
  kinds}`; `state.chat.filter`. A change re-measures the list.
- **The plan is not in the conversation** ("never echo the plan twice in the
  chat as it's already in the sidebar"): plan messages show only in the
  todo sidebar, so the filters have no Plan chip.
- **Plan times** ("the plan should have "ago" things next to each item"):
  each step keeps `updated` (Unix seconds), the time its text or status last
  changed; an unchanged step keeps its old time when a new plan comes. The
  sidebar shows it as "5m ago" on the right of each step.
- **Images open whole** ("clicking a thumbnail in the chat should expand
  it"): a click on a thumbnail (sent, or attached in the prompt) shows the
  image fitted over the drawer on a dark backdrop with its name; a click or
  Esc closes it. Action `view_image {path?}`.
- **Back to the bottom** ("when im half way scrolled (not touching the
  bottom) i should see an arrow btn somewhere to quickly go down"): scrolled
  up 48 px or more (`Chat::scrolled_up`, the same test that stops following
  new output), a round 󰁅 button shows at the bottom right of the
  conversation; a click scrolls to the newest output.
- **The todo sidebar runs the whole height** ("the text area should not
  expand past the right sidebar"): it sits beside the conversation and the
  prompt together, in the focused pane and in the others.
- **Performance** ("fix: improve scrolling perf, all PERF it seems slow"):
  the conversation is a virtual list (`gpui::list` over `Chat::scroll`, a
  `ListState` aligned to the bottom), so a frame builds only the messages in
  view, not all of them. Each frame the list's item count is brought in line
  with the messages shown (plus the thinking line) by splicing its tail, so
  the heights already measured are kept. A subagent's steps are found per
  Task card (`steps`), not rebuilt for the whole chat each frame. Markdown
  and diff colours stay memoised and the caches are swept once per frame.
  The scrollbar takes anything that implements `ui::ScrollState`
  (`ScrollHandle` or `ListState`).

### 3.5 Completions: `/` commands and `@` files

- A prompt of `/word` with no space lists matching commands and skills from
  `available_commands_update`. Prefix matches come first. Each shows
  "/name · first line of its description".
- `@query` under the caret lists files of the chat's folder: `git ls-files
  --cached --others --exclude-standard`, or else a walk that skips hidden
  folders, capped at 50,000 files.
  - The list is built once per folder, off the UI thread.
  - Ranking: the query in the file name as a prefix, then anywhere in the
    name, then anywhere in the path; shorter paths first.
- `@/…` and `@~/…` browse the whole filesystem one folder at a time ("should
  see entire FS"). Folders end in `/` and stay open for their entries. Hidden
  entries show once the typed part starts with `.`.
- The menu above the composer shows 8 items. Up/Down pick, Tab or a click
  writes the pick in. The caret lands right after the inserted text, in
  insert mode (`Drawer.replace`). A trailing space ends a file mention.

### 3.6 `!` shell commands

- `!cmd` sent from the prompt runs `sh -c cmd` in the chat's folder, with
  stdin from /dev/null, and does not go to Claude straight away.
- It shows as an execute card ("shell-N") with stdout and stderr, and
  completed or failed status.
- Its output (up to 30,000 chars) is kept as
  `<bash-input>…</bash-input>\n<bash-stdout>…</bash-stdout>` and sent ahead of
  the next message, as Claude Code does.

### 3.7 Settings chips (under the prompt)

- Model (shown as the model actually answering, for example "Opus 5.5"),
  effort and mode. Each opens a menu of the session's `configOptions`
  (`session/set_config_option`). The session confirms with a new config.
- Alt+M cycles the permission mode, standing in for Claude Code's Shift+Tab,
  which the user gave to tabs.
- A "Claude" chip shows while the session starts.
- The folder chip is described in 3.1.
- A `vim` chip, lit while vim editing is on for the chat; a click toggles it
  (3.2).

### 3.8 Attachments: paste, drag and drop, images, audio

- Ctrl+V in insert mode: if the clipboard has `text/uri-list` (copied files)
  or an `image/*` target, they are attached. A pasted image is saved to
  `~/.local/state/drawer/pasted/<ms>.<ext>`. Text falls through to Neovim.
- Files dropped anywhere on the drawer are attached (X11 XDND,
  `ExternalPaths`).
- Pending attachments show above the prompt: image thumbnails (56 px) with a
  remove button, file chips, and audio chips.
- Sending: images go inline as base64, scaled to at most 1568 px on the long
  edge if larger, or if over 3.5 MB (PNG, or JPEG for JPEG). Other files go
  as `resource_link` `file://` URIs for Claude to open.
- A message of files alone (no text) can be sent.
- Audio (wav, mp3, ogg, flac, m4a, opus) has play/stop via `pw-play`. The
  button resets when playback ends.

### 3.9 Search (Ctrl+F)

- Ctrl+F or the `󰍉` header icon opens a field over the conversation (a
  Neovim single-line buffer). It is case-insensitive over each message's
  copy text.
- It jumps to the newest match. Enter goes to older matches and Shift+Enter
  to newer ones (wrapping). The up/down buttons do the same. It shows "n of
  N" or "No matches". `×` closes it. Esc works as in the prompt ("make it so
  the text input has the same vim mode"): the first leaves insert mode, one
  in normal mode closes the search. The border shows the mode (3.2).
- Matching messages are tinted, the current one more strongly. The whole
  message is tinted, not the words (a known shortcut).

### 3.10 Selection, copy, toast

- Drag over message text to select it. Ctrl+C copies the selection (without
  one, Ctrl+C goes to Neovim). Double-click selects the whole block
  (paragraph or code block). A selection cannot span blocks.
- A round copy badge on each message's corner copies the whole message and
  turns into a check for 1.5 s.
- Code blocks have their own copy button.
- A toast, "Copied to the clipboard", shows over the composer for 1.5 s on
  every copy ("i should get some toast or indication").
- Message right-click menu: Copy (only with a selection; Ctrl+C), Copy
  message, Retry and Edit (user messages only), Search in chat (Ctrl+F). Esc
  or a click elsewhere closes it.
- What "copy message" copies: user text plus file paths; agent or thought
  text; the plan as a list; a tool's input and output; a question plus its
  answer; error text.

### 3.11 Message navigation and notes (normal mode)

The user asked for this as "y (up)" / "y/j". It was built as k/j, since `y`
is yank (see 9).

| Key | Effect |
|---|---|
| `k` on the prompt's first line (normal mode) | Picks the last message, outlines it in iris and scrolls to it. |
| `k` / Up | Previous message. |
| `j` / Down | Next message. Past the last one it returns to the prompt. |
| `g` | First message. |
| `G` | Last message. |
| `yy` | Copies the picked message, with the toast. |
| `b` | Toggles the picked message as a note (toast "Saved to notes" / "Removed from notes"). Notes get a faint iris outline. |
| Esc | Back to the prompt. |
| `i` / `a` / `o` | Back to the prompt, and the key goes on to Neovim, so it enters insert mode. |
| Anything else | Ignored while a message is picked. |

- Subagent steps are hidden, so positions in the list are not message
  indices. `Chat::shown()` maps between them. Search had a bug from this
  (fixed in 5e204aa).
- Notes are stored per chat as message indices (`bookmarks`) and persisted.
  The footer shows "󰃀 N notes". Clicking it lists them by their first line.
  Clicking one jumps to its message.
- Clicking in the prompt does not un-pick the message. Use Esc or `i`.

### 3.12 Retry and Edit (rewind)

- Both are in a user message's right-click menu. Both cancel a running turn,
  truncate the chat at that message, and rewind the session to before it
  (`_session/rewind` to the message's cursor).
- Retry resends the same text and files. Edit puts the text back in the
  prompt (insert mode) and restores its files.
- The first user message has no cursor. Retrying it starts a new session
  instead.
- Messages sent before rewind support existed (no stored cursor) cannot be
  retried, apart from the first. This shows an error message.
- Rewind only touches the conversation. File changes are not undone (Claude
  Code's `/rewind` can restore code; this cannot).

### 3.13 Header

Left to right: tabs; new chat `󰐕`; search `󰍉` (lit when open); history
`󰋚` (lit when open); settings `󰒓` (lit when open); reload `󰑓`; close/hide
`󰅖`.

The tab bar ("tabs on the side or bottom or right side") goes on the top
(default), bottom, left or right edge (`TabSide`, saved; action `tab_bar
{side?, collapsed?}`, `state.tab_side`, `state.tabs_collapsed`).
- On the left or right it is a sidebar like herdr's ("make the sidebar look
  more like herdr (icons on left)"), 220 px: a header ("Chats", new chat
  `󰐕`, fold `󰄽`/`󰄾`), the tabs as full-width rows with their mark on the
  left (a dim dot when idle), and the buttons wrapped at the foot. Every row
  has the same 18 px close (or pin) button at its right; a long title is cut
  off ("all the close btns... aligned same size and the tab text just cuts
  off").
- Folded ("an icon to collapse the tab bar"), the sidebar is a 44 px strip
  of marks, with fold and new chat above and the buttons stacked below.
- Tabs show plan progress ("the tabs should also show plan completion"):
  "done/total" after the title while the chat has a plan, foam when all done.

The settings page (`󰒓` in the tab bar, `toggle_settings`; "font size, tab
pos, zoom should be in a settings page") holds the width presets
25/33/50/75/100 % ("allow me to set the viewport to 100%"), the text size,
the background's opacity ("control transparency settings in settings",
"25->100% range": − and + by 5, presets 25/50/75/100, and the current
value, which resets it to 85; saved; `opacity {percent}`, `state.opacity`),
the tab bar's edge, and whether a side bar shows names or marks. The
position button, the presets and the text-size chips left the tab bar for
it, so it has: tabs, new chat, search, history, settings, reload, close. Its icons are 8 px apart ("add spacing between the icons in the tab
bar").

Text size: the GPUI rem size, default 16 px, range 12–24. Ctrl+= or Ctrl++
and Ctrl+- change it by 1. Ctrl+0 resets it. It is saved.

### 3.14 Footer (under the composer)

- **Usage line** (after the first usage update):
  - a context meter, "NN% of 1M" (iris, gold above 70%, love above 90%);
  - tokens in 󰁝 and out 󰁅, summed over the chat's turns (input counts
    cached reads and writes);
  - the plan's 5h and 7d limits as small meters.
  - The CLI's list-price cost is never shown: it is not a charge on the
    subscription.
- **Activity line**:
  - "<Mode> mode on" when the mode is not `default` (for example "Auto mode
    on");
  - "N shells": running `execute` tools;
  - "N subagents: name, name": running Task/think tools with steps;
  - MCP servers as "First, +N more". It is gold when any server is not
    connected. A click opens the list with a check for connected servers, and
    "sign in with /mcp in a terminal" for those that need auth.
  - "N notes".
  - "N skills", always: the skills loaded into new chats' base prompts. A
    click opens the list of every skill there is (the drawer's own, then
    each `SKILL.md` under `~/.claude/skills`, two folders deep, by its
    frontmatter `name`), ticked if loaded; a click on one loads or drops it
    (`skill {name, loaded}`). See 11.5.
- The lines wrap on a narrow drawer instead of overflowing.
- MCP status comes from `claude mcp list` (with `ANTHROPIC_API_KEY`
  removed), run at start and every 300 s. It is global, not per chat. Names
  are shortened: "claude.ai Gmail" becomes "Gmail", "plugin:figma:figma"
  becomes "figma".

### 3.15 Notifications and the status bar

- **Notifications are the drawer's own** ("do not use the linux notify
  thingy, let's make our own... make it look nice apple style";
  `src/drawer/notice.rs`). notify-send and libnotify are gone.
  - Every permission request or question (urgent) and every finished turn
    plays a sound and goes in the queue, never for a turn an agent started
    through the control API (a `send`, `retry` or `edit` over the socket
    marks the chat quiet; one from the user clears it).
  - **Sound** ("ring a notification sound when asking for or done"):
    `pw-play` of the freedesktop theme's `message-new-instant.oga` (asks) or
    `complete.oga` (done), from `DRAWER_SOUNDS` (set by the Nix wrapper).
  - **Banner**, only while the drawer is hidden: a 380×96 popup window
    (`WindowKind::PopUp`, class `drawer-notice`, which i3 floats, keeps
    sticky and never focuses, and picom blurs) at the top right of the
    focused workspace, stacking under any still shown. It looks like a macOS
    banner: an 18 px rounded glass card, a rounded-square app icon (iris, or
    love when it asks), the chat's title in semibold, "asks"/"done", and two
    lines of body. It slides and fades in. A click shows the drawer on that
    chat and dismisses it. It goes by itself after 6 s, or 20 s when it asks.
  - **Queue** ("whenever there's a notification it also gets pushed to a
    notification queue... dont show me the queue just build it out"): the
    last 200, saved; the `notifications {since?}` query reads them,
    `clear_notifications` empties it, `state.notifications` is the count.
    No UI yet.
  - While the drawer is open, a chat off screen also gets its tab's unread
    or waiting mark. A finished turn off screen marks the chat unread.
- **Bar**: the drawer writes `$XDG_RUNTIME_DIR/drawer-status.json`,
  `{"waiting":n,"unread":n,"working":n}`, whenever the counts change.
  - The i3status-rust custom block `drawer-status` polls it every 0.5 s. It
    is hidden when empty or when no `drawer` process runs.
  - It uses the same marks as herdr's block (red waiting, blue done, pulsing
    gold working) with a `󰚩` prefix.
  - A click runs `drawer --attend`.

### 3.16 Sudo

- Claude is told (system prompt append) to run elevated commands as
  `sudo -A`.
- `SUDO_ASKPASS` points at a zenity password dialog, so the agent never sees
  the password. Each sudo command still needs an Allow.
- "if i already added my sudo pw dont re-prompt": sudo's timestamp is global
  for the user (`Defaults:<user> timestamp_type=global` in
  `system/core/users.nix`), so a password typed once covers every chat and
  shell for sudo's few minutes, not just the one terminal-less process.
- "dont ask me again": the dialog has a "Don't ask me again" choice that
  keeps the password in the keyring (`secret-tool`, service `drawer-sudo`).
  The askpass answers from the keyring after that. If sudo asks again within
  3 seconds of a stored answer (the password changed), the stored one is
  cleared and the dialog shows.
- "ensure when building we dont lock up the CPU": the Nix daemon runs builds
  at idle CPU and IO priority (`nix.daemonCPUSchedPolicy` and
  `daemonIOSchedClass = "idle"` in `system/nix/settings.nix`).
- The agent must never get passwordless root.

---

### 3.17 Panes (tmux-style splits)

"now add split window support", "i should be able to split panes like
tmux", "see two agents side bar side or in a grid", "using my tmux-like
keybinds in my nix config, pls see herdr/tmux/ghostty".

- Panes are rows of chats (`Drawer.panes`, saved): splitting right adds a
  column to the focused pane's row, splitting down adds a row under it, so
  both together make a grid. Each pane has a slim title line; the focused
  one is outlined in iris.
- The focused pane is the chat on screen (`active`): it alone has the
  prompt (one Neovim buffer is shown at a time), search, menus and footer.
  Every other pane shows its conversation, its todo list and its draft as
  static text. A click anywhere in one focuses it; a press on its text
  focuses it and starts the selection; a right-click focuses it and opens
  the menu. Selection, search tints, the picked message and the copied
  badge belong to the focused pane only.
- A split makes a new chat (in the focused chat's folder). Opening a chat
  that has a pane focuses that pane; opening any other (a tab, Ctrl+1…9,
  `open`) puts it in the focused pane's place, as tmux and Ghostty do with
  windows. Closing a tab drops its pane; closing a pane keeps the tab.
- Zoom shows the focused pane alone until zoomed again.
- Keys (4.2) follow the user's Ghostty bindings
  (`home/desktop/apps/ghostty.nix`, after `home/shell/tmux.nix`): prefix
  Ctrl+B, then `%` split right, `"` split down, `x` close the pane, `z`
  zoom, `h/j/k/l` focus, `r` rename the tab; bare Ctrl+h/j/k/l also focus while there is more
  than one pane, as vim-tmux-navigator does. Ctrl+B Ctrl+B sends Neovim its
  own Ctrl+B.
- **Closing asks first** ("a close confirm dialog when ctrl+x"): Ctrl+B x
  shows "Close the pane of "…"?" over the drawer; y or Enter closes it, any
  other key (or No) keeps it, as tmux's `kill-pane? (y/n)`. The API's
  `close_pane` does not ask.
- **Resizing** ("i should be able to click and drag borders to resize
  windows exacly"): the 6 px strips between panes and between rows are the
  gaps, and dragging one moves it to the pointer exactly: the pane before it
  ends where the pointer is, and only the pane after it gives or takes room
  (`reshare`), down to 8% each. Sizes are weights, saved: `pane_widths` by
  chat within its row, `row_heights` by a row's first chat (closing that
  pane resets its row's height; a `shortcut:`). A drag runs the same
  `resize_pane {chat?, width?, height?}` action the API has (shares from 0
  to 1); `state.pane_sizes` gives each row's height and its panes' widths.
- The markdown and diff caches are swept once a frame, after every pane, so
  two panes do not evict each other's parsed messages.
- API: `split {down?}`, `close_pane {chat?}`, `focus_pane {to}`,
  `zoom_pane`; `state.panes` (row by row) and `state.zoomed`.

## 4. Key bindings (complete)

### 4.1 Global (i3 and the bar)

| Key | Effect |
|---|---|
| `$mod+a` | Show, or hide if shown. |
| `$mod+Shift+a` | The same, with tiled windows pushed aside. |
| `$mod+n` | Show, or start a new chat if shown. |
| Bar block click / notification click | Show the chat that wants the user. |

### 4.2 Drawer keys (handled before Neovim)

| Key | Condition | Effect |
|---|---|---|
| Ctrl+Q | always | Hide (never quit). |
| Ctrl+N | | New chat. |
| Ctrl+W | tab not pinned, not the last | Close the tab. This takes the key from Neovim's insert-mode delete-word. |
| Ctrl+R | not renaming | Rename the active tab. This takes the key from Neovim's redo. |
| Ctrl+Tab / Shift+Tab | | Next tab (wraps). |
| Ctrl+Shift+Tab | | Previous tab. |
| Ctrl+1 … Ctrl+8 | | Tab N in strip order (pinned first). |
| Ctrl+9 | | Last tab. |
| Ctrl+F | not renaming | Toggle search. |
| Ctrl+C | a mouse selection exists | Copy it (else the key goes to Neovim). |
| Ctrl+Shift+Left / Ctrl+Shift+Right | | Width +5% / −5%. With Shift, so Ctrl+Left/Right stay Neovim's word jumps. |
| Ctrl+Up / Ctrl+Down | chat view | The messages sent in this chat back in the prompt, older / newer, as a shell's history; past the newest, the draft typed before ("ctrl+up should show latest msgs i put in text", "same for ctrl down"). Action `recall {chat?, by}`. |
| Ctrl+B, then `%` / `"` / `x` / `z` / `h` `j` `k` `l` / `r` | chat view | Split right / split down / close the pane, after a y/n confirm / zoom / focus a pane / rename the tab (3.17). Ctrl+B Ctrl+B is Neovim's Ctrl+B. |
| Ctrl+H / Ctrl+J / Ctrl+K / Ctrl+L | more than one pane | Focus the pane left / below / above / right. This takes the keys from Neovim's insert-mode backspace, newline, digraph and redraw while split. |
| Ctrl+= / Ctrl++ / Ctrl+- / Ctrl+0 | | Text size +1 / −1 / reset to 16. |
| Ctrl+V | chat view, insert mode, clipboard has files or an image | Attach them. Otherwise Neovim pastes. |
| Alt+M | | Cycle the permission mode. |
| Esc | a context menu is open | Close it. |
| Enter / Shift+Enter | search open | Older match / newer match. Esc goes to Neovim (3.9). |
| Esc | normal mode (or any mode with vim off), chat busy | Stop the turn. |
| 1–9 | empty prompt, a permission waiting | Pick choice N. This applies in insert mode too (inferred from code). |
| Enter | empty prompt, a permission waiting | Allow once (or the first choice). |
| Up / Down / Tab | completion menu open | Move / write the pick in. |
| Up / Down | caret on the first or last prompt line | Scroll by 60 px. |
| PageUp / PageDown | | Scroll by 90% of the view. |
| Esc | history view | Back to the chat. |
| j / k / g / G / yy / b / i / a / o | normal mode (3.11) | Message navigation. |
| Super+anything | | Never reaches Neovim (it belongs to i3). |

### 4.3 Mouse

- **Tabs**: click selects; double-click renames; right-click opens the menu;
  drag reorders; `×` closes; `󰐃` on a pinned tab unpins; the wheel scrolls
  the strip.
- **Left edge**: drag to resize.
- **Messages**:
  - drag selects text; double-click selects the block;
  - click a link to open it;
  - right-click opens the menu; the corner badge copies.
- **Cards**: a tool card header or a thought expands. Permission and question
  pills answer.
- **Scrollbar**: click or drag.
- **Composer**:
  - the chips open menus; the folder chip picks a folder;
  - the send button sends (it joins a running turn); the stop button beside
    it, shown while Claude works, stops the turn;
  - `×` removes an attachment; ▶/■ plays or stops audio.
- **Footer**: MCP and notes open their lists.
- **History**: a row opens its chat; the icons pin, fork, rename, export and
  delete.

---

## 5. Claude Code / ACP integration (facts learned)

### 5.1 Backend history

1. **UI only**: first, no agent.
2. **`claude -p --input-format stream-json --output-format stream-json
   --verbose --include-partial-messages`**, written by a subagent.
   - Permission prompts need `--permission-prompt-tool stdio
     --permission-prompts host`. Then `control_request` messages with subtype
     `can_use_tool` arrive. The reply is `{"type":"control_response",
     "response":{"subtype":"success","request_id":…,"response":{"behavior":
     "allow","updatedInput":…}}}`.
   - Interrupt is a `control_request` with subtype `interrupt`.
   - The `result` line has `usage` and `modelUsage.<model>.contextWindow`.
   - It was replaced when the user asked for "some open source solution that
     bakes all the edge cases in".
3. **ACP via `claude-agent-acp` 0.112.0** (nixpkgs renamed it from
   `claude-code-acp`). This is what is built now.
   - It is a Node process on the Claude Agent SDK. It may bundle a different
     Claude Code version than the installed CLI (2.1.336).

Alternatives offered at that point:
- Claude Code's own TUI in a terminal inside the drawer;
- CodeCompanion.nvim as an ACP client;
- Zed's panel, which cannot be embedded.

The user chose ACP with the GPUI UI kept. v2 returns to "the real TUI" via
Rex (section 8).

### 5.2 Process and handshake

- One adapter process per chat. It starts when the chat is first shown, not
  on the first message.
  - JSON-RPC 2.0, newline-delimited, over stdio.
  - `ANTHROPIC_API_KEY` is removed from the environment. The cwd is the chat's
    folder.
- `initialize {protocolVersion: 1, clientCapabilities}` with:
  ```json
  { "elicitation": { "form": {} },
    "session": { "cursors": {} },
    "_meta": { "jetbrains": { "air": { "version": 1, "capabilities": ["sessionRewind"] } } } }
  ```
  No `fs` and no `terminal` capability. Agent requests for those get JSON-RPC
  error -32601.
- The `initialize` result: `loadSession: true`; promptCapabilities image and
  embeddedContext; sessionCapabilities list, resume, fork, close, delete and
  title; `authMethods: []`.
- Opening the session: `session/new`, `session/resume`, `session/load` (a
  replay, for sessions from elsewhere) or `session/fork`. Params:
  ```json
  { "cwd": "...", "mcpServers": [],
    "_meta": { "systemPrompt": { "append": "<drawer system prompt>" },
               "claudeCode": { "options": { "extraArgs": { "chrome": null } } } } }
  ```
  - The system prompt tells Claude it runs in a desktop drawer, with no
    terminal for sudo, and to use `sudo -A`.
  - `extraArgs.chrome: null` is `--chrome`. Without it the Chrome tools do
    not load.
- **Resume fallback**: if resume fails, a new session opens and the chat shows
  "Could not continue the earlier session; this is a new one."
- **Claude Code stores a session only once it has a message.** A chat that
  is still empty must not resume; it starts afresh (the fix in 760d33d).
- Session calls made before the session id is known are queued and flushed
  when it arrives.
- `session/new` returns `modes` and `configOptions`:
  - modes: currentModeId `auto`; available `default` ("Manual"),
    `acceptEdits`, `plan`, `auto`, `bypassPermissions`;
  - model: default, opus, fable, sonnet, haiku…;
  - effort: low … max;
  - `ultracode`;
  - `mode`.
  - The drawer shows the `select`-type options as chips. The
    `ANTHROPIC_MODEL` env var also sets the model.

### 5.3 Prompting and turns

- `session/prompt {prompt: [text, image(base64), resource_link…]}`.
- The result is `{stopReason, usage:{inputTokens, outputTokens,
  cachedReadTokens, cachedWriteTokens, totalTokens}, _meta.quota…}`.
- **Queueing**: a prompt sent mid-turn is merged into the running turn. The
  earlier prompt's response comes back first with zero usage. The drawer
  tracks the outstanding prompt ids and ends the turn when the last one
  answers, summing usage.
- `session/cancel` is a notification. The turn ends with stopReason
  `cancelled`.

### 5.4 `session/update` kinds handled

- `agent_message_chunk` and `agent_thought_chunk`: dropped when
  `_meta.claudeCode.parentToolUseId` is set (subagent text).
- `user_message_chunk` (replay, with `messageId`; its cursor is
  `before:<messageId>`).
- `tool_call` / `tool_call_update`:
  - `toolCallId`, `title`, `kind`, `status`, `content` (text or `diff` with
    `path`/`oldText`/`newText`) and `rawInput`;
  - output comes from `_meta.claudeCode.toolResponse.stdout`/`stderr`, else
    the content text, else `rawOutput`. `noOutputExpected` shows as "done";
  - `_meta.claudeCode.parentToolUseId` is the subagent parent;
  - `rawInput.plan` is the ExitPlanMode plan.
- `plan {entries:[{content, priority, status}]}`.
- `available_commands_update {availableCommands:[{name, description,
  input}]}`.
- `usage_update`: `used` and `size` (the context window), `cost` (ignored),
  `_meta._claude/model`, and
  `_meta._claude/rateLimit.unifiedWindows.{five_hour,seven_day}.utilization`.
- `session_info_update {title}` and `config_option_update`.
- `cursor_update {cursorId}`. It arrives once the user's latest message is
  stored and is attached to the newest user message that has no cursor.

### 5.5 Agent → client requests

- `session/request_permission {toolCall, options:[{optionId, name, kind:
  allow_once|allow_always|reject_once|reject_always}]}`. The reply is
  `{outcome:{outcome:"selected", optionId}}` or `{outcome:"cancelled"}`.
- "Always" is saved as a real Claude Code rule.
- In `auto` mode, simple commands run without a request.
- `elicitation/create` (when `mode != "url"`) is enabled by the `elicitation:
  {form:{}}` capability. Params: `{mode:"form", sessionId, toolCallId,
  message, requestedSchema:{properties:{…}}}`. Properties:
  - `question_N: {type:"string", title, description?, oneOf:[{const, title,
    description}]}`;
  - or a multi-select `{type:"array", items:{anyOf:[…]}}`;
  - `question_N_custom: {type:"string", title:"Other"}` for free text;
  - plain `enum` (as MCP servers may send) is parsed too;
  - keys come sorted (serde_json Map is a BTreeMap).
  - The reply is `{action:"accept", content:{key: value|[values]}}`,
    `{action:"decline"}` or `{action:"cancel"}`.

### 5.6 Sessions: list, load, resume, fork, rewind

- `session/list {cursor?}` lists stored sessions
  (`sessionId, cwd, title, updatedAt`), paged by `nextCursor`. The drawer
  runs a short-lived adapter for it, at most 20 pages, off the UI thread,
  each time history opens.
- `session/load` replays history as `user_message_chunk` and the other
  updates. `session/resume` continues without a replay. `session/fork` copies
  the session.
- **Rewind**: `_session/rewind {sessionId, cursorId}` is a JetBrains AIR
  extension that claude-agent-acp implements. It needs both
  `session.cursors` and the AIR `sessionRewind` capability. The first user
  message gets no cursor.
- **Trade-off**: declaring the AIR client turns off live streaming of
  running Bash output. The adapter only streams it when
  `!this.toolCallCapabilities.air.client`. Retry/Edit was kept, so a running
  command shows nothing until it finishes. Claude Code streams it.

### 5.7 Settings, MCP, plugins, skills

- The adapter loads user, project and local settings. So hooks, plugins,
  skills, `claude mcp add` servers, project `.mcp.json` and the claude.ai
  connectors (Linear, Drive, Docs, Fathom, Gmail, Calendar) load as in a
  terminal.
- Verified by probe: 89 slash commands including plugin skills, 52 skills
  visible to the model, and `/ponytail:ponytail-help` ran.
- Chrome needs `--chrome` (5.2). Chrome DevTools MCP was added to the user's
  `~/.claude.json` with the same command Pi uses.
- Figma, Gmail and Calendar may need `/mcp` sign-in once in a terminal
  session. The drawer cannot run interactive `/mcp` auth.
- Not available headless: artifacts and easel. They come with the
  interactive TUI only.
- MCP status for the footer comes from `claude mcp list` lines of the form
  `name: target - ✔ Connected` / `! Needs authentication` / `✗ Failed to
  connect`.

### 5.8 Pi (decided against)

- The user asked "can we just use Pi?" and to research whether Anthropic had
  "opened things up".
- Findings:
  - Pi has an RPC mode suited to a front end.
  - Claude through Pi would be a third-party harness on subscription
    credentials. The terms allow "the unmodified Claude Code binary" on a
    subscription, and third-party use is at best billed as extra usage.
  - Pi would lose Claude Code's connectors, plugins, skills, Chrome, hooks and
    shared session history.
- Decision ("ok its fine"): stay on Claude Code. A Pi backend for non-Claude
  models was offered as an option and not built.

### 5.9 Claude Code environment quirks found

- **The "stuck" chat.** Claude Code runs a command containing a heredoc with
  a socket as stdin. The user's `ls` is `eza`, which reads file names from a
  non-tty stdin when given no arguments. The `ls` after `cat > f <<'EOF'`
  hung until Claude's 2-minute timeout.
  - Fixed outside the drawer: a zsh `eza()` wrapper in `home/shell/tools.nix`
    feeds `/dev/null` unless stdin is a tty or `--stdin` is given.
- Each Claude process takes a few hundred MB, so many open chats add up.

---

## 6. Requirements from corrections and bugs ("must…" / "must not…")

| # | Requirement | Cause / fix |
|---|---|---|
| 1 | Must not cover the i3 bar ("the i3 statusline should be 100%"). | It was sized to the whole output. Now it uses the workspace rect from `i3-msg -t get_workspaces`. |
| 2 | Must never open a second drawer. | A `pkill`-based toggle missed, so 5 drawers stacked and GPUI panicked "RefCell already borrowed". Fixed with the socket single-instance. |
| 3 | Ctrl+Q, i3 kill and `$mod+a` must hide, not quit, and keep the chats. | GPUI exits when its last window closes, so the window goes to the scratchpad. `on_window_should_close` returns false. |
| 4 | Must not be movable by i3 drags. | It snaps back after `SETTLE`. |
| 5 | Must float above all windows on every workspace. | Notification window type, i3 floating and sticky. |
| 6 | Enter must not send. Ctrl+Enter sends. `:w` used to send too; the user later asked to remove that ("remove :w thing alias to submit"). | Neovim keymaps. |
| 7 | Must show no Vim chrome (no buffer line, no INSERT text). | Neovim is headless. Only the text is drawn. The mode is a colour. |
| 8 | Leaving insert mode must not lag. | `ttimeoutlen = 0`. |
| 9 | Sent messages must not end in a stray `:` ("hey\n:"). | Not reproduced with Ctrl+Enter or Esc then `:w`, slow or fast. Probably cured by the `ttimeoutlen` change (inferred, unconfirmed). `:w` no longer sends, which also removes that path. |
| 10 | Closing the only tab must not just swap an empty chat for a new empty "Chat N+1"; a lone tab with a conversation must still close ("if theres only 1 tab i should still b able to close it"). | An empty lone tab ignores close; any other lone tab closes to history and a fresh chat replaces it. |
| 11 | Text must wrap and nothing may overflow at any width: approval commands, long tool titles, footer chips and usage, tab icons. | `min_w_0`, wrapping rows and footer lines. Each was a user screenshot. |
| 12 | Icons need padding. Tab icons and chips were "too tight". | The icon and label are a flex row with a gap. |
| 13 | The prompt must not grow with its text. It scrolls. | Fixed 6 rem with scroll-to-caret. |
| 14 | The conversation must scroll: wheel, scrollbar, keys. Reported broken three times. | (a) The list had no `min_h_0`, so it grew past the window. (b) GPUI's X11 client scrolls only from XInput2 smooth-scroll valuators and skips the wheel button events, and the valuator path gave nothing for a mouse behind keyd's virtual pointer. A vendored GPUI patch (`packages/control-panel/gpui-x11-wheel.patch`) scrolls on wheel buttons instead. (c) The scrollbar is draggable, and Up/Down/PageUp/PageDown scroll. |
| 15 | Must keep running in the background when hidden or when a busy tab closes. | Hiding never stops sessions. A closed busy tab finishes its turn first. |
| 16 | Must open at 50% (it used to start at 25% and jump). | `OPEN_PERCENT` until resized. |
| 17 | Must open in normal mode every time. | `<C-\><C-n>` on show. |
| 18 | Must not show "Could not continue the earlier session" for a chat left empty across a restart. | Claude Code stores a session only after a message. Empty chats start fresh. |
| 19 | Diffs must be syntax-coloured ("should be rust colors"). | Coloured by the file extension through syntect. |
| 20 | Tool output must be selectable, and agent messages copyable. | Selectable input and output, the badge, the menu, `yy`. |
| 21 | Copying must give feedback. | A toast. |
| 22 | `@` must reach the whole filesystem. | `@/` and `@~/` browse. |
| 23 | Sending while Claude works must be allowed, as in Claude Code. | The prompt joins the turn. |
| 24 | Must notify when a chat needs the user, and show state in the bar and tabs. | 3.15. |
| 25 | Every Claude Code feature must work: MCP (any server), slash commands, skills, subagents. | `--chrome`; settings load; probes. The exceptions are listed in 10. |
| 26 | Must use the subscription only. | `ANTHROPIC_API_KEY` is removed from every child. |
| 27 | The UI components must be dumb and live in their own package. | The `ui` crate takes plain values and callbacks only. |
| 28 | No bloat (assistant logo and the like). | Removed in v1. |
| 29 | Must not drive the user's live screen in tests (xdotool clicks landed in the user's session). Restarting the drawer kills running turns, so only restart when the user is not mid-turn. | Process rules. Use Xvfb for UI tests (7.6). |
| 30 | "nothing happens" when sending must never happen silently. | The first UI had no backend. Errors now show in the chat. |
| 31 | Esc must not close the drawer. A second Esc in plain normal mode hid it for a while ("if im in normal mode and do esc again then close the drawer"); the user then asked to revert that ("remove the last \"Esc\" request revert it"). | Esc leaves insert mode, closes an open footer list, and stops a busy chat; nothing more. `:q` and Ctrl+Q hide. |
| 32 | No desktop notification for anything done through the API ("actions through API = no notification"). A chat asked to open a new tab notified, because the new tab took it off screen. | Notifications only while the drawer is hidden, and never for a turn started over the control socket (`Chat.quiet`). |
| 33 | Reload must keep the process recognisable. Re-exec through `/proc/self/exe` renamed it `exe`, so `pgrep -x drawer` missed it and a restart handed off to the old build. | Reload execs `current_exe()`, the binary's own path. |

---

## 7. Architecture as built

### 7.1 Layout

A Cargo workspace (`packages/drawer`) with crates `drawer` (src/) and `ui`
(ui/), on GPUI 0.2.2 from crates.io (X11, font-kit). About 6.6k lines in the
app, 2.4k in ui, 180 lines of Lua, and 49 tests.

| File | Role |
|---|---|
| `src/main.rs` | Args (`ctl` goes to instance.rs, `api` prints the generated API reference), single-instance handoff, window options, the 50 ms tick (socket requests, `keep_in_place`, `save_when_settled`, `write_status`, `check_waiters`). |
| `src/instance.rs` | The socket: server (a thread per connection, a JSON answer per JSON line, bare words unanswered), the single-instance handoff, and the `drawer ctl` client and its argument parsing. |
| `src/i3.rs` | `drawer_area`, `drawer_rect`, `place_window`, `place`, `hide`, `show`. Shells out to `i3-msg` piped through `jq`. |
| `src/store.rs` | `chats.json` load and save. |
| `src/nvim.rs` | Spawns Neovim, a minimal hand-written msgpack codec, fire-and-forget notifications, events, and GPUI keystroke → Neovim notation. `Editing` says how a buffer is edited (`insert`, `single_line`, `cancels`, `vim`; `Editing::field` for titles and the search) and goes to Lua as a table. |
| `src/nvim.lua` | Runs in Neovim: buffers, keymaps, `:q` aliases, and pushes `state`/`submit`/`cancel`/`hide` with `rpcnotify` from autocmds. The channel is found as the `stdio` entry of `nvim_list_chans()`. |
| `src/agent.rs` | The ACP client: `Session` (send, cancel, answer, reply, set, rewind), the `Reader` thread, the `Event` enum, `Form::parse`, `list_sessions`, `fit_image`. |
| `src/chat.rs` | The data model (`Chat`, `Message`, `Meta`, `Prompt`), `apply(Event)`, turns, approvals, questions, cut, shell, markdown export, completions, file matching. |
| `src/clipboard.rs` | xclip TARGETS, uri-list and image paste. |
| `src/drawer/` | The `Drawer` view, split by concern: `mod.rs` (state, render), `action` (the `Action` enum and `Drawer::run`), `query` (the `Query` enum, state and message JSON, `wait`), `api` (the API reference generated from both enums' JSON Schema), `panes` (tmux-style panes), `todo` (the todo list's editor and diff), `window`, `chats`, `session`, `prompt`, `files`, `keys`, `search`, `tab_bar`, `conversation`, `history`, `composer`, `menus`, `footer`, `format`, `memo` (per-render caches for markdown and diff colours). |
| `ui/src/` | Components: button (chip, icon_button, meter, pill, segmented, thumbnail), composer, history row, list (scroll_list, scrollbar), menu (menu, context_menu, toast), message (bubbles, thought, plan, copyable, audio_chip), question card, resize handle, selectable text, slide-in, tabs, text field, tool card, theme, highlight (syntect), markdown (pulldown-cmark parser and renderer). |

**One dispatch point.** Everything the user can do is an `Action`
(`src/drawer/action.rs`), and `Drawer::run(action, cx) -> Result<Value,
String>` is the one place each is done. Key handlers (`keys.rs`), click
handlers (tabs, header, history rows, composer, cards, pills, footer) and
menu items build an Action and run it, through `Drawer::act(cx, action)`
(a click handler, next to `Drawer::on`) or `dispatch` (run, logging a
failure). The keys use `run`'s result where a failure means "not mine":
1–9 and Enter answer a permission only if `run(Answer)` succeeds, else
Neovim gets the key. Neovim's events go the same way (`Submit` → `Send`,
`:q` → `Hide`, the rename field's Enter/Esc → `Rename`/`CancelRename`), and
keys left over go to Neovim as `Keys`. The control socket calls the same
`run`. Left out, as pointer geometry or highlight state rather than
actions: opening the right-click menu at a point, mouse text selection,
the completion menu's highlight (Up/Down), the tab strip's wheel scroll,
the scrollbar, link clicks and the code block copy button (inside the ui
crate's markdown renderer).

### 7.2 Data model (persisted unless marked)

- `Chat`:
  - `id`, `title`, `named`, `messages`, `prompt.text` (the draft), `files`,
    `open`, `pinned`, `updated`, `session`, `meta`, `cwd`, `shell_context`,
    `bookmarks`, `vim` (default true).
  - Skipped (not persisted): `commands`, `load`, `settings`, `busy`,
    `fork_of`, `unread`, `scroll`.
- `Message`:
  - `User{text, files, cursor}`;
  - `Agent(text)`;
  - `Thought(text)`;
  - `Plan(entries)`;
  - `Question{form, picked, answer, request(skip)}`;
  - `Tool{id, title, kind, input, output, status, diff, parent, plan,
    approval(skip)}`;
  - `Error(text)`.
- `Meta{model, context, context_size, input, output, limits}`.
- `Prompt{text, cursor(skip), mode(skip), selection(skip)}`.
- The drawer saves, beside the chats: `active`, `width`, `text_size`,
  `skills` (names loaded into new chats' prompts; default `["drawer"]`) and
  `panes` (rows of chat ids), `pane_widths`, `row_heights`, `tab_side`,
  `tabs_collapsed`, `notifications` (the queue).
  Not saved: `zoomed`, the Ctrl+B `prefix`, `confirm_close`.
- UI state lives on `Drawer`: selection, focused message, expanded cards,
  search, context menu, completion pick, toast, footer menu. All of it is
  keyed by message index.

### 7.3 Threads and processes

- **GPUI main thread**: the `Drawer` entity. All state lives here.
- **Socket listener thread**, plus one thread per connection, each line →
  `std::mpsc` (with a reply `Sender`) → drained by the 50 ms tick, which
  calls `Drawer::handle`; the answer goes back on the reply channel and the
  connection's thread writes it. `wait` keeps its reply in
  `Drawer.waiters` until `check_waiters` (on the tick) answers it.
- **Neovim**: a child process. A reader thread decodes msgpack →
  `smol::channel` → a GPUI task → `on_nvim`. The drawer never waits on
  Neovim, because a half-typed command (`"`, `d`) blocks Neovim's
  non-fast requests. Before each `exec_lua`, `<C-\><C-n>` is sent so it runs
  at once.
- **Per chat**: the `claude-agent-acp` child; a stderr drain thread; a
  `Reader` thread (protocol, auto-replies, writes through
  `Arc<Mutex<Writer>>`) → `std::mpsc` → a forwarding thread → `smol`
  channel → a GPUI task → `on_agent`.
- **GPUI background executor**:
  - zenity dialogs (folder, export);
  - `session/list`;
  - `files_in`;
  - `!` commands;
  - `claude mcp list` every 300 s;
  - the `pw-play` watcher.
- **Detached threads**: `notify-send --wait` (one per notification).
- **Synchronous on the UI thread**: `i3-msg` calls in `place`, `hide`,
  `show` and `drawer_rect` (inferred: a slow i3 stalls the UI), and `browse()`
  for `@/` paths on every render while the menu is up.

### 7.4 Paths

| What | Path |
|---|---|
| Chats and settings | `$XDG_STATE_HOME/drawer/chats.json` (`.bad`, `.tmp`) |
| Pasted images | `$XDG_STATE_HOME/drawer/pasted/<ms>.<ext>` |
| Single-instance and control socket | `$XDG_RUNTIME_DIR/drawer.sock` (fallback `/tmp`), mode 0600 |
| Agent skill | `packages/drawer/skill/SKILL.md`, linked to `~/.claude/skills/drawer/` and `~/.agents/skills/drawer/` |
| Bar status | `$XDG_RUNTIME_DIR/drawer-status.json` |
| Claude sessions | Claude Code's own store (via ACP) |

### 7.5 Nix packaging

- `overlays.nix`: `drawer = final.callPackage ./packages/drawer { craneLib =
  inputs.crane.mkLib final; }`.
- `default.nix`:
  - crane `vendorCargoDeps` with control-panel's `overrideVendorCargoPackage`
    from its passthru. It patches `xattr 0.2.3` (libc `ENOATTR`) and `gpui
    0.2.2` (the X11 wheel patch).
  - `buildDepsOnly`, so GPUI and the other deps rebuild only when
    `Cargo.lock` changes. Then `buildPackage`, which runs the tests.
  - A `stdenvNoCC` wrapper with `makeWrapper`:
    - `SUDO_ASKPASS`: the zenity script;
    - `LD_LIBRARY_PATH`: vulkan-loader, libxkbcommon, libx11, libxcb,
      fontconfig, freetype (GPUI dlopens them);
    - `PATH`: i3, jq, coreutils, neovim-unwrapped, xclip, claude-agent-acp,
      libnotify, pipewire, zenity.
  - The desktop item.
- At first the lock was a copy of control-panel's, so they shared compiled
  GPUI. The markdown crates (pulldown-cmark, syntect, two-face) forced the
  drawer to vendor and build its own deps (about 10–20 minutes for a cold
  GPUI build).
- Desktop wiring:
  - `home/desktop/wm/i3.nix`: package, bindings, `for_window` rule, and
    the skill (`home.file`, section 11.5);
  - `home/desktop/wm/picom.nix`: glx backend, `dual_kawase` blur, strength
    7, blur only `class_g = 'drawer'`;
  - `system/desktop/fonts.nix`: Inter;
  - `home/desktop/wm/statusbar.nix`: the `drawer-status` block and the
    shared `showMarks`.
- Test build:
  `nix build --no-link --impure --expr '(builtins.getFlake (toString ./.)).nixosConfigurations.laptop.pkgs.drawer'`.
  Test results are in the inner `binary` derivation's log (`nix log`, strip
  ANSI codes).

### 7.6 What was painful (lessons for v2)

1. **Re-implementing Claude Code's UI is an endless chase.** Every Claude Code
   feature needs protocol mapping plus rendering, and the adapter lags behind
   or omits some:
   - no live Bash output while rewind is on;
   - no artifacts or easel;
   - no interactive `/mcp` auth;
   - no code rewind.
   This is the main reason for v2.
2. **GPUI 0.2.2 from crates.io is old and thin.**
   - No text selection, so a custom `SelectableText` was written; it works
     per block only.
   - No `invisible()`. No tooltips. No built-in scrollbar dragging.
   - The X11 wheel needed a vendored patch.
   - `ScrollHandle::scroll_to_item` is one-shot and minimal. Highlights must
     be sorted and must not overlap.
   - A `div` list builds every child every frame, which made long chats slow
     to scroll. `gpui::list` (`ListState`) is the virtual one; its item count
     must be kept in step with the data by `splice`.
   - The state query's `json!` needed `#![recursion_limit = "256"]`.
   - Zed's own crates (vim, terminal, editor) need git GPUI, so they cannot
     be reused.
   - Rendering under Xvfb needs lavapipe
     (`VK_ICD_FILENAMES=/run/opengl-driver/share/vulkan/icd.d/lvp_icd.x86_64.json`).
     The first attempt rendered black.
3. **UI state keyed by message index is fragile.**
   - Hidden subagent steps broke search scrolling.
   - Retry/Edit truncates a chat. v1 drops the notes, expanded cards and
     selection past the cut rather than remapping them.
   - Use stable message ids.
4. **Stringly-typed protocol values** (`kind`, `status`, mode ids) are
   compared as strings across layers (inferred).
5. **Polling everywhere**: a 50 ms tick for IPC and i3 position, a 0.5 s bar
   poll, a 300 s MCP poll. i3 queries shell out to `i3-msg | jq` (inferred:
   wasteful; i3 IPC events would be better).
6. **One JSON file holds every chat's full transcript** (tool outputs
   included), rewritten whole after each change (inferred: it grows without
   bound and duplicates Claude Code's own session store).
7. **Two Neovim pitfalls**: never block on a request, and Lua cannot learn
   its own channel id except by searching `nvim_list_chans()`.
8. **Key conflicts**:
   - The drawer takes Ctrl+W, Ctrl+R, Ctrl+Shift+Left/Right and Ctrl+V from Neovim.
   - Shift+Tab went to tabs, so the mode moved to Alt+M.
   - Digits answer permissions when the prompt is empty.
9. **Verification gap.** Most UI was shipped on unit tests alone. The live
   screen belonged to the user, and the assistant repeatedly said it "hasn't
   clicked through" features. A v2 needs a headless UI test path from day
   one. (Since the control API, `drawer ctl` on an Xvfb display with a
   scratch `HOME` and `XDG_RUNTIME_DIR` drives every action headless;
   section 11.6.)
10. **i3 process gotchas**:
    - `pkill -f` matched the agent's own shell;
    - use `pgrep -x drawer` and PIDs;
    - an old build's process can swallow a start as "hide";
    - an i3 restart from `agent-apply` leaves a stale `I3SOCK`;
    - scratchpad hide once seemed not to work, then worked when run by hand
      (cause unknown).
11. **Repo hygiene in agent sessions**:
    - `git add -A` swept another session's files into commit f85e7dc; stage
      only your own files;
    - subagent worktrees land under `.claude/worktrees` inside the repo; they
      are now gitignored so a rebuild cannot pick one up;
    - an apply failed when files changed while Nix read them.
12. **The god-object view**: `drawer.rs` became 15 files of `impl Drawer`, but
    it is still one entity owning all state. v2 should split state into
    models (sessions, chats, window) with views over them (inferred).

---

## 8. v2 direction: Rex + libghostty

The user's words:

> the idea (v2):
> - rex server runing
> - UI for the client (claude running)
> - libghostty as the renderer

Shape: the real `claude` TUI runs in a Rex terminal block. The drawer attaches
to the block's stream, keeps terminal state in libghostty-vt, and paints the
cell grid with GPUI, the way Zed's `TerminalElement` paints alacritty_terminal.
libghostty draws nothing itself.

### 8.1 Rex facts (Rex 1.0.1, API revision 31)

Sources: `rex api describe`, `/llms.txt` and `/api/help` on the socket.

- Rex is installed via its own flake (`flake.nix` input `rex`,
  `home/dev/rex.nix`) as the `rex` CLI plus a systemd user service. There
  are Mac and iPhone clients and no Linux client.
- **Socket**: `unix:///run/user/1000/rex/server.sock`. Any host name works
  in URLs.
  - Local auth is by Unix peer credentials; remote auth by Tailscale
    identity. No token is needed for a local process of the same user.
- **Control**: WebSocket `GET /api/control`, subprotocol `rex.control.v1`,
  one JSON object per text message.
  - `hello{api_revision, client}` → `welcome{limits, client.id,
    reconnect_token}`. Then `request`/`response`, and `event` messages with
    `seq`.
  - Max message size 1 MiB. The server pings every 120 s.
  - **Reconnect grace 60 s**: the client keeps its id and attachments.
  - `GET /api/help` gives JSON schemas for every method. The CLI is just one
    client.
- **Data stream**:
  1. `session.attach` or `session.bootstrap`.
  2. `data.connect{session_id, block_id, data_ref_id:"terminal",
     subprotocol:"rex.data.terminal.v1"}` returns a single-use ticket valid
     for 60 s.
  3. WebSocket `GET /api/data`, binary HELLO = `0x01` + the 16 ticket bytes.
     The 32-byte WELCOME holds a reconnect token, the resume window and a
     channel nonce.
  4. The stream: a **Ghostty snapshot (`GHOSTSNP`, screen plus scrollback)**,
     then raw PTY output.
     - Rex messages are spliced in at safe points as APCs, `ESC _
       rex1;<nonce>;<json> ESC \`, of types `resize`, `theme` and
       `child_exited`.
     - Resume within 60 s with RESUME plus an exact byte count. After that,
       close code 1013 means a new ticket and a fresh snapshot.
     - Each client gets its own data connection per block.
- **Input**:
  - `client.key` / `block.event{type:"key"}` take `{key (W3C code,
    snake_case, e.g. key_a), mods, consumed_mods, text,
    unshifted_codepoint}`. **The server encodes keys** from the terminal's
    modes.
  - `paste{text}` (the server does bracketed paste), `focus`, `mouse` and
    `wheel` are accepted. **The mouse and wheel schemas are undocumented.**
  - `com.superlogical.terminal.write{data}` writes raw bytes but is **not
    ordered**: await each reply. `block.event` and `client.key` are ordered
    per connection.
- **Size and theme**: `session.own_block` makes the drawer the owner
  (`terminal.resize`, `set_theme`). The drawer and the phone take turns
  owning it.
- **Lifecycle**:
  - Blocks run with no client attached.
  - After a drawer restart: a new control connection, attach, a new ticket,
    and the snapshot rebuilds the screen.
  - After a Rex server restart: sessions are restored, and Claude Code comes
    back as `claude --resume <uuid>` through a built-in trust rule. This
    needs Rex's hook (`rex skill setup`); `rex skill status` reported it
    **missing**.
- **Events useful to the drawer**:
  - `desktop_notification` (OSC 9 / 777), `bell`;
  - `title_changed`, `progress_report` (OSC 9;4), `child_exited`;
  - `program_status_changed` (OSC 7501: idle, working, blocked with kind
    permission/question, done, error, plus `app`);
  - `selection_copied`, `clipboard_written` (OSC 52), `url_clicked`.
- Rex blocks are terminal-only. There is no agent or chat block type.

### 8.2 libghostty facts (as of 2026-12-11)

- "libghostty" today means **libghostty-vt**: a C library for VT parsing and
  terminal state, with render-state iterators and per-row dirty tracking.
  - Its headers cover the terminal, render, key and mouse encoders, paste,
    focus, selection, formatter, kitty graphics, OSC and **snapshot**.
  - There is no renderer, GPU surface, PTY or fonts. Ghostty's embeddable
    surface API is not public or stable.
- 1.0.0 (2026-11-06) declared the C ABI stable. 1.0.1, 1.0.2 and 1.1.0
  (2026-12-10) followed. Licence MIT.
- **The snapshot byte format is versioned separately and NOT covered by the
  ABI promise** (`snapshot.h`).
- **nixpkgs**:
  - `ghostty` 1.4.0 has no lib output.
  - A `libghostty-vt` package (outputs out and dev: `.so`, `.a`,
    pkg-config, headers, and the `ghostty_snapshot_decoder_*` symbols)
    exists. The current lock has `0.1.0-unstable-2026-08-06` (pre-1.0);
    nixpkgs master has 1.0.2.
- **Rust**:
  - `libghostty-vt`/`-sys` 0.2.2 (MIT) wraps Terminal, RenderState,
    KeyEncoder and MouseEncoder. It uses pkg-config or a vendored Zig build,
    is single-threaded (not `Send`) and pre-1.0. It does **not** wrap the
    snapshot decoder.
  - `ghostty-vt-sys` 0.9.0+ghostty-vt.1.0.1 is raw FFI and includes the
    decoder.
  - Expect about a dozen FFI calls to write.
- **GPUI precedents**:
  - Xuanwo/gpui-ghostty (Apache-2.0) is a reference only: git GPUI, Ghostty
    1.2.3, Zig 0.14.1, X11 unknown.
  - `gpui-terminal` 0.1.0 (alacritty_terminal, gpui ^0.2.2) is the fastest
    way to a local-PTY terminal, but it cannot read Rex's snapshot and
    duplicates Rex's key encoding.

### 8.3 Assessment and recommended spike

- **Recommended v2**: `claude` in a Rex block, rendered with libghostty-vt in
  GPUI.
  - Effort: about 1.5–3k lines, 1–2 weeks to reach good quality. That is less
    code than the ACP UI (about 6.4k lines at the time).
  - Gains: full Claude Code parity with nothing to chase, and the same
    session on Mac and iPhone through Rex.
- **Not recommended**: running `claude-agent-acp` inside a Rex block (`stty
  raw -echo`) to keep the native chat.
  - It needs snapshot and APC stripping and stderr redirection.
  - `terminal.write` is unordered and capped at 1 MiB, and after a 60 s gap
    the stream restarts as a snapshot, so messages are lost.
  - The phone would see raw JSON.
- **Risks**, largest first:
  1. snapshot format compatibility between Rex 1.0.1's embedded Ghostty and
     the drawer's libghostty;
  2. the pre-1.0 Rust bindings with no snapshot API;
  3. the undocumented mouse and wheel schema;
  4. the cost of shaping a full grid of text with GPUI 0.2.2;
  5. owner and size contention with the phone;
  6. a Zig build in crane, unless the nixpkgs package is used.
  - Fallback for 1: skip the snapshot (its framing is documented: tag,
    length and CRC records up to FINISH) and seed the screen from
    `terminal.format` output in VT form.
- **Spike (about a day, first)**:
  1. Connect to `/api/control`.
  2. Create or attach a session with a terminal block running `claude`.
  3. `data.connect`, HELLO.
  4. Decode the GHOSTSNP with libghostty-vt 1.x via FFI.
  5. Apply the following bytes, parsing and checking `rex1` APCs against the
     nonce.
  6. Dump or paint one frame.
  - This settles risk 1 before anything else is built.
- Not verified: no data connection was opened (there were 0 sessions);
  mouse payloads; whether Claude Code hooks can write OSC 7501 to the TTY;
  the exact `preferredNotifChannel` values.

### 8.4 v1 features in the v2 model

**Kept as the drawer's own shell** (re-implement, mostly unchanged):
- window placement, sticky floating, snap-back, push mode, presets, resize,
  slide-in;
- single instance, the toggle and new and attend keys, hide-not-quit,
  reload;
- glass look, Rosé Pine, header, text size (it becomes the terminal font
  size);
- tabs (one per Rex block or session): new, close, rename, pin, reorder,
  Ctrl+Tab and Ctrl+1–9, tab marks;
- history (Rex sessions plus Claude Code sessions);
- notifications and bar counts, now driven by Rex `desktop_notification` and
  `program_status_changed`, fed by Claude Code's terminal notifications
  (`preferredNotifChannel` set to OSC 777/9) and hooks (Notification, Stop,
  UserPromptSubmit, PreToolUse) that emit OSC 7501, or that talk to the
  drawer directly;
- the MCP footer (it can keep polling `claude mcp list`).
- panes: the grid, Ctrl+B keys, the close confirm, and dragging borders to
  resize; each pane holds a terminal instead of a conversation;
- the tab bar on any edge, the herdr-style sidebar and its folded strip,
  plan progress on tabs, the settings page;
- the drawer's own notifications: banners, sounds and the queue, fed by the
  same hooks;
- the todo sidebar, with "ago" per step and editing sent as a diff. In v2
  the list comes from Claude Code's TodoWrite (hooks or transcript), not
  ACP plan updates.

**Free from Claude Code's own TUI** (delete the v1 code):
- markdown, code highlighting, tool cards, diffs, thinking, plans,
  subagents, questions, permissions, plan approval;
- slash commands and skills, `@` file mentions, `!` shell mode, Shift+Tab
  mode cycling, Esc to interrupt, message queueing, model and effort
  switching (`/model`);
- live Bash output (no AIR trade-off);
- rewind with code restore (Esc Esc / `/rewind`), resume, fork, `/export`;
- interactive `/mcp` auth, and artifacts/easel and other interactive-only
  features (inferred);
- usage and context via Claude Code's status line;
- image paste, and Ctrl+G to edit the prompt in the real `$EDITOR`.

**Lost, or needing new work on terminal primitives**:
- The embedded-Neovim prompt. Options: Claude Code's `/vim` mode plus Ctrl+G
  to real Neovim, or keep a native Neovim prompt above the terminal that
  sends `paste` plus Enter.
- Mouse selection and copy: libghostty selection plus the `selection_copied`
  event, with the copy toast.
- Search: terminal scrollback search, not per-message.
- Message navigation j/k/yy/b and notes: there are no structured messages.
  They could come from Claude Code's transcript JSONL or prompt marks
  (OSC 133) (inferred).
- Per-message context menu, Retry/Edit buttons: use Claude Code's own
  rewind.
- Drag and drop, and clipboard files: paste paths through bracketed paste.
  Thumbnails and audio chips go.
- Chat bubbles and the per-chat folder chip: the folder is the block's cwd.
- Message filters (by kind) and the image viewer: a terminal has no kinds of
  message and no thumbnails. Filters could come back over the transcript
  JSONL in a side view (inferred).

### 8.5 Open questions for v2

1. Does libghostty-vt 1.x decode Rex 1.0.1's snapshot? Which Ghostty commit
   does Rex embed? (The spike answers this.)
2. Mapping GPUI keystrokes to W3C key codes for `client.key`, versus local
   KeyEncoder plus `terminal.write`.
3. The mouse and wheel payloads, and whether scroll and selection are local.
4. Can GPUI 0.2.2 (crates.io, X11, patched wheel) paint a full grid fast
   enough, or is a newer GPUI needed?
5. Ownership and size when the phone is attached at the same time.
6. Where tab and history metadata live (names, pins, order): Rex session
   names or a small drawer store.
7. Whether to keep the ACP chat as a second view (a hybrid), at least during
   migration. The research suggested running both until the terminal view is
   solid.
8. Whether the drawer stays attached while hidden (data flowing, 60 s grace)
   or detaches. Background running is already guaranteed by Rex.
9. Whether the prompt stays Neovim (the user's strong preference in v1) or
   moves to Claude Code's own prompt with `/vim` and Ctrl+G.
10. Enabling Rex's Claude resume hook (`rex skill setup`) declaratively in
    Nix.
11. Glass translucency of the terminal background, and font choice (the
    grid needs mono; the chrome can stay Inter).
12. Whether `libghostty-vt` 1.0.2 has reached the nixos channel this flake
    tracks.

---

## 9. Conflicts and ambiguities between requests and the build

- **"y (up)" / "y/j"** for message navigation was built as `k`/`j`, since `y`
  is yank and `yy` copies. The assistant told the user. Unconfirmed.
- **"double clicking into the text should select all"** selects the clicked
  block (paragraph or code block), not the whole message or chat.
- **"default size when opening to 50%"**: it opens at 50% only until the
  user resizes. After that, the saved width wins.
- **"b will bookmark it and put it somewhere (local scratch pad to the
  session)"**: notes are message indices inside `chats.json`, listed in the
  footer. There is no scratch pad file with the text.
- **"all the MCPs should be like: Claude Docs, +3 more"**: the footer shows
  the first server in `claude mcp list` order, which may not be Claude Docs.
- **"(shift + tab)" for switching tabs** collides with Claude Code's mode
  cycling, so Alt+M does that. **"ctrl+r"** for rename takes Neovim's redo.
  **Ctrl+W** takes Neovim's insert-mode delete-word. **Ctrl+Left/Right**
  took Neovim's word jumps, so resizing moved to Ctrl+Shift+Left/Right.
- **"i shouldn't be able to ctrl+drag it"**: i3's floating modifier is
  `$mod`, and the drawer snaps back after a move rather than refusing it.
- **"make sure all the same things in cc work here"** conflicts with Retry/Edit:
  live Bash output is off because rewind needs the AIR client mode.
  Artifacts, easel and interactive `/mcp` are unavailable headless.
- **"when i close the AI window it should still run in the BG"**: hiding
  keeps everything running. Closing a tab ends its session once any running
  turn ends.
- **"add permissions so i can run SUDO"**: the user may have meant
  passwordless sudo. The build uses `sudo -A` with a password dialog, under
  the standing rule that the agent never gets passwordless root.
- **AGENTS.md says the agent does garbage collection itself.** `sudo
  nix-collect-garbage` needs a password, so the user ran it.
- **"Pin" by right-click on a tab** (early) was replaced by the tab context
  menu. Pin is now a menu item and a history action.

---

- **Bare Ctrl+h/j/k/l** (the user's vim-tmux-navigator habit) take
  Neovim's insert-mode Ctrl+H backspace, Ctrl+J newline, Ctrl+K digraph and
  Ctrl+L, but only while the drawer is split; with one pane they stay
  Neovim's.
- **"PER instance"** for the vim switch was read as per chat (each tab is a
  Claude instance), not per drawer.

## 10. Pending, unfinished and known limitations (as of 5e204aa)

Unverified on screen (unit tests only):
- message keys, notes, the copy toast, the MCP list, `@` paths;
- the question card, plan approval, the tab menu, `!` commands, export,
  Alt+M, 1–9 answers;
- Retry/Edit, drag and drop, audio, thumbnails, notification click and the
  bar block.

Open bugs and questions:
- The stray `:` (requirement 9) was never reproduced. There is no
  confirmation it is gone.
- Retry/Edit sends `_session/rewind` and then the prompt back to back.
  Ordering under load is unverified.
- Notes, selection and expanded state are keyed by message index; a
  rewind drops the ones past the cut rather than remapping them.
- Performance left after the virtual list: a streamed answer grows by
  string concatenation and is re-parsed as markdown on each delta, so a long
  answer costs O(n²) while it streams; `Chat::shown()` is O(n) and is called
  per visible item; saving serialises every chat (about 900 KB) a second
  after changes settle.

Shortcuts marked in code (`shortcut:`):
- search tints whole messages, not the matched words;
- a notification click opens the chat that most wants the user, not
  necessarily that notification's chat;
- `@/` browsing reads the folder on every render;
- blockwise visual selections are drawn as charwise;
- GPUI's xattr patch is waiting on an upstream gpui release.

Missing compared with Claude Code (v1):
- live Bash output (blocked by rewind);
- undoing file changes;
- the `#` memory shortcut;
- artifacts and easel;
- interactive `/mcp` sign-in;
- a public share link (does not exist).

Subagents: steps are nested and running ones are listed in the footer. There
is no live view of a subagent's progress text or a separate result view. The
user asked twice for "good/strong sub agent support".

Other:
- The selection cannot span blocks or messages. There are no tooltips.
- A Pi backend for non-Claude models was offered and not built.
- The v2 spike (8.3) has not started. The user chose to finish v1 features
  first, then asked for this spec "so when we make v2 we can rewrite from
  first principles".
- Older chats (before rewind support) can only retry their first message.
- Memory: one Claude process (a few hundred MB) per chat shown since the
  start. They are released when the tab closes.

---

- Added 2026-12-11: skills are found by a walk of `~/.claude/skills` on each
  render while their menu is open, and on each `state` and session start;
  frontmatter `name`/`description` are read only as one-line values. Chats
  already running keep the skills they started with. Claude Code's own todo
  tool is not offered in drawer sessions, so the todo list depends on Claude
  following its prompt and calling `drawer ctl todo`.

## 11. Control API (`drawer ctl`)

Other agents and programs can do everything the user can, and read the
drawer's state, over its socket. The UI and the API share one dispatch
point (7.1), so they cannot drift apart.

### 11.1 Protocol

- The single-instance socket, `$XDG_RUNTIME_DIR/drawer.sock`, mode 0600:
  only the user can connect, which matters since requests can run shell
  commands.
- One JSON object per line; one JSON line back per request, on the same
  connection, in order. A connection may send several.
- `{"action": "<name>", ...fields}` or `{"query": "<name>", ...fields}`,
  snake_case, internally tagged (serde). Unknown names and unknown fields
  are refused with serde's message, which lists the valid names.
- Answers: `{"ok":true, ...}` with the result's fields, or
  `{"ok":false,"error":"..."}`. Actions that make a chat answer
  `{"ok":true,"chat":<id>}` (`new_chat`, `fork`, `import`, `send`).
- `chat` is optional on most actions and queries and means the chat on
  screen. Paths must be absolute.
- The bare words `toggle`, `toggle-push`, `new-chat` and `attend` still
  work (i3's bindings, the bar, notifications) and get no answer, as
  before. They map to `toggle`, `toggle {push}`, `new_chat_or_show` and
  `attend`.
- Requests reach the GPUI thread the way the bare words always did: the
  50 ms tick drains them (7.3).

### 11.2 Actions

`src/drawer/action.rs`. Where the UI asks with a dialog, the action takes
the path instead (`export {path}`, `set_folder {folder}`); without one it
opens the same dialog.

- **Window**: `show {push?}`, `hide`, `toggle {push?}`, `new_chat_or_show`,
  `attend`, `resize {percent}` (25 to 100), `text_size {size}`, `tab_bar
  {side?, collapsed?}`, `toggle_settings`, `view_image {path?}`,
  `clear_notifications`, `reload` (answers, then
  re-executes 200 ms later, as the first `drawer` on PATH outside
  `/nix/store`, the profile's link to the newest build; it used to re-execute
  its own store path, so a reload after a rebuild kept the old build).
- **Tabs and chats**: `new_chat`, `open {chat}`, `step_tab {by}`, `close
  {chat?}` (refused for a pinned tab), `close_tabs {chat?, side:
  right|left|all}` (pinned tabs stay), `delete`, `start_rename`, `rename
  {title}`, `cancel_rename`, `fork`, `pin {pinned}`, `move_tab {chat, to}`,
  `import {session}` (a session listed by `toggle_history`), `export
  {path?}`, `set_folder {folder?}`, `toggle_history`.
- **Prompt**: `set_prompt {text}`, `keys {keys}` (Neovim notation, into the
  buffer being typed in), `send {text?, files?}` (without text: the prompt,
  through Neovim as Ctrl+Enter; mid-turn it joins the turn, as in the UI;
  `!cmd` runs a shell command), `stop`, `retry {message}`, `edit
  {message}`, `shell {command}`, `attach {files}`, `remove_file {index}`,
  `complete {index}`, `play {path}`.
- **Answering**: `answer {message?, choice?}` (choice: its number from 1 or
  its id; none: allow once), `pick {message?, field, option}`,
  `answer_question {message?, text?}` (text, else the prompt's, for a
  free-text field), `skip_question {message?}`, `cycle_mode`, `set
  {setting, value}` (validated against the setting's options),
  `toggle_menu {setting}`.
- **Conversation**: `expand {message, expanded}`, `copy_message {message}`,
  `copy_selection`, `note {message, noted}`, `todo {items}` (the whole todo
  list: `[{content, status: pending|in_progress|completed}]`, applied as an
  ACP plan), `focus {message?}`, `scroll {by}`, `search {query?}`,
  `search_step {by}`, `close_search`, `filter {chat?, kinds}`,
  `toggle_footer_menu {menu:
  mcp|notes|skills}`, `close_menus`.
- **Panes**: `split {down?}` (answers the new `chat`), `close_pane
  {chat?}` (refused for the last pane), `focus_pane {to:
  left|right|up|down}`, `zoom_pane` (a toggle), `resize_pane {chat?,
  width?, height?}` (shares from 0 to 1).
- **Settings**: `vim {chat?, on}`, `skill {name, loaded}` (refused for a
  name not in `state.skills`; takes effect for sessions started after it).

Toggles in the UI are explicit in the API (`pin {pinned}`, `expand
{expanded}`, `note {noted}`): the click handler computes the new value.

### 11.3 Queries

`src/drawer/query.rs`.

- `notifications {since?}`: the notification queue, oldest first.
- `state {chat?}`: window (visible, push, width, percent, text size,
  view), active chat, `panes` (row by row) and `zoomed`, tabs in order (title, pinned, busy, unread,
  waiting), every chat with its folder, stored Claude Code sessions,
  rename/search/focus/menu/footer/completion state, MCP servers, `skills`
  (each: name, description, loaded), and the
  chat's details: busy, waiting, queued prompts (`Session::queued`, the
  prompts not yet answered), prompt text and mode, `vim`, attached files, pending
  `!` output, settings with options, the waiting permission (numbered
  choices) and question (fields, options, picks), notes, expanded cards,
  meta, message count, slash commands.
- `messages {chat?, from?}`: index, kind and `copy_text` for each, plus a
  tool's title, kind, status, parent and whether it waits; a question's
  answer; a user message's files; `noted`.
- `files {pattern, chat?, limit?}`: what `@pattern` lists (`match_files` on
  the folder's list, built off the UI thread the first time; `browse` for
  `/` and `~`).
- `wait {chat?, timeout?}`: answered when the chat needs the user
  (`permission`, `question`) or is not working (`done`), or after `timeout`
  seconds (default 600; reason `timeout`), with the messages since the
  last user message. A chat already idle answers at once.

There is no prompt queue to show beyond `queued`: a prompt sent while
Claude works joins the running turn (5.3).

### 11.4 CLI

`drawer api [--json]` prints the API reference (11.5) and exits; it needs no
drawer running.

`drawer ctl '<json>'`, or `drawer ctl <name> [<word>] [--field value]...
[--wait [--timeout s]]`. A value that parses as JSON is sent as that,
except text fields; a lone word fills the obvious field (`send "hi"`,
`rename "Notes"`, `open 3`). `--wait` follows an action answering a `chat`
with a `wait` on it. It prints one JSON line and exits 0 for ok, 1 for
`ok:false` or no drawer running (it never starts one), 2 for bad
arguments.

### 11.5 Skill

`packages/drawer/skill/SKILL.md` (`name: drawer`) documents how to use the
API, with `drawer ctl` examples (the actions and queries themselves are
generated, below), the send-and-wait pattern, and the
rule that agents never answer a chat's permission prompts or questions
unless the user asked them to. Home Manager links it into
`~/.claude/skills/drawer/` and `~/.agents/skills/drawer/`
(`home/desktop/wm/i3.nix`).

Every drawer chat's Claude also gets the skill in its system prompt
("whenever using it"; "it should be able to control other chats, read their
data etc"). The skill is compiled in (`include_str!`, `skill/` is in the
Nix source set) and appended through ACP's `_meta.systemPrompt.append`
after the drawer's own lines, on new, resumed, loaded and forked sessions.
It is preceded by the chat's own id and a paragraph saying Claude can read
and drive every chat (`state`, `messages --chat N`, `send … --chat N
--wait`), and must never `wait` on or `send` to its own chat, since that
would only wait on itself mid-turn. About 2.7k tokens per session.

That paragraph also tells Claude to write chat names as `drawer://chat/N`
links (3.4), and that the todo list comes first, always ("enseure our base
prompt always says update the todo list first, always"): at the start of
every turn, before any other tool call or reply, set the list with `drawer
ctl todo --chat <id>`, adding what was just asked and marking what it starts;
then mark steps as they start and end, "as the session lives on"; read it
back from `state` (`chat.todo`) when resuming; and know the user may edit it
and that only the changes are then sent.

**Generated API reference** ("you should make it so the API docs for the
agent auto gen themselfs", "using openapi or osmething similar"): every
Action and Query variant's doc comment is its description, and `schemars`
(already in the build through gpui) derives JSON Schema from the enums with
serde's own tags and names. `drawer::api` turns that schema into the
markdown tables agents read: queries, then actions in groups marked on the
enum with `#[schemars(extend("x-group" = …))]`, with each field marked
optional (`chat?`) or listing its words (`side` (`right`, `left`, `all`)).
`drawer api` prints the tables, `drawer api --json` the schema. The skill's
body has a `<!-- drawer api -->` mark where each chat's prompt gets the
tables; the installed SKILL.md tells other agents to run `drawer api`. A
test fails if any variant lacks a doc comment.

**Choosing the skills** ("another button which triggers a menu to show
which skills will be loaded into the base prompt, by default the one we
created is always loaded"; "should all be available through the API and
the base skill updated"): the footer's skills menu (3.14), `skill {name,
loaded}` and `state.skills` pick which skill bodies follow that paragraph.
The drawer skill is built in and loaded by default; others are read from
`~/.claude/skills/**/SKILL.md` (frontmatter stripped) when a session
starts. Turning the drawer skill off drops its body but keeps the paragraph
above. A change applies to sessions started afterwards (new chats, or every
chat after a reload).
Verified live: one chat read another's messages and renamed it through
`drawer ctl`, with no extra setup (the Claude process has `drawer` on PATH
and the user's `XDG_RUNTIME_DIR`).

### 11.6 Testing

- `cargo test --release --locked` runs inside the Nix build (crane), so a
  failing test fails the build. Plain `cargo` outside Nix does not build
  the tests: `xattr` 0.2.3 (through `zed-async-tar`) wants `libc::ENOATTR`.
- Unit tests: a serde round trip for every Action and Query, with the
  variant list read from serde's own "unknown variant" error, so a new
  variant without an example fails; the bare words; `respond`; `ctl`
  argument parsing; message JSON; `wait` reasons.
- End to end, headless: build, start Xvfb on a spare display, run the
  drawer with `DISPLAY`, a scratch `HOME`, `XDG_STATE_HOME` and
  `XDG_RUNTIME_DIR`, lavapipe's `VK_ICD_FILENAMES`, and `I3SOCK`,
  `DBUS_SESSION_BUS_ADDRESS` and `CLAUDE*` unset; then drive it only with
  `drawer ctl`. With no Claude login in the scratch `HOME`, a `send` ends at
  once in "Authentication required", which exercises `wait` without
  spending the subscription.
