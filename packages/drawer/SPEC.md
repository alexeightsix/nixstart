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

The drawer is a side panel for chatting with Claude Code, or with OpenAI's
Codex, on the user's NixOS/i3 desktop. `$mod+a` opens it. It is written in Rust with GPUI.

What the user wants from it, from their own requests:

- **Parity with Claude Code.** "make sure all the same things in cc work
  here...", "make sure MCP works", "i can connect any MCP", "make sure slash
  commands, skills everything works", "never happened in claude code...". A
  gap with the terminal Claude Code counts as a bug.
- **Subscription auth only.** "i want to use my existing claude sub (not pay
  per use)". Never pass `ANTHROPIC_API_KEY`, nor `OPENAI_API_KEY` or
  `CODEX_API_KEY` to Codex, which signs in with the ChatGPT plan. Pi was considered and rejected
  for Claude (see 5.7).
- **Keyboard and vim first.** The prompt must be real Vim ("can't we just use
  real neovim as a backend"), in a clean text area with no Vim chrome. The
  user asked for keys for most actions: tabs, resize, text size, search,
  rename, message navigation (j/k/yy/b).
- **Every icon says what it does.** Each control that shows only a glyph
  (icon buttons and toggles, the tab bar's and sidebar's buttons, send and
  stop, the copy, menu and play badges, remove and close crosses, in the
  drawer and the control panel) has a tooltip on hover: what it does, and its
  key when it has one, two spaces apart ("Search  Ctrl+F"). The ui crate's
  `Tip` trait gives any stateful element `.tip(text)` (`ui::Tooltip` inside).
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
| Push mode | `$mod+Shift+a` only shows, never hides and never starts a chat (story: "Super+Shift+A only shows the drawer… never start a new chat, whatever state the drawer is in"). It sends `{"action":"show","push":true}`, which leaves a drawer already shown up, switching it to push if it floated (tiled windows make room); `$mod+a` hides it. It also sets `gaps right all set <width>` on all workspaces, so tiled windows make room. The gap is removed when it hides. If the drawer crashes while pushed, the gap stays (`i3-msg 'gaps right all set 0'`). |
| Control panel | The control panel's drawer mode (`$mod+s`, packages/control-panel) uses the same right edge, 50% wide. It hides the drawer while it is out (`drawer ctl hide`) and shows it again, with its push, when it goes, if it was open. `$mod+a`, `$mod+Shift+a` and `$mod+n` run `control-panel --make-way` first, which puts the panel away without bringing the drawer back, as the key is about to. The bindings quote the whole `sh -c` in double quotes: i3 splits commands at `;` and does not treat single quotes as quoting. |
| Single instance | Unix socket `$XDG_RUNTIME_DIR/drawer.sock`, mode 0600. Later starts send one line: `toggle`, `new-chat` or `attend` (`drawer --push` sends the `show` action with `push`, as JSON), then exit. The same socket takes JSON requests (section 11). |
| Normal mode on show | Every show sends `<C-\><C-n>` to Neovim ("when i toggle the sidebar it should always go back to normal mode"). |
| Reload | A header button saves, then re-executes `/proc/self/exe` in place. Sessions resume. A running turn is lost. |

CLI: `drawer` (toggle), `drawer --push` (show with push, never hide), `drawer --new`
(show, or new chat if shown), `drawer --attend` (show the chat that wants the
user: the first waiting, else the first unread, else just show), `drawer
ctl …` (any action or query on the running drawer, section 11).

i3 bindings (`home/desktop/wm/i3.nix`): `$mod+a`, `$mod+Shift+a`, `$mod+n`.
Launcher entry: "Drawer" (`makeDesktopItem`, icon `view-right-pane`).

---

## 3. Features (user-visible behaviour)

### 3.1 Tabs, chats, history, persistence

- **A tab holds one chat or several** ("chats have multiple chats instead of
  only 1"; "Tab holds many chats"): separate chats, each with its own Claude,
  plan, filters and draft, that belong together. A tab with more than one
  shows them in a second strip under the tab bar, with "+ chat"; a tab with
  one has no strip, only a "new chat in this tab" button (`󰙓`). Each tab keeps
  its own split (3.17) and the chat it last showed.
  - The tab goes by its name if the user gave one, else by its first chat's
    title; its mark is the most pressing of its chats'.
  - Ctrl+Shift+N, "+ chat" or `new_chat {here}` add one; a fork stays in the
    tab. Dropping a chat on another tab moves it there, dropping it on one of
    its own tab's reorders; also Move to tab (a menu page, with New tab) and
    `move_chat {chat?, to?}`.
  - `new_chat {background}` makes the chat and its tab without showing
    them: the chat on screen, the focus and the tab bar's current tab stay
    (`Drawer::new_chat_behind`). The new tab shows in the bar, and its mark
    (busy, unread) as any other's; a click opens it. With `here` too, the
    chat joins the tab on screen without a pane (in its chat strip only);
    opening it later puts it in that tab's focused pane. Quest leads start
    their workers so (3.1c), and any script can.
  - Model (`layout.rs`): `Drawer.tabs` is a list of `Tab{id, name, active,
    layout}`; a chat names its tab (`Chat::tab`). `layout::sync` mends what
    does not fit (a chat with no tab gets one, an empty tab goes), so
    everything else may just set `tab` and `open`. A save from before tabs
    had several chats becomes one tab per chat, its old grid one tab.
- **The tab bar** shows the tabs with an open chat; one with a pinned chat
  comes first. The strip scrolls sideways with the wheel and brings a newly
  shown tab into view.
- **Tab marks**, the bar's colours: waiting on the user `󰝥` love (red);
  working `󰝦` gold with a pulsing ring; unread answer `󰝥` foam (blue).
- **New chat**: `+`, Ctrl+N or `$mod+n`. It starts in the folder of the chat
  on screen. Default title: "Chat N".
- **Title**: the first message's first line, cut to 32 chars plus "…", until
  Claude's own title arrives (`session_info_update`). A user rename wins over
  both (`named`).
- **Close**: `×`, Ctrl+W, or the menu. A tab's `×` closes every chat in it; a
  chat's closes that one, and the tab with the last. The chat stays in history; an empty
  one (no messages, no draft) is deleted instead. A pinned tab has no `×`
  and Ctrl+W leaves it alone. The last tab closes too, and a fresh chat
  takes its place, unless it is already empty: then closing does nothing.
- **Closing a busy tab** lets Claude finish the turn in the background. The
  session ends when the turn does. Otherwise closing ends the session.
- **Ctrl+B n** ("ctrl+b+n should be new", "and it should always ask me to
  title it"): a new chat in a tab of its own, as Ctrl+N, and a card over the
  drawer, "Title of the new chat", with an empty field. Enter saves; Esc, Skip
  or a blank one leaves "Chat N" until the first message titles it. Renaming
  any chat with no messages and no title of its own shows the same card.
- **Rename**: double-click the tab, Ctrl+R, the tab menu, or history. The
  title is edited in place in a Neovim buffer: Enter saves, Esc in normal mode
  cancels. Whitespace is collapsed and blank titles are ignored.
- **Reorder**: drag a tab onto another.
- **Pin**: tab menu or history. Pinned chats sort first in tabs and history.
- **Context menus of tabs and chats** (right-click; grouped, with icons, 3.10;
  closing the tabs to the right, to the left or all is its Close tabs page).
  A tab with several chats: Rename tab (Ctrl+B r), Pin, Close tab, Close
  tabs. A chat: Rename (Ctrl+R), Pin/Unpin, Fork, Open beside / Open below
  (`split {with}`), Move to tab, Copy chat ID,
  Export as markdown…, Close (Ctrl+W; hidden when pinned), Close tabs to
  the right / to the left (shown when there is an unpinned tab there), Close
  all tabs. Pinned tabs never close this way.
- **Fork**: copies the chat as "<title> (fork)", unpinned, with its own copy
  of the session (ACP `session/fork`). The original continues untouched.
  Verified: the fork remembered the earlier context.
- **History, a page of its own** ("chat history should be in left sidebar
  not its own pane", 2026-12-17; then "remove the history widget in the
  sidebar … it should just be its own page", "make sure the history is
  grouped by project etc etc and not flat", 2026-12-18): `󰋚`
  (`toggle_history`, `View::History`, `history.rs` `history_page`) shows
  or leaves a page, like the todos and schedules pages. It lists the
  closed chats, dim, grouped as the chat list groups the open ones (3.1a):
  under their folder, then by project (the folder they work in), chats an
  agent started under the one that started them, newest first, 150 at most.
  A click opens one, its menu has Delete instead of Close. The chat list
  (the side tab bar) has no History section any more: it lists open chats
  only. `state.history_open` says whether the page is shown; it is not saved.
- **Scrolling** ("ensure sidebar's are scollable (left and right)",
  2026-12-17): the chat list, as a side tab bar on either edge, and the
  history page scroll with the wheel and has a draggable scrollbar
  (`ui::scrollbar`), as the widget sidebar has.
- **Claude Code and Codex sessions**: the history page also lists both
  agents' stored sessions (from terminal use) that are not chats yet,
  "From a terminal", with folder and date on hover. Opening one creates a
  chat and replays its history (`session/load`).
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

### 3.1a Folders and projects (the chat list)

"allow me to organize my chats in folders"; "i should be able to organize
my chats by PROJECT … very similar to claude/codex desktop … and t3 code?"
(2026-12-17). A side tab bar with names (open chats) and the history page
(closed ones) are one chat list (`drawer/history.rs`, `chat_list`), in this order:

- **Folders**, the user's own (`Chat::in_folder`, a name): a gold `󰉋` row
  with its count; a click folds it (saved, `folded_folders`); its chats,
  open and (with history) closed, indented under it. Closed chats are in
  the history only: with it shut a folder lists its open chats, and one
  with none open is not shown ("i shouldn't see closed chats in the
  folder, should be in history only", 2026-12-18). Dropping a tab on it
  files the tab's chats there ("i should be able to drag and drop chats from
  one folder to another", 2026-12-17): so does dropping it on any chat in
  that folder (`tab_entry`'s `listed`; in the tab bar a drop still reorders
  or groups), closed chats drag too, and a drop on a project row takes the
  chat out of its folder. The tab menu's "Move to folder" page lists
  the folders, New folder… (files the chat in "New folder N" and opens the
  name to edit) and Out of the folder. A folder's menu: Rename, Fold/Open,
  Remove the folder (its chats stay). A folder exists while a chat is in
  it. `file_chat {chat?, folder?, tab?}`, `new_folder {chat?, tab?}`,
  `folder {folder, to?, folded?}`, `start_rename_folder {folder}`.
- **Sub-folders** ("we can also make SUB folders", 2026-12-18;
  `drawer/folders.rs`). Folders nest to any depth. The model, decided:
  a folder is a **path** of names joined by `/` in `Chat::in_folder`
  (`Work/Clients/Acme`); a name holds no `/` (each name's whitespace is
  collapsed, empty ones dropped), so every old flat name is a top-level
  folder as it was, with no migration. A folder exists while a chat is in
  it or in a folder under it (`folders()` adds the parents). The list
  shows the tree: parents before children, names A to Z ignoring case;
  each row indented 12 px a level and showing its last name only; its
  count takes in its sub-folders; its own chats under it, before its
  sub-folders; folding it hides the whole subtree; folds are saved per
  path (`folded_folders`). Made by "New sub-folder…" on the Move to folder
  page (inside the chat's folder), "New sub-folder, for the chat on
  screen" in a folder's menu (a folder needs a chat in it), `new_folder
  {chat?, tab?, parent?}`, or `file_chat --folder "A/B"`, which makes the
  whole path. A folder row drags: dropped on another folder it goes inside
  (`folder {folder, to: "<target>/<name>"}`), on a project row back to the
  top. `folder {folder, to}` takes `to` as the new path: a rename, a move,
  or (blank) a removal; the sub-folders and their folds go with it, a path
  already there merges, a folder cannot go inside itself. Removing a
  folder moves its chats and sub-folders **up one level** (to the top for
  a top-level one); the menu says so. Renaming in place edits the last
  name only, so the folder stays where it is. `state.folders`: `path`,
  `name`, `parent`, `depth`, `folded`, `count`. A quest's workers may sit in
  sub-folders of its folder and still count as its own (3.1c,
  `quest_working`, by whole-name prefix: `Quest 2` is not under `Quest`).
- **Projects**, as Codex desktop and T3 Code group threads: every other
  chat by its working folder (`cwd`, else Home), in tab order. An iris
  `󰉋` row with the folder's name (the path on hover), its count, and on
  hover `+`, a new chat working there (`new_chat {folder}`). A click folds
  it (`project {folder, folded}`, kept with the folders' fold marks, by
  path). There is no project list of its own: a project is there while a
  chat works in it.
- **Related chats** (3.1d) are not a section: a chat an agent started is
  listed under the chat that started it, wherever that one is.
- **Scheduled** chats not in a folder (3.1b).
- **History** (3.1, above).

### 3.1b Scheduled and read-only chats

"add scheduled chats (cron)"; "scheduled chats are read only (allow panes
to be marked as read only)"; "i should be able to run them, pause, delete";
"fork" (2026-12-17).

- **Read-only** (`Chat::read_only`, `read_only {chat?, on}`, the tab menu's
  Make read-only/writable): the composer gives way to a bar (`󰌾 Read-only`,
  Make writable, Fork); keys type nothing; `send`, `retry` and `edit` are
  refused ("fork it"). Any chat can be marked.
- **A schedule** (`Chat::schedule`: `{cron, text, paused, since}`) sends
  `text` into the chat at each time of a 5-field cron line, local time
  (`src/schedule.rs`: names, `@daily` and the like, `*/n`, ranges, lists,
  day-of-month OR day-of-week when both are set, as cron does). A scheduled
  chat is read-only. The tick checks once a minute; a time missed while the
  drawer was off is made up once, within a day (`CATCH_UP`). A run while the
  chat is busy is skipped, with an error message in the chat.
- **Tokens first** ("scheduled jobs should always check token usage
  before, if not enough tokens stop… look at the last run and predict that
  it can or cannot do it and retry"; "stop after so many due to not having
  enough… with a red error", 2026-12-18; `Drawer::budget`,
  `schedule::fits`): before a Claude chat's run is sent, by the tick or
  Run now, Claude's 5-hour and weekly windows as last read
  (`claude_limits`, if under an hour old) must have room for what the
  chat's last run took of each (its `share`; none known, only a full
  window stops it). A due run without room is held, not sent: tried again
  every 10 minutes (`RETRY`), 6 times in all (`TRIES`; the count is not
  saved). The last try gives it up: a `no_tokens` run, the schedule
  counts from then, and a red error in the chat ("A scheduled run was
  stopped: not enough tokens left (the 5-hour window is 80% used and the
  last run took 30%). Tried 6 times, 10 minutes apart."). Run now without
  room is refused with the same reason. Codex chats are not checked.
- **Machine load** ("scheduled jobs should also have stats on ram/cpu
  usage during", 2026-12-18; `schedule::Load`, `schedule::processes`):
  while a run goes, every 5 s (`SAMPLE`) the drawer reads `/proc` for the
  processes with the chat's `DRAWER_CHAT` in their environment (the agent
  and all it runs, under Rex too): the CPU time they used since it was
  sent (those already there count from then, later ones from 0) and the
  most resident memory they held at once. Saved with the run (`load`:
  `cpu` seconds, `peak` bytes, and Claude's `window` when sent and the
  `share` of it used, updated as the chat's turns report the windows).
- **Making one**: write the prompt, then the tab menu's Schedule… (or
  `start_schedule`): a card with the cron field, five presets, "Next: Mon
  9:00" or what is wrong with the line, Cancel and Schedule. `schedule
  {chat?, cron, text?, paused?}` sets it (text: given, else the old one,
  else the draft); a blank cron takes it away.
- **The bar** of a scheduled chat: its cron line, next run and text, and Run
  now (`run_schedule`), Pause/Resume (a resume counts from then), Change
  time, Fork to write (a fork has no schedule and is writable), Delete. Tabs
  and rows show `󰥔` (or `󰏤` paused) when nothing else is to say.
- `state` gives each chat's `in_folder`, `read_only` and `scheduled`, the
  `folders`, `history_open`, and for the chat its `schedule` with `next`;
  and `schedules`: each chat with a schedule or runs (`chat`, `title`,
  `cron`, `paused`, `next`, `runs`: how many it kept, and `last_runs`: the
  20 newest, oldest first, each with its `index`, without `from`), so
  `state` stays small with a month of hourly runs; `runs {chat?, from?,
  limit?}` gives them all (`total`, and `runs` from index `from`).
- **Runs** (`Chat::runs`, `schedule::Run`, at most `RUNS`, saved): each
  time a schedule sent its message or tried to: `at`, `end`, `status`
  (running, done, failed, skipped, lost, no_tokens), the tokens and cost the chat's
  totals grew by since, and its `load`. `runs` and `last_runs` give each
  with `cpu`, `memory` (peak bytes), `window` and `share`. A `no_tokens`
  run never ran: like a skipped one it is not the current run and not
  counted in runs today. The run that counts and ends is the last one not
  skipped (`Chat::current_run`): a run skipped while one goes (the next
  time came, or Run now twice) leaves it to end with its tokens, and the
  next one sent marks it lost only if it never ended. A run sent while the
  chat is not working (the agent could not start, or the send failed) is
  failed. Only a turn sets `end`: a skipped or failed-to-send run has none
  (Took `–`). A run still `running` when the chats load is `lost`
  (`schedule::restored`): its turn died with the drawer. A fork takes no
  runs (`Chat::fork`).
- **The Schedules page** ("a dashboard of scheduled chats and every run
  they made", 2026-12-18; `drawer/schedules.rs`; the tab bar's `󰃰`,
  `toggle_schedules`, `state.view` `schedules`): a title with N schedules,
  runs today and tokens today (local day), and Table / Graph
  (`schedules_layout {graph}`, `state.schedules_graph`, saved, also in
  settings). Runs today leaves out skipped ones. *Scheduled chats*: a row
  each, its title (a click opens it),
  cron, next run or paused, the last run's status and time, its runs'
  count, tokens and cost, and the bar's Run now, Pause/Resume and Delete
  chips (the same actions; Delete deletes the chat, as the bar's does, and
  the page stays: `delete` keeps whatever page is on screen). *Runs*, as a
  table: every run of every chat,
  its schedule since taken away or not, newest first, the newest 200 with
  a note pointing at `drawer ctl runs`: the chat, and under it its status
  in its colour (done foam, failed
  and no tokens love, running gold, skipped and lost muted) and start (local: today,
  yesterday, a weekday, or `Dec 3`); then took (`running…`, `3m 20s`, the
  graph's `span`, and under it `CPU 3.5s · 840 MB`, `Load::text`), tokens (read plus written), cost: four columns, so the
  name keeps room in the narrowest drawer; a click
  opens the chat. The table reuses the usage page's `row`, `head`,
  `section` and `note`.
- **The Schedules page's Graph view** (`drawer/schedules_chart.rs`,
  `runs_chart`): every chat's runs, oldest first, the latest 60 as columns:
  tokens read plus written, and under it a smaller chart of the time each
  took (`end - at`, so far for one running), coloured by status (done foam,
  failed love, running gold, skipped and lost muted) with a legend; the
  pointer shows the chat, start, status, time, read/written, cost and CPU and memory, and a
  click opens the chat. No runs: "Nothing yet." Its axes end on the usage
  page's `nice`; times are local by the drawer's `utc_offset`, refreshed
  each minute, so across summer time too.

### 3.1c Quests (a root agent leading other chats)

"ai sidebar, add goal support": "a new chat (folder) and a goal, it's a
root agent managing others", "until it completes", "it should never prompt
the user for anything", "it should always ask the user many many questions,
go back and forth until the agent truly understands the requirements",
"makes a spec, executes", "call it something creative", "copy Matt
Pocock's and other skills for the base prompt" (2026-12-17). The two asks
about the user are read as two stages: it questions the user, then, once the
spec is approved, asks nothing.

- **Starting one**: the flag button `󰈻` beside new chat in the tab bar or
  sidebar, or `quest {folder?, text?}` (`drawer ctl quest "…"`). It makes a
  chat (working in `folder`, else where the one on screen works), files it
  in a new chat-list folder `Quest` (`Quest 2`…), titles it so, sets
  `Chat::quest` to `asking` and sends it its brief (`src/drawer/quest.md`,
  the blanks `{chat}`, `{folder}`, `{cwd}`, `{quest}` filled; without
  `text` it asks the user what the quest is first).
- **The brief**, adapted from mattpocock/skills (grilling, to-spec,
  to-tickets, implement-spec) and obra/superpowers (brainstorming,
  writing-plans, subagent-driven-development,
  verification-before-completion), MIT, notices in `quest.NOTICE`:
  1. *Asking*: grill the user in rounds over a design tree, each round the
     whole frontier, numbered, with a recommended answer; facts it looks up
     itself; done when the frontier is empty and the user agrees.
  2. *Spec*: renames the folder and itself, writes
     `.quests/<slug>/spec.md` (to-spec's template), gets the user's
     approval, then `quest_stage {chat?, stage: working}`.
  3. *Working*: tickets as vertical slices with blocking edges
     (`plan.md`), a ledger (`ledger.md`) with every ruling, each ticket
     handed to a worker chat it makes, files in the quest's folder and
     `send … --wait`s; a fresh reviewer chat per ticket; done only with
     fresh verification of every requirement, then `stage: done` and a
     closing report.
- **Working, nobody is asked**: while the lead's stage is `working`, every
  permission request in a chat of its folder or of a sub-folder of it
  (the lead's included) is allowed once and every question skipped, as they arrive, with no sound or
  banner (`Drawer::quest_answers`). A worker must be filed before it is
  sent anything. The brief has the lead make workers with `new_chat
  {folder, background: true}`, so they start behind and never take the
  user's screen.
- **Until it completes**: the Stop hook (`drawer hook stop`) blocks a
  working lead's stop every time, `stop_hook_active` or not, with the next
  step and how to end; asking and done leads stop as any chat. The user
  ends one with `quest_stage --stage done` or by stopping the turn.
- `state` gives the chat's `quest` (`asking`, `working`, `done` or null).

### 3.1d Related chats (a lead and the chats it started)

"there's a special tag or something (or group) which will show all related
chats in the sidebar so i can go through them" (2026-12-18). A lead chat
(a quest, or any agent driving others) starts workers with `drawer ctl
new_chat --background true`; the user wants them together, and to step
through them.

- **The link**: `Chat::parent` (persisted), the chat that started it.
  `new_chat {parent?}` and `fork {parent?}` set it; `drawer ctl` fills it
  in from `DRAWER_CHAT`, which every agent's commands run with (agent.rs),
  when the request names none (`instance::link_parent`), so a chat an agent
  starts is linked to the agent's own without the agent doing anything. A
  user's Ctrl+N, a click, or `drawer ctl` from a terminal has none. A fork
  keeps its source's parent. A parent is always older than its child (it
  existed when the child was made), so the links never loop.
- **In the chat list** (`history.rs`, `nested`, `section_rows`): a child
  is listed under its parent's row, indented, behind a line "N related
  chats" that folds them (`fold_related {chat, folded}`, saved with the
  folders' fold marks as `#<id>`); its own tab marks (busy, unread,
  waiting) show as on any row, and its own children nest under it in
  turn. Closed children only with the history shown, as in folders. The
  rules, decided: a child sits under its parent only when both are listed
  and in the same chat-list folder (`in_folder` equal; none for both is
  the same): the user's filing wins over the link, so a worker filed
  elsewhere stays in that folder. Its project (working folder) does not
  matter: a worker under its lead wherever it works. With its parent not
  listed (closed with the history shut, or deleted) it is in its own
  place. A tab is one row: an open child only as the first chat of its
  tab, and a child in its parent's own tab is that tab's row already.
- **The lead's sidebar**: an automatic "Related chats" list
  (`Drawer::related`, widget id `related`), shown while the chat has
  children: each with its state (`[!]` waiting on the user, `[~]` working,
  `[ ]` an answer not read yet, `[x]` done), the state and the last line of
  its latest reply as the description, and a click that opens it. Its
  items are built at each frame, never stored; the widget kept under that
  id holds only the user's fold, hidden and pinned items and order.
- **Going through them**: Ctrl+B ] and Ctrl+B [ (`step_related {by}`),
  the next or previous open chat of the group of the chat on screen: the
  lead, then its children in the order they were started, wrapping round.
  A chat with a parent is in its parent's group (a worker steps among its
  siblings); one without leads its own. Refused when the group has no
  other open chat.
- `state` gives each chat's `parent` and `children` (in `chats` and
  `chat`); `messages` and `wait` are unchanged.

### 3.2 The prompt (embedded Neovim)

- A real `nvim --embed --headless --clean -n -i NONE`, one for the whole
  drawer, with one buffer per chat (`chat-<id>`) plus `rename` and `search`
  buffers. Neovim's screen is never drawn. Only the text, caret and visual
  selection are drawn in the drawer's own text field.
- No mode label. The mode shows as the colour of the caret and the composer
  border: iris = insert, foam = normal, gold = visual or select, love =
  replace. Insert uses a bar caret; the other modes use a block. The search
  field's border shows the mode the same way.
- The prompt is 6 rem high until dragged, and never grows by itself. Text
  scrolls inside it to keep the caret's line in view. Drag its top edge ("i
  should also be able to re-size the chat text input by dragging it up to max
  50 % of the viewport"): from 3 rem to half the drawer; a double click on
  the edge gives it its own height back. `resize_prompt {height}` (px, 0 for
  its own), `state.prompt_height`, one for every chat, saved.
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
| Ctrl+A (insert or normal) | Select all ("when i do ctrl+a it pastes text": vim's own Ctrl+A inserts the last typed text; "why doesnt ctrl+a no longer work": in normal mode it was vim's increment, which did nothing to prose). With vim on it is visual mode (`<Esc>ggVG`); with vim off, select mode (`<C-g>`), so typing replaces it. Select mode is drawn as visual mode. |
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
  - It is the first of the sidebar's lists, drawn by the same code as the
    widgets (3.4a): it folds, its steps can be pinned, and a long one scrolls
    with its own scrollbar.
  - On the right by default; a button moves it left and back. 240 px wide,
    on the darkest theme colour with an iris edge, scrolling when long.
  - Collapsed, a narrow strip (3.4b): a preview of each list, its mark,
    "done/total" and a bar; a click expands it at that list. Side and collapsed are drawer-wide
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
  - **Step menu** ("each TODO item should allow me to (context menu) to
    check up on the item, was it done, etc or add a custom prompt"):
    right-click a step, or its `󰇘` button. Mark done / Mark to do (as the
    editor does: `edit_todo`, so Claude is told), Do this next, Break it
    down (`menus::TODO_WORK`); then Was it done? (evidence: what changed,
    what ran), Where does it stand?, Still needed? (`menus::TODO_ASK`; all
    sent at once), Ask about it… (`> Todo: <step>` into the prompt for a
    question of one's own); then Hide.
  - **Never stale** ("the todo list seems stale? ensure in the base prompts
    the todo list is never stale"; "there should be before/after hooks…
    the plan list is ALWAYS priority"):
    - before: every message the user sends goes to Claude with the list as
      it stands, after any `!` output: a `<drawer-todo>` block (`[x]`,
      `[~]`, `[ ]` lines, or "(empty)") asking it to update the list first
      (`Chat::todo_context`). Only Claude sees it; the bubble shows what was
      typed.
    - after: Claude Code's Stop hook runs `drawer hook stop`
      (home/dev/claude-plugins.nix merges `hooks.Stop` into
      ~/.claude/settings.json). Each chat's adapter is started with
      `DRAWER_CHAT=<id>`; without it the hook does nothing. It asks the
      drawer for `state.chat` and blocks the stop, with the reason, when
      the list was not set since the user's last message
      (`Chat::todo_turn`, `state.chat.todo_turn`: false on send, true on
      any plan) or a step is still `in_progress`. `stop_hook_active` lets
      the second stop through, so it nudges once and never loops; no
      drawer, or no such chat, never blocks (`instance::stale_todo`).
    - the base prompt says both, and to mark done what is done and leave
      `pending` what waits on the user before the last words.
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
    lines (rows, side by side).
  - **Diff view modes** ("add diff view modes", 2026-12-17): unified (one
    column, the default) or side by side (`diff_split`): old on the left,
    new on the right, each half the card's width. Unchanged lines show on
    both sides; in each run of changes the removed lines sit beside the
    added ones in order, the longer side against blanks (`ui::tool`,
    `side_by_side`). A click on either side quotes that line as in unified.
    The settings page's Diffs row (Unified / Side by side), `diff_view
    {split}`, `state.diff_split`; saved, for every chat.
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
- **The answer card** ("a card with one row per question … one Use
  recommended … one Submit", `src/answers.rs`, `src/drawer/answers.rs`):
  questions asked in the reply's text, not through the question tool (whose
  card above is unchanged). Read from the latest agent reply once its turn
  is over; shown under it only while nothing was sent after it, so any send
  takes it away. Two forms are read:
  - the quest format, `❓ **Qn** - **title**: body`, then `➡️ recommended`,
    rounds split by `---`: a row per question, its id and title, its body,
    the body's list items (`- a`, `1. a`, `(b) a`; a bold head is the label)
    as answers to click, and the recommendation marked (a click fills it);
  - otherwise, every sentence ending in "?" in the last three paragraphs
    (code blocks left out): a row each, Q1, Q2, ….
  A row whose (last) question starts as a yes/no one does ("Should",
  "Do", "Is", "Can", "Want", …) and has no " or " gets Yes and No. Every row
  has a field to type an answer. The quest form, and a lone question with
  buttons that ends the reply (not one it goes on to answer), open at once; other questions show an "Answer" button that opens
  the card. "Use recommended" fills the empty rows; any row can be changed
  after. Submit (or Enter in a field) sends one message through the normal
  send path: `Qn: answer` a line, an empty row as "no answer", answers of
  several lines joined; a lone plain question sends its answer alone, and a
  click on its Yes or No sends at once. Nothing answered refuses to send.
  Keys: Tab in an empty prompt goes into the first row; in a row, Tab and
  Shift+Tab move between rows, keeping what was typed (Esc keeps it too).
  The card's state is not saved: after a restart it is read again, empty.
- **Errors**: red text in the conversation: agent failed to start, turn
  error, process died mid-turn (with the last 5 stderr lines), "Could not
  continue the earlier session; this is a new one."
- **Scrolling**: the wheel works (it needed a GPUI patch, see 7.3). There is
  a scrollbar you can click and drag. Up/Down scroll by 60 px unless the caret
  is inside a multi-line prompt (not on its first or last line).
  PageUp/PageDown scroll by 90% of the height.
- **Filters** ("each component... should be filterable to remove noise",
  "add filters at the top of the chat, eg: i only want to see tool calls"):
  a row at the top of the chat: "All" (`󰈲`) and a chip per (no "Show"
  label before them: "remove "show" label")
  kind the chat has, each with an icon and its count: `󰀄` You (rose), `󰚩`
  Claude (iris), `󰧑` Thinking (gold), `󱜺` Questions (foam), `󰖷` Tools
  (pine), `󰀨` Errors (love), `󰷈` Changes (diff green, `#a3be8c`) ("just
  make sure they have icons and it's clear"; "make the filter icons on the
  top distinct"; "fix these icons… colors": no chip icon is grey, Tools was
  subtle): each its own shape and colour, lit or not; a picked chip is lit. Chip icons sit in a box as
  wide as the glyph draws (`ui::chip_glyph`, 0.75 rem): Material glyphs
  draw up to 0.92 em but advance 0.6 em, so unboxed they ran into the label.
  A click shows only that kind.
  Shift+click adds a kind or takes it away ("clicking a filter (anywhere)
  will always deselect all the existing ones and only select the one u
  clicked unless holding shift"; the plan's chips too). "All" clears the
  filter. A chip dragged onto another takes its place ("i should be able to
  re-arange the filter tabs by draggin"); the order is the drawer's, saved
  (`filter_order`), for every chat: `move_filter {kind, to}`,
  `state.filter_order`. Saved per
  chat (`Chat::filter`, kind names as the API's `kind`); `filter {chat?,
  kinds}`; `state.chat.filter`. A change re-measures the list.
- **Changes** ("a new filter called changes, it shows all the changes the
  agent did to my code base"; "should be able to easily scroll through code
  changes, comment, ask questions"): `changes` is a filter kind like the
  others (`Message::KINDS`), but not a message kind: it picks every tool
  call with a diff (`Message::is_change`), a subagent's too (they show here
  though not in the conversation). With it picked each change's diff shows
  whole (expanded), so the chat reads as a review, scrolled or stepped with
  j/k. Diffs are a longest-common-subsequence line diff
  (`chat::diff_lines`) with one line of context around each change and `⋯`
  for unchanged lines left out, so a whole-file change shows only what
  changed (past 4M cells it falls back to one removed-then-added block).
  - **Comment and ask**: a click on any diff line (in any tool card, not
    only under the filter) quotes it at the end of the prompt, under its
    file: `> /path` then ``> `+line` ``; more clicks on the same file add
    lines under the same heading, another file starts a new paragraph
    (`quote_line`). The user types their comment or question after it and
    sends it as a normal message: a review is a message.
  - **Hydrated by the agent** ("explain to the AI agent (new skill) how to
    hydrate this filter"): Edit and Write fill it on their own. Changes made
    otherwise (Bash: `sed -i`, formatters, generators, git) are added with
    the `change {chat?, path, before?, after?, text?}` action: the old text
    from file `before` (none: a new file) against file `after` (`path` by
    default; `/dev/null`: deleted), `text` the why, shown as the card's
    output. Files, not inline text, so a large file is not an argv limit;
    paths absolute; equal texts are refused (`… has no change`). It adds a
    completed `edit` tool card titled "Changed <path>". `drawer ctl` keeps
    `before` and `after` as text.
  - **The skill**: `drawer-changes` (home/dev/skills, linked into
    ~/.claude/skills, loaded into every new drawer chat via the settings
    file's `skills`) tells Claude when and how to call `change`, how to read
    a quoted line, and to keep changes small and easy to review ("the code
    changes must not be too big and easy to review"): one concern per
    change, minimal lines, formatting as its own change, Edit over a whole
    Write, a one-line why each, big tasks as a series of small steps.
- **Hidden** ("i should also be able to hide messages and a filter that
  shows hidden msgs"): "Hide" in a message's menu (`hide_message {chat?,
  message, hidden}`; not `hide`, which hides the drawer) keeps it out of
  every view but the `󰘓` Hidden chip (dusk orange `#d7827e`, counted like
  the rest). `hidden` is a filter kind (`Message::KINDS`), not a message
  kind: a hidden message shows only when it is picked, faded (60 %), and
  its menu then says "Show again". Kept per chat by index (`Chat::hidden`,
  saved), cut with the messages on a rewind as notes are; `messages` marks
  them `hidden: true`.
- **Saved and tags** ("i should also be able to right click and "tag",
  "save" chat bubbles"; "then have a saved filter, filters for each
  "tag""):
  - Save / Unsave in a message's menu, or `b`, is the old note under its new
    name (`note {message, noted}`, `Chat::bookmarks`; toast "Saved" / "No
    longer saved"). The `󰃀` Saved chip (iris) shows them: filter kind
    `saved`.
  - Tags are free text, several per message: `Chat::tags`, (message index,
    tag) pairs, saved with the chat, copied by a fork, cut on a rewind.
    `tag {chat?, message, tags}` sets a message's whole list: a `#` in front
    is dropped, spaces collapse, a comma splits. "Tag…" (`start_tag
    {chat?, message}`) opens a one-line field under the message holding its
    tags, comma-separated: Enter sets them, Esc gives up. It is the title
    editor's field (`renaming` with `tagging` set).
  - A tagged message shows its tags under it (`󰓹`, gold); a click on one
    shows all that have it. Each tag in the chat is a chip after the kinds,
    by name, with its count: filter kind `tag:<name>`. Tag chips do not
    drag. A picked tag no message has any more stays, at 0, until unpicked.
  - Filters add up: Saved and `bug` show what is either. Hidden messages
    stay hidden under both. `messages` gives `tags`, `state.chat.tags` each
    tag's count.
  - Saving, tagging and hiding keep the scroll where it is
    (`Chat::remark` splices only what changed; hiding used to jump to the
    bottom).
- **The plan is not in the conversation** ("never echo the plan twice in the
  chat as it's already in the sidebar"): plan messages show only in the
  todo sidebar, so the filters have no Plan chip.
- **Plan times** ("the plan should have "ago" things next to each item"):
  each step keeps `updated` (Unix seconds), the time its text or status last
  changed; an unchanged step keeps its old time when a new plan comes. The
  sidebar shows it as "5m ago" on the right of each step.
- **The todo sidebar** ("can i resize the plan sidebar?", "make its border
  lighter", "let me hide items in it", "make it scrollable if there are too
  many", "let me filter it by type"):
  - its inner edge drags it from 180 to 480 px (240 to start; saved as
    `todo_width`; `todo_sidebar {width?}`);
  - its edge is a quiet white line, the darker fill sets it apart;
  - the header stays, the steps scroll under it;
  - chips filter the steps by status: All, To do `󰝦`, Doing `󰪡`, Done `󰗠`
    (the steps' own icons and colours: iris empty circle, gold half circle,
    foam ticked circle; "same for Plan icons"; "fix these icons… colors":
    to do was muted grey, now iris), with counts,
    for every chat (`todo_filter {statuses}`, `state.todo_sidebar.filter`);
  - each step has a hide button (`󰈉`); "N hidden · show them" brings them
    back. Hidden steps are kept per chat by their text (`hide_todo {chat?,
    item?, hidden}`, `state.chat.todo_hidden`). "N of M" still counts every
    step.
- **Images open whole** ("clicking a thumbnail in the chat should expand
  it"): a click on a thumbnail (sent, or attached in the prompt) shows the
  image fitted over the drawer on a dark backdrop with its name; a click or
  Esc closes it. Action `view_image {path?}`.
- **Back to the bottom** ("when im half way scrolled (not touching the
  bottom) i should see an arrow btn somewhere to quickly go down"): scrolled
  up 48 px or more (`Chat::scrolled_up`, the same test that stops following
  new output), a round 󰁅 button shows at the bottom right of the
  conversation; a click scrolls to the newest output. When messages came
  while scrolled up ("if im scrolled up and new msgs appear it should show
  "3 new messages""), it is an iris-edged pill, "󰁅 3 new messages": new
  is the shown count past `Chat::seen`, the count when the list was last
  at the bottom (not saved).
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

### 3.4a Widgets

"agents can add widgets to the workspace; we only support 1 widget type for
now: list, exactly like the Plan except can add descriptions, agos,
visibilitys…; on click it does something (call one of the API/CLI actions);
the agent will simply use the API to control the widget, pushing JSON or a
format that takes less tokens"; "it can also control the position…, all
widgets go in the right sidebar only" (since 2026-12-17 the user places
them, below); "hyperlink items to external chrome
URLs"; "collapsable"; "a scrollbar when too big"; "i should also be able to
PIN list items"; "the plan one… should use same engine".

- A chat's widgets (`Chat::widgets`, saved) are lists in its sidebar, around
  the plan by `order` (smallest first, the plan 0). The focused pane also
  shows those of the tab's chats that have no pane, named with their chat.
- **One engine** (`drawer/widgets.rs`, `ui::list_items`) draws the plan and
  the widgets: a title line that folds the list, a count ("2 failed of 8"
  when something failed), then items: mark, text, a description under it, a
  short age ("5m"), what a click does (`󰏌` a web page, `󰐊` an action), and on
  hover `󰇘` and hide. A list taller than 35 % of the drawer scrolls by
  itself, with a scrollbar; alone it uses the whole sidebar. The sidebar
  scrolls too. Chips filter only the plan.
- **The line format** (`widget.rs`), about a third of the JSON's tokens:
  `[mark] text | description | @age | click | on done > hook | pinned |
  hidden`, parts in any order. Marks: `[ ]` to do, `[~]` doing, `[x]` done, `[!]` failed, none
  plain, `[-]` drops the line. Age: `@5m`, Unix or ISO; left out, when the
  line last changed. Click: a URL, or `> ` and a `drawer ctl` command, read
  by the same parser; a bad one is refused when the list is set, not when
  the user clicks. Text is an item's key: hidden and pinned go by it.
- `widget {chat?, id, title?, text?|patch?|items?, order?, collapsed?,
  command?, every?}` sets only what is given; `patch` changes only its lines.
  `--text -` and `--patch -` read stdin. `pin_item`, `hide_todo {widget}`,
  `remove_widget`, `click_item`; id `todo` is the plan, so `widget todo
  --patch "[x] Build"` is how agents now keep it.
- **Live** ("suggestions on how to keep it in real time"): with a `command`
  the drawer runs it in the chat's folder every `every` seconds (5 at least,
  60 by default) while the chat's tab is on screen, 60 s at most, and takes
  its output as the list. A failure shows in the list, in red, and in
  `state` (`chat.widgets[].error`). No tokens are spent.
- **Hooks** ("add middleware before item add, after etc so when items in the
  list get added i get a notification popup", "the widget should have hooks",
  "line items have hooks"): `widget --hooks '{"done": "…"}'` on a list, the
  plan too, or ` | on done > …` on an item. A blank one takes it away.
  - Events (`widget::HOOKS`): `add`, `change` (mark or description), `done`,
    `fail`, `remove`; items have all but `add`. One hook runs once for all
    the items of an update. A hook that changes a list runs no more hooks.
  - `before` (lists only) is a shell command: added and changed lines wait,
    go to its input, and those it prints are let in, as it changed them.
  - A hook is an action as in a click, or `$ ` and a shell command, run in
    the chat's folder for 30 s at most, the lines on its input, with
    `DRAWER_CHAT`, `DRAWER_LIST`, `DRAWER_EVENT` and `DRAWER_ITEM` set.
  - `{item}`, `{note}` and `{list}` are filled in only for `notify`, `say`
    and `send` (there not at its start, where "!" would run a command): an
    item's text may be anyone's, a pull request's title say. Elsewhere they
    are refused when the hook is set; `$DRAWER_ITEM` is the way.
  - **By default new items pop up** (`widget::ON_ADD`, `notify "New in
    {list}: {item}"`), in every list and the plan. Not for what first fills a
    list, nor for the user's own edits. `{"add": ""}`, or "No popup for new
    items" in the list's menu, stops it.
  - A failing hook says so in a toast.
- A click that sends asks in that chat unless it names another. Only the
  user's own clicks run an item's click, and its menu shows the command
  first. Hooks run by themselves; both menus list them.
- **Placing them is the user's** ("allow the user to re-arrange the widget
  positions by dragging AND … layout settings in a new settings page"; "they
  all will be in the same block"; "the agent cant say put this on the left
  or right"; 2026-12-17): the plan and the widgets are one block. Dragging
  a list onto another puts it there (`move_widget {chat?, id, to}`, also
  Move up/down in its menu); every list there is then `moved`, and an
  agent's `order` no longer moves it. Where the block goes (left or right),
  whole or a strip, and its width are on the settings page's Layout
  section (`todo_sidebar`). Agents add and fill widgets; skill says not to
  place them.
- **Shared widgets** ("a global concept, one instance reused by every chat
  that asks for it"; 2026-12-18): `widget {…, shared: true}` makes `id` the
  shared widget, kept once in chats.json (`shared_widgets`), not in a chat.
  Title, text, patch, items, command, every and hooks all act on that one
  list, and the chat given starts showing it (its own list of that id, if
  any, becomes the shared one when there is none yet). A chat that shows it
  holds only a `shared` entry of that id: its place, `moved` and fold, so
  each sidebar orders and folds it as its own; hidden and pinned items are
  the list's. `use_widget {chat?, id, used}` shows or hides it in a chat.
  Every chat showing it shows the same items at once. Its command runs once,
  in the folder of the first chat on screen that shows it, while any is;
  hooks fire once per change, for the chat the change came through; a click
  sends in the chat it was clicked in. `remove_widget` in a chat stops
  showing it there; once no chat shows it (also when the last such chat is
  deleted, at the next start) it is deleted. `state` lists them at the top
  (`shared_widgets`, each with `chats`), and `chat.widgets` gives a shared
  one as it shows, with `shared: true`. Its header has `󰌹` before the title.
  The plan and `related` are each chat's own and cannot be shared.
- Menus: a widget's `󰇘` (Fold, Move up/down, Refresh now, Stop running, No
  popup for new items / Pop up new items, Stop on done: …, Remove; the plan
  has one for its popups and hooks); an item's (Open in the browser or Run: …, Ask about it…, Pin to
  top, Hide).
- **A Linear ticket** (`linear {chat?, ticket}`, `drawer/linear.rs`; "build
  a LINEAR widget… filling uses Linear's MCP tools, which only an agent has",
  2026-12-18): `ticket` is a key (`ENG-123`) or its URL (the part after
  `/issue/`); only letters, digits and one `-` pass, as the key goes into a
  prompt and a shell command. It makes or reuses the shared widget
  `linear:<KEY>` (its Refresh row patched to `[~] refreshing…`, `add`
  popups off; `widget {shared}` shows it in the chat too), and sends
  `drawer/linear.md` to one background chat titled "Linear refresh"
  (`new_chat {background}`, found again by its title, made if gone), which
  answers as `chat`. That chat reads the ticket with the Linear MCP
  (`get_issue`, `list_comments`) and writes the whole list with `widget
  --shared true`: a pinned `[x] Refresh | refreshed | > linear <KEY>` first
  (its age is when it last ran, as the description changed), the ticket
  (status, assignee), each sub-issue, each linked pull request or branch,
  each comment (author, first line), every line's click its Linear or GitHub
  URL. No timer: a refresh is a Claude turn, so only a click (or `linear`
  again) runs one. Not signed in, the list is the Refresh row and one `[!]`
  row saying so, linking the connector settings.
- **A GitHub pull request** (`github {chat?, pr}`, `github.rs`; "build a
  GITHUB PR widget… filled for free by a command", 2026-12-18): `pr` is
  `owner/repo#N` or its URL (`github.com/owner/repo/pull/N…`); only GitHub's
  name characters pass, as it goes into a shell command. It makes or reuses
  the shared widget `gh:owner/repo#N` (title `owner/repo#N`) and shows it in
  the chat, with `command` `drawer gh-pr 'owner/repo#N'` every 60 s, so no
  tokens are spent. That subcommand runs `gh pr view --json
  title,state,url,commits,comments,reviews,statusCheckRollup` and `gh api
  --paginate repos/…/pulls/N/comments`, and prints: the pull request pinned
  first (`[x]` merged, `[!]` a check failed, `[~]` checks running, `[ ]`
  open, no mark closed; state and checks passed, failed, running), every
  commit (short sha and first line, author, age, its page under the pull
  request), then every comment, review (not the empty "commented" ones that
  only hold review comments) and review comment (author and first line,
  what it is, age, its link), oldest first. A `|` in a text becomes `¦`.
  gh not logged in, the pull request not found, gh missing or failing: one
  `[!]` row says which, the command still succeeding.
- **Agents are taught it** (`skill/widgets.md`, in every chat's prompt whatever
  skills are loaded): the format, the three ways to keep a list live
  (cheapest first), and some 25 lists worth making for dev work. It also asks
  them to **tag** key messages ("always tag chats for some stuff"): `tag`
  without a message tags the last one Claude wrote, with `reply` the one that
  ends the turn (`Chat::reply_tags`).

### 3.4b The sidebar, collapsed

"when i close the right sidebar the UI looks ugly fix it", then "preview
more of the sidebar's elements when it is that small, like show icons or
something": the strip is 2.75 rem wide, with the chevron that opens it at
the top and a hairline under it, then a preview per list, from the top, in
the order the whole sidebar shows them, evenly spaced and centred, so it
reads the same on the left or the right. A preview (`widget::preview`) is:

- its mark in a tinted square: the plan's check, a widget's initial. Tinted
  love while any item failed, else gold while one is in progress, foam when
  every marked item is done, else subtle;
- "done/total" of its marked items (a list with none marked: its size);
- a 1.5 rem bar of the share done, in the same tint (not for unmarked lists);
- the number failed, in love, when any did;
- on hover a tooltip: its title and counts ("CI · 3 of 8 done · 1 failed"),
  then "Now: …" for each step in progress and "Failed: …" for each failed
  one, three of each and "+N more".

A click on a preview expands the sidebar, unfolds that list if it was
folded and scrolls it to the top; the rest of the strip expands it as it
is. More previews than the window's height scroll, rather than spill past it.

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

### 3.5a `>` other chats

"i should also be able to do ">" which shows autocomplete of all running
agents to ref it", "and make the ... key configurable in settings":
- A word starting with the agent key (`>` unless set otherwise) lists the
  other open chats, working ones first, matched on title or id, each with
  its id and state (working, waiting, idle). Tab writes `[title](drawer://chat/N)`:
  the agent reads the id from it, and the drawer draws it as a link to the
  tab.
- The key is one of `>`, `#`, `%`, `&`, `^`, `+` (not `/`, `@` or `!`, which
  mean something already): on the settings page, `agent_key {key}`,
  `state.agent_key`, and `agent_key` in the settings file.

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
- A chip with the agent's name ("Claude", "Codex") shows while the session
  starts.
- **The model menu lists both agents' models**, Claude's and OpenAI's ("add
  support for OpenAI models"). One of the other agent's hands the chat over
  (3.7a). `state.models` has what each agent offered last; an agent never
  started yet is listed by its name alone.
- **Which models it lists** ("in settings page, allow me to select which
  models i want"): the settings page has a chip per model, grouped by agent,
  lit when shown; `show_model {model, shown}`, saved as `hidden_models` (also
  in the settings file). Hidden rather than shown ones are kept, so a new
  model appears by itself. The one in use is always listed.
- The folder chip is described in 3.1.
- A `vim` chip, lit while vim editing is on for the chat; a click toggles it
  (3.2).

### 3.7a Two agents, and handing a chat over

"if we switch models mid session - how to carry context over - what do other
people do?" Within one agent a model change keeps the session, so nothing is
lost. Between agents no tool moves a live session: their stores, tools and
hidden reasoning differ. They hand over a transcript or a HANDOFF.md, or, as
Pi does, replay the messages in the other provider's format. The drawer holds
the whole conversation itself, so it hands that over:

- `agent {chat?, agent: claude|codex, model?}`, or a model of the other agent
  in the model menu. Refused while a turn runs.
- The next message is preceded by `<conversation-so-far>` (`Chat::handoff`):
  what was said in full, each tool call on one line, answers to questions, no
  thinking. Over 60,000 characters the oldest go first; the whole of it is in
  `$XDG_STATE_HOME/drawer/handoff/chat-N.md`, which the text names.
- The session left behind is kept (`Chat::parked`, with how much it saw), so
  going back resumes it and tells it only what it missed.
- The same is used where a session cannot go on by itself: one that cannot be
  resumed, and Retry or Edit with no cursor (3.12). `Chat::unseen` is the
  first message the session has not seen; `state.chat.unseen` shows it.
- Codex chats differ from Claude's: no cost in the footer, no 5h/7d meters
  there (the usage page has them), no MCP line (it lists Claude Code's
  servers), and Codex's own effort levels and modes. The todo list, widgets,
  tags, Changes, voice, queueing, questions and permissions are the same.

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
- **Context menus** ("add icons, better organize all the context menus tooo
  busyyyyy"; "and separators"): every row has an icon in its group's colour,
  groups are split by a line, longer lists are pages that replace the menu
  in place, with Back on top (`ui::context_menu(groups)`, `MenuItem`;
  `MenuFor::Ask`, `Tags`, `CloseTabs`). At most 10 rows at once. Esc or a
  click elsewhere closes it.
- Message menu ("should also have a context menu when clicking a bubble
  … presets: remember, ask various questions w/ pre-made questions,
  anything else u think is useful"): a right-click, or the `󰇘` badge beside
  the copy badge (on hover; a left click, since a click on text starts a
  selection).
  - Copy (only with a selection; Ctrl+C), Copy message;
  - Save / Unsave (`b`), Tag (a page: the chat's tags, ticked if on, a
    click toggles; Edit tags…; with no tags in the chat, straight to the
    field), Hide / Show again;
  - Ask (a page: Explain this, Why this way?, Alternatives?, What could go
    wrong?, How do you know?, Make it simpler; `menus::ASK`), sent at once;
    Quote in prompt, appended to the draft, for a question of one's own;
    Remember this, sent, asking Claude to save it to memory and, when it is
    about how to work, to the skill it belongs in or a new one, and say
    where. These act on the selection, else the whole message, quoted (`> `
    lines, cut at 2000 chars, `menus::quote`);
  - Retry and Edit (user messages only).
  Search in chat left the menu: Ctrl+F and the header's icon have it.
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
| `b` | Saves the picked message, or unsaves it (toast "Saved" / "No longer saved"). Saved ones get a faint iris outline. |
| Esc | Back to the prompt. |
| `i` / `a` / `o` | Back to the prompt, and the key goes on to Neovim, so it enters insert mode. |
| Anything else | Ignored while a message is picked. |

- Subagent steps are hidden, so positions in the list are not message
  indices. `Chat::shown()` maps between them. Search had a bug from this
  (fixed in 5e204aa).
- Saved messages (notes, in the API and the code) are stored per chat as
  message indices (`bookmarks`) and persisted. The footer shows "󰃀 N saved". Clicking it lists them by their first line.
  Clicking one jumps to its message.
- Clicking in the prompt does not un-pick the message. Use Esc or `i`.

### 3.12 Retry and Edit (rewind)

- Both are in a user message's right-click menu. Both cancel a running turn,
  truncate the chat at that message, and rewind the session to before it
  (`_session/rewind` to the message's cursor).
- Retry resends the same text and files. Edit puts the text back in the
  prompt (insert mode) and restores its files.
- A message with no cursor (the first; any in a Codex chat, as codex-acp has
  no rewind; ones from before rewind support) starts a new session that is
  told the conversation up to there (3.7a).
- Rewind only touches the conversation. File changes are not undone (Claude
  Code's `/rewind` can restore code; this cannot).

### 3.13 Header

Left to right: tabs; new chat `󰐕`; search `󰍉` (lit when open); history
`󰋚` (lit when open); settings `󰒓` (lit when open); docs `󰋖` (3.19); reload `󰑓`; close/hide
`󰅖`.

**Breadcrumb** ("there should also be a breadcrumb on top", 2026-12-18;
`Drawer::breadcrumb_bar`, `drawer/folders.rs`): a line at the top of the
focused chat, over the search and filter bars, of where the chat on screen
is: each folder of its path (3.1a, gold `󰉋`, top first), or, in no folder,
its project (iris `󰉋`, its working folder); then the chat that started it
(`Chat::parent`, foam `󰜴`), if any; then its title. Segments are split by
`󰅂`. A click on a folder unfolds it and the folders above it and shows the
chat list (`reveal_folder`); on a project, opens it and shows the list; on
the parent, opens that chat; on the title, starts renaming it. Narrow, the
middle segments give way first (each keeps 20 px; the first 48, the
title 96), cut off with an ellipsis. `state.chat.breadcrumb`: a list of
`{kind: folder|project|parent|chat, label, folder|chat}`.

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
- Hovering a tab shows its full title and id in a popup by the pointer
  ("hovering over a chat title in the tab sidebar should show a popup with
  the full title"; GPUI 0.2.2 has no tooltips, so it is the drawer's own,
  `hovered_tab`).
- A tab's right-click menu has "Copy chat ID (N)" ("copy the ID of that
  instance, for other agents"): the id on the clipboard and a toast;
  `copy_chat_id {chat}`.
- Tabs show plan progress ("the tabs should also show plan completion"):
  "done/total" after the title while the chat has a plan, foam when all done.

The settings page (`󰒓` in the tab bar, `toggle_settings`; "font size, tab
pos, zoom should be in a settings page") holds the width presets
25/33/50/75/100 % ("allow me to set the viewport to 100%"), the text size,
the background's opacity ("control transparency settings in settings";
"transparency should have off BTN and range from 25-95%"; "ensure there's
no dupl 100% btn"): Off (an opaque background), −, presets 25/50/75/95, +;
the label says the value ("Opacity 85%", "Opacity off"); picking a value
turns it on; saved; `opacity {percent?, transparent?}`, `state.opacity`,
`state.transparent`),
the tab bar's edge, whether a side bar shows names or marks, and a Layout
section for the plan and widgets (3.4a): Left/Right, Whole/A strip, and
200/240/320/400 px. The
position button, the presets and the text-size chips left the tab bar for
it, so it has: tabs, new chat, search, history, settings, reload, close. Its icons are 8 px apart ("add spacing between the icons in the tab
bar").

Text size: the GPUI rem size, default 16 px, range 12–24. Ctrl+= or Ctrl++
and Ctrl+- change it by 1. Ctrl+0 resets it. It is saved.

### 3.14 Footer (under the composer)

- **Usage line** (the context and tokens after the first usage update;
  the limits and the button always):
  - a context meter, "NN% of 1M" (iris, gold above 70%, love above 90%);
  - tokens in 󰁝 and out 󰁅, summed over the chat's turns (input counts
    cached reads and writes);
  - the plan's 5h and 7d limits as small meters;
  - at the line's end, beside them, the usage page's button `󰄨`
    (`toggle_usage`, lit while the page is open, 3.20). It moved here from
    the tab bar ("move analytics icon in the footer", 2026-12-18), so it
    is in the same place whichever edge the tab bar is on. The usage page
    keeps this line under it, so the lit button closes it again.
  - **What it costs at API prices**, "$ 4.37 API" ("include the real
    API/claude cost in the footer somewhere"; before, it was left out as it
    is not a charge on the subscription). It is Claude Code's own figure,
    `total_cost_usd` of its result messages, asked for with
    `_meta.claudeCode.emitRawSDKMessages` and read from
    `_claude/sdkMessage`. That counts from the process's start, so
    `Meta.cost` adds only what came since the last (`session_cost`).
- **Activity line**:
  - "<Mode> mode on" when the mode is not `default` (for example "Auto mode
    on");
  - "N shells": running `execute` tools;
  - "N subagents: name, name": running Task/think tools with steps;
  - MCP servers as "First, +N more". It is gold when any server is not
    connected. A click opens the list with a check for connected servers, and
    "sign in with /mcp in a terminal" for those that need auth.
  - "N saved".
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
    sticky and never focuses, and picom blurs) at the top middle of the
    focused workspace ("the toaster should be middle of screen (top) not
    right, and in settings allow me to configure POS", 2026-12-17), stacking
    away from the edge under (or over) any still shown. Settings, Notifications:
    Top left, Top, Top right, Bottom left, Bottom, Bottom right
    (`banner_position`, also in the settings file; `banner_position
    {position}`; saved). It slides in from its side in a corner, from above
    or below in the middle. It looks like a macOS
    banner: an 18 px rounded glass card, a rounded-square app icon (iris, or
    love when it asks), the chat's title in semibold, "asks"/"done", and two
    lines of body, its newlines and runs of spaces made one space (a clamp
    counts each hard line apart, so a body with blank lines spilled out of
    the card). It slides and fades in. A click shows the drawer on that
    chat and dismisses it. It goes by itself after 6 s, or 20 s when it asks.
  - **`notify {chat?, text}`** shows the same popup with `text`, drawer
    hidden or not, without a sound; a click opens the chat. It is what hooks
    use (3.4a), and it goes in the queue.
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

### 3.16a Settings file

"make sure all settings can be set in a JSON file (or yaml)", "and commited
to my nix cfg":
- `~/.config/drawer/settings.json` (`$DRAWER_SETTINGS` overrides the path;
  `src/settings.rs`), written by home-manager from
  `home/desktop/apps/drawer.nix` (linked, read-only). JSON, not YAML: the
  drawer already has serde_json, and Nix writes JSON with `builtins.toJSON`.
- Settings: `width`, `text_size`, `opacity`, `transparent`, `tab_side`,
  `tabs_collapsed`, `banner_position`, `diff_split`, `todos_board`, `todo_left`, `todo_collapsed`, `todo_width`, `skills`,
  `filter_order`, `agent_key`, `hidden_models`, `language`, `voice_hooks`
  (3.18), `finder` (3.22). All optional; an unknown name is refused (a typo is not
  silently ignored). `drawer api --settings` prints the JSON Schema.
- Read at every start and reload, after the saved state, so the file wins:
  the Nix config is the source of truth. Changes in the settings page last
  until the next start. Values are clamped as the actions clamp them;
  unknown skills are dropped with a toast.
- A file that cannot be read or parsed changes nothing; a toast and stderr
  say why. No file changes nothing.
- Not in it: per-chat state (vim, filters, folder, model), the panes, and
  `push` (a command-line flag).

### 3.17 Panes (tmux-style splits)

"now add split window support", "i should be able to split panes like
tmux", "see two agents side bar side or in a grid", "using my tmux-like
keybinds in my nix config, pls see herdr/tmux/ghostty".

- Each tab has its own split, a tree as tmux's ("pane splitting, navigation
  should all be natual"): `Layout` is a chat or a split (`down` or beside) of
  parts with a share each. A split halves the focused pane only, whatever is
  around it. Each pane has a slim title line; the focused one is outlined in
  iris. (It was one grid of rows for the whole drawer.)
- The focused pane is the chat on screen (`active`): it alone has the
  prompt (one Neovim buffer is shown at a time), search, menus and footer.
  Every other pane shows its conversation, its todo list and its draft as
  static text. A click anywhere in one focuses it; a press on its text
  focuses it and starts the selection; a right-click focuses it and opens
  the menu. Selection, search tints, the picked message and the copied
  badge belong to the focused pane only.
- A split makes a new chat in the same tab (in the focused chat's folder), or
  takes the one given (`with`; Open beside / below), next to it in the strip
  too. Opening a chat of the tab that has a pane focuses that pane; one
  without takes the focused pane's place. A chat of another tab shows that
  tab, with its own split. Closing a chat drops its pane; closing a pane
  keeps the chat in the tab.
- Moving to a pane goes to the nearest one that way, the one last beside the
  focused pane's middle (`Layout::neighbour`), and leaves zoom.
- Zoom shows the focused pane alone until zoomed again.
- Keys (4.2) follow the user's Ghostty bindings
  (`home/desktop/apps/ghostty.nix`, after `home/shell/tmux.nix`): prefix
  Ctrl+B, then `%` split right, `"` split down, `x` close the pane or tab, `z`
  zoom, `h/j/k/l` focus, `o` the next pane, `c` a new tab, `n` a new tab
  that asks for its title, Tab the last tab,
  `r` rename the tab; bare Ctrl+h/j/k/l also focus while there is more
  than one pane, as vim-tmux-navigator does. Ctrl+B Ctrl+B sends Neovim its
  own Ctrl+B.
- **Closing asks first** ("a close confirm dialog when ctrl+x", "ctrl+b+x
  should close the pane/tab", "with confirmation!"): Ctrl+B x shows "Close
  the pane of "…"?" over the drawer, or "Close the tab "…"?" where the tab
  has one pane: then all its chats but the pinned ones close, as the menu's
  Close tab. y or Enter closes it, any other key (or No) keeps it, as tmux's
  `kill-pane? (y/n)`. A tab of only pinned chats is not asked about. The
  API's `close_pane` and `close` do not ask.
- **Resizing** ("i should be able to click and drag borders to resize
  windows exacly"): the 6 px strips between panes and between rows are the
  gaps, and dragging one moves it to the pointer exactly: the pane before it
  ends where the pointer is, and only the pane after it gives or takes room,
  down to 8% each. The shares are in the tab's layout, saved. A drag runs the
  same `resize_pane {chat?, width?, height?}` action the API has (shares from
  0 to 1 of the innermost split that way).
- The markdown and diff caches are swept once a frame, after every pane, so
  two panes do not evict each other's parsed messages.
- API: `split {down?, with?}`, `close_pane {chat?}`, `focus_pane {to}`,
  `zoom_pane`; `state.panes` (each chat with its `x`, `y`, `width` and
  `height` as shares of the whole) and `state.zoomed`.

### 3.18 Voice

"we need text to speech voice mode… i want to use a local model (free)", "the
BEST local modal", "for text2 speech", "we also need a way to ensure the
audio device is setup properly (mic)".

- **Reading aloud** (F3, the `󰕾` button; `voice {chat?, on}`, saved per
  chat): the chat's replies are read sentence by sentence as they are written
  (`voice::pieces`), so it starts before the reply ends. Code blocks are
  skipped, links read by their text, a table's row cell by cell. Questions
  are read too; for a permission it says only "May I run a command?". It
  falls silent when the user sends or opens the mic, or with "Stop reading"
  (`hush`). One message: Read aloud in its menu (`read_message`), or the
  `󰐊` play badge beside each reply's copy badge ("a play button next to each
  reply's copy button"): it reads that reply alone, stopping what was being
  read, and turns to a `󰓛` stop badge, shown without hover, while its own
  pieces play (each piece the speaker is handed is numbered, and the one
  being read decides; what is said after it does not keep the badge); a
  click there is `hush`. A speaker set aside for a new voice or language
  falls silent with it. `say {text}` reads anything.
- **Kept clips** ("a reply played a second time to start at once"): each
  piece read is kept as a WAV (24 kHz mono s16, 0600) in `/tmp/drawer-voice/`
  (0700; a link, or a folder another user owns, is not used at all, neither
  read nor written),
  named by a hash of its text, voice and language (`voice::clip`), so a
  change of voice or language never plays the wrong one. A piece with a clip
  plays from it, without starting the voice's server; one without is written
  beside it (`.part`) as it is made and put in place only whole, from a
  voice that ended well. At start the drawer deletes clips last written more
  than 7 days ago (`voice::clean`).
- **Voice** ("choose the reading voice in settings… alba as the default"):
  one of the 27 voices Pocket TTS publishes, the same names in each language
  (`voice::VOICES`: alba, anna, azelma, … vera), chips in Settings › Voice,
  `voice_name {name}`, `state.voice.voice` (and `voices`, the list). Saved in
  chats.json's `voice` (none: alba). Changing it ends the server, the next
  piece starts it in the new voice.
- **The speaker on the tab** ("have an icon next to the tab+chat that is
  playing the audio, similar to google chrome tabs and also allow me to mute
  from the tab"): `󰕾` before the tab's title (by the ×, the × would slide under a
  late click), and on the chat in the tab's strip, while
  its words are heard (until the last sentence has been played, not only
  made). A click mutes the chat: it falls silent at once and the icon turns
  to `󰖁`, which stays until a click unmutes it. What is written while muted is
  never read later. `mute {chat?, muted}`, `state.talking`,
  `state.chat.muted`; not saved. F3 or Read aloud unmutes.
  While the mic is open for a chat ("if im talking… it should show a speaker
  icon too in the tab"), its tab shows the same `󰕾`; a click there drops the
  dictation (`cancel_dictation`).
- **Dictation** (F2, the `󰍬` button; `dictate {chat?, send?}`): opens the mic,
  again writes what was said at the prompt's caret, Shift+F2 sends it. Esc
  drops it. A line over the prompt shows the level and the keys. At most 10
  minutes. A pause ends it with no key ("types in the text input without
  having to press anything"): 1.5 s under an eighth of the loudest yet, once
  that was a voice (`voice::is_quiet`), closes the mic and writes it down, as
  F2 would (sent, if it began with Shift+F2). Nothing is ended before words.
- **Spoken commands** ("a hook system… ON specific words DO X", "when i say
  send now it sends now", "when i say clear text it clears the text"): the
  settings file's `voice_hooks`, each `{words, run, language}`. Said at the
  end of a dictation (case and punctuation aside; the longest match wins),
  the words are not typed: what came before them is, then `run` runs, a
  `drawer ctl` action or `$ command`, as widget hooks (3.4a), in the
  dictating chat. The Nix config has "send now" (`send`) and "clear text"
  (`set_prompt ""`). Settings › Voice lists them ("registered in the UI…
  allow me to disable them… or disable for X time"): Off for 15 min, 1 h,
  8 h, or Off with no end, and Turn on; `voice_hook {words, on, minutes?}`
  (any minutes; none is no end), `state.voice.hooks` (`on`, `off_minutes`,
  `back_at`: Unix seconds it is on again). An off survives a restart ("a
  hook I turned off stays off"): saved in chats.json's `hooks_off`, words to
  an end in Unix seconds or null for none; an end passed is on again, and
  the settings redraw at that moment (`redraw_at_hook_ends`).
  Only those in the voice's language are heard.
- **Language** ("change the language… input and output to french, or
  italian", "the hooks need languages as well"): `en`, `fr` or `it`, the
  settings file's `language`, chips in Settings › Voice, `voice_language
  {language}`, `state.voice.language`. Replies are read in it (Pocket TTS's
  model of that language, in the chosen voice; changing it ends the server, the next
  piece starts the new one) and spoken commands heard in it. Dictation hears
  any of Parakeet's 25 languages without a setting.
- **The check** (Settings › Voice; `check_audio`, answered in `state.voice`):
  reads PipeWire's objects, then listens 4 s, shows the level and says what
  was heard. It tells apart: no mic at all; Bluetooth headphones in music mode, with a button for the
  control panel's meeting mode; muted or turned down; on but silent;
  dictation itself failing. Every F2 runs the first part: with no working mic
  it opens this page at Voice, which says why ("if there's no mic just fwd me
  to audio settings automatically").
- **Which mic** ("make it so if i wanted to, i can use my laptop mic", "also
  add the laptop mic to my settings UI"): Voice has a button for the one not
  in use, "Use the laptop mic" or "Use the headphones' mic" (meeting mode);
  `check_audio {mic: laptop|headphones}`. Both go through the control panel
  (`control-panel ctl laptop-mic on|off`, `ctl meeting on`), whose Sound card
  has a "Laptop mic" switch. The WirePlumber rule that disabled that mic is
  gone ("remove the wire rule").
- **The models** (`voice/default.nix`, researched and timed on this laptop,
  2026-12-15), pinned by hash, so nothing is downloaded or sent at run time:
  - Speech: Kyutai Pocket TTS 4.0.1, English, French and Italian, each with
    its own model (219 MB) and all 27 voices published for it
    (`voice/voices.nix`, pinned at one revision; MIT, weights and "alba"
    CC-BY-4.0), int8: first sound after 0.1 to 0.2 s, 4 to 5 times
    faster than real time on the CPU, 1.1 GB. Kokoro took about 2 s to its
    first sound. Gradium's Phonon 31M ranks a little higher in blind tests
    but is not in nixpkgs and was not tried.
  - Dictation: Moondream Parakeet Ultra int8 (CC-BY-4.0, 25 languages) on
    sherpa-onnx. Whisper large-v3-turbo on the GPU was slower (4.6 to 6.7 s
    against 0.5 to 1.2 s). Cohere Transcribe 2.0 Nano is more accurate but
    needs a newer sherpa-onnx than nixpkgs has.
- **How it runs** (`src/voice.rs`): `speak <port> [en|fr|it] [voice]` (English
  and alba by default) is Pocket TTS's server for that language and voice on
  127.0.0.1 and a free port, started by the first thing read (or by turning
  reading on) and ended after 5 idle minutes. A thread asks it with curl and
  feeds one `pw-play`, so sentences follow each other without a gap.
  `listen` (`voice/listen.c`, 60 lines on sherpa-onnx's C library) starts
  with the mic, so its model loads while the user talks: the text is there
  about half a second after F2. The sound goes from `pw-record` through
  memory to it, never to a file. Both end with the drawer
  (`setpriv --pdeathsig`).

### 3.19 Documentation

"generate docs/readme for users of the AI drawer… clean as hell", "same color
scheme as here", "show all shortcuts", "explain technical details (api)",
"add a button somewhere in the UI to open the docs".
- `docs/index.html`, one page in the drawer's colours with pictures of the
  real thing, opened by F1, the `󰋖` button or `docs` ("the ? should open
  chrome+docs"): `xdg-open`, then i3 focuses the browser window with the
  page's title (`i3::open_page`), as the desktop portal opens no local files. For users: it assumes
  the drawer is installed. Its table of commands is `drawer api`'s output,
  added at every build (`api.js`), so it cannot go stale; the rest is written
  by hand and **changes with the features**: a new key goes in its `KEYS`.
- `README.md` is the short version, pointing there.

### 3.20 Usage page

"a new usage page in ai drawer that shows all usage and analytics for both
platforms" (`󰄨` at the end of the footer's usage line, 3.14, `toggle_usage`,
`state.usage`):
- Each agent's plan limits with when they reset; tokens today, in 7 and in 30
  days; a chart of tokens by day, stacked by agent, with the numbers on hover;
  a table by model; the heaviest chats of the drawer.
- Read from the agents' own records (`src/usage.rs`), off the UI thread, each
  time the page opens: `~/.claude/projects/**/*.jsonl` (a message repeated
  across lines counts once) and `~/.codex/sessions/**/*.jsonl` (running totals,
  so the differences). Terminal use counts too, other computers' does not.
- Claude's limits are the last the drawer was told in a chat; Codex's are the
  last in its records. So both are as old as the last turn.
- Tokens, not money: both are subscriptions. The two chart colours were
  checked for colour blindness and contrast on the page's background.

### 3.21 Todos page

"a global todo list that finds all the plans (todo lists) of all the chats…
and groups them into one so it's easy to review… on its own page", "also
includes custom widgets where the widget type is TODO/plan" (`󰄲` in the tab
bar, `toggle_todos`, `state.view` `todos`):
- A section per chat that has a plan or a todo-like widget, open or in
  history: its title (a click opens the chat), `chat N`, and how many steps
  are left (pending or in progress); the most left first, then the newer.
- Under it, its plan and those widgets, drawn as in the sidebar (3.4a), so
  hiding, pinning, folding, clicks and menus work the same and change the
  same lists.
- A widget is todo-like by its id or title: `todo`, `plan`, `task` or
  `checklist` in it. Widgets have no type; a `kind` would be the step up if
  names miss lists.
- At the top, the total left and in how many chats.
- **Kanban layout** ("feat: add kanban layout", 2026-12-17): List (the
  sections above, the default) or Board, a List / Board switch at the
  page's top right and in settings (`todos_layout {board}`,
  `state.todos_board`, saved). The board has three columns, To do (pending,
  and a widget's failed or unmarked items; failed ones in love), In progress
  (gold) and Done (foam), each with its count. Every step is a card: its
  text, its chat's title under it; a click opens the chat. Hidden plan
  steps stay off it. Cards are not dragged between columns: a plan's
  statuses are the agent's.

### 3.22 Finder (Ctrl+P)

"we will want to be able to fuzzy find chats, etc", "should have a picker
and a previewer", "should be fully customizable", "the previewer will
preview all the content types we defined here" (2026-12-18;
`src/drawer/finder.rs`, on ui's picker, 7.5a):
- **Opening**: Ctrl+P, the tab bar's `󰈞`, or `find {source?, query?}`. A
  telescope-style window over the drawer: the results with the prompt line
  under them, the preview beside them (on top when the drawer is under
  800 px wide), "matches / total" in the prompt line.
- **Sources** (plain data, `finder::items`), in this order unless the
  settings say otherwise; `find {source}` lists one:
  `chats` (open and in history, newest first; the tab's mark: waiting,
  working, unread, scheduled, else a bubble, dim in history; detail: folder,
  agent, age; matched also on its folder, chat-list folder, tags and first
  message), `files` (the chat folder's, as `@` lists them, read off the UI
  thread and joining the list when in), `notes` (saved and tagged
  messages, each once with its `#tags`), `widgets` (each chat's plan and
  sidebar lists, with how many steps are left), `schedules` (cron, on or
  paused, runs), `changes` (every diff, newest first, its path relative to
  the chat's folder), `sessions` (Claude Code's and Codex's from a
  terminal, those no chat holds), `folders` (the chat list's, then each
  project: every folder chats work in), `actions` (every action, from the
  API's schema: a command palette).
- **Matching**: ui's fuzzy matcher (smart case, every word of the query in
  any order) over each item's text, which starts with its title; only the
  matched characters inside the title are lit.
- **Preview** of the picked item: a chat as a table (folder, agent and
  model, updated, messages, id) over its last 30 messages as a transcript;
  a file as an image, markdown drawn, or code coloured by its extension
  (256 KiB at most; "Binary file" for one with a NUL byte); a change as
  its diff (split as the chats' diffs are); a note as markdown; a plan or
  list as the sidebar's marked list; a schedule as a table (when, next,
  text, runs) with its last 10 runs (status, tokens, cost); a session,
  folder or project as a table (its chats, newest first); an action as its
  description and its `drawer ctl` line.
- **Opening the pick**: Enter (or a double click; `find_open {index?,
  alt}`): a chat shows; a file is attached to the next message; a note or
  change shows in its chat, picked as j/k pick it; a list's or schedule's
  chat shows; a session is imported as a chat; a folder opens in the chat
  list and its newest chat shows; a project's newest chat shows; an action
  without required fields runs, one with them is written into the prompt as
  `!drawer ctl <name> --<field> ` to fill in and send. Ctrl+Enter (or
  Shift+Enter, `alt`) does the other thing: a chat opens in a pane beside,
  a file in its app (`xdg-open`), a list shows the todos page, a schedule
  the schedules page, a project starts a new chat there.
- **Keys** while open (before Neovim): Up/Down, Ctrl+P/Ctrl+N or
  Ctrl+K/Ctrl+J move (wrapping); PageUp/PageDown, Ctrl+U/Ctrl+D a page;
  Enter, Ctrl+Enter open; the rest type the query in Neovim (buffer
  `find`, single line), so Esc leaves insert mode and Esc in normal mode
  closes it, as the search field does. A click picks a row.
- **Settings** (`finder` in the settings file, 3.16a): `layout`
  (`horizontal`, `vertical`, `flex`), `preview` (on/off), `preview_ratio`
  (0.1 to 0.9), `width` and `height` (shares of the drawer, 0.3 to 1),
  `prompt_position` (`top`, `bottom`), `sources` (which, in what order),
  `transcript` (messages a chat's preview shows), `wrap` (long lines in a
  file's preview).
- **Control**: `find`, `find_select {by?, index?}`, `find_open {index?,
  alt}`, `close_find`; `state.finder` (`source`, `query`, `total`,
  `matches`, `selected`, the first 50 `results`: `index`, `id`, `source`,
  `title`, `detail`), so it is driven and tested headlessly.
- Not done: syntax colours in a change's preview (its lines are plain), and
  ranking runs on the UI thread at each key (fine at `MAX_FILES` files).

## 4. Key bindings (complete)

### 4.1 Global (i3 and the bar)

| Key | Effect |
|---|---|
| `$mod+a` | Show, or hide if shown. |
| `$mod+Shift+a` | Show only, with tiled windows pushed aside: never hides, never starts a chat. |
| `$mod+n` | Show, or start a new chat if shown. |
| Bar block click / notification click | Show the chat that wants the user. |

### 4.2 Drawer keys (handled before Neovim)

| Key | Condition | Effect |
|---|---|---|
| Ctrl+Q | always | Hide (never quit). |
| F1 | | The documentation (3.19). |
| F2 / Shift+F2 | chat view | Open the mic; again, write what was said in the prompt / send it (3.18). |
| F3 | chat view | Read this chat's replies aloud, or no longer. |
| Esc | the mic is open | Close it and forget what it heard. |
| Ctrl+N / Ctrl+Shift+N | | New chat, in a tab of its own / in this tab. |
| Ctrl+W | not pinned, not the last | Close the chat. This takes the key from Neovim's insert-mode delete-word. |
| Ctrl+R | not renaming | Rename the chat. This takes the key from Neovim's redo. |
| Ctrl+Tab / Shift+Tab | | Next tab (wraps). |
| Ctrl+Shift+Tab | | Previous tab. |
| Ctrl+1 … Ctrl+8 | | Tab N in strip order (pinned first). |
| Ctrl+9 | | Last tab. |
| Ctrl+F | not renaming | Toggle search. |
| Ctrl+P | not renaming | The finder (3.22). Open, Up/Down, Ctrl+P/N, Ctrl+K/J move, PageUp/PageDown, Ctrl+U/D page, Enter / Ctrl+Enter open the pick. |
| Ctrl+C | a mouse selection exists | Copy it (else the key goes to Neovim). |
| Ctrl+Shift+Left / Ctrl+Shift+Right | | Width +5% / −5%. With Shift, so Ctrl+Left/Right stay Neovim's word jumps. |
| Ctrl+Up / Ctrl+Down | chat view | The messages sent in this chat back in the prompt, older / newer, as a shell's history; past the newest, the draft typed before ("ctrl+up should show latest msgs i put in text", "same for ctrl down"). Action `recall {chat?, by}`. |
| Ctrl+B, then `%` / `"` / `x` / `z` / `h` `j` `k` `l` / `o` | chat view | Split right / split down / close the pane, or the tab with its last pane, after a y/n confirm / zoom / focus a pane / the next pane, or the tab's next chat (3.17). Ctrl+B Ctrl+B is Neovim's Ctrl+B. |
| Ctrl+B, then `c` / `n` / `r` / Tab | chat view | New tab / new tab, asking for its title / rename the tab / back to the last tab. |
| Ctrl+B, then `]` / `[` | chat view | The next / previous related chat: the lead and the chats it started (3.1d). |
| Ctrl+H / Ctrl+L | one pane, several chats in the tab | The previous / next chat in it. |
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
  drag reorders, or moves a chat to another tab; `×` closes; `󰐃` on a pinned
  tab unpins; the wheel scrolls the strip.
- **Left edge**: drag to resize.
- **Filters**: click for only that kind, Shift+click to add or take away, drag
  to reorder.
- **The prompt's top edge**: drag for its height, double-click to reset.
- **Messages**:
  - drag selects text; double-click selects the block;
  - click a link to open it;
  - right-click, or the `󰇘` corner badge, opens the menu; the copy badge
    copies;
  - a diff line quotes itself in the prompt (Changes, 3.4).
- **Todo steps and widget items**: right-click, or the `󰇘` button, opens the
  menu; `󰏌` and `󰐊` do what the item does; a list's title folds it.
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

## 5. Claude Code and Codex / ACP integration (facts learned)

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

### 5.8 Pi (decided against for v1; proposed for v2, 8.0)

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

### 5.10 Codex through `codex-acp` (2026-12-16)

`codex-acp` 2.9.0 (nixpkgs) starts Codex's App Server; nixpkgs points its
`CODEX_PATH` at its own `codex`. GPT-6.3 Astra needs Codex 0.177 or newer.
Probed against a stand-in for OpenAI's server; where it differs from Claude's
adapter:

- **Signing in**: `session/new` fails with -32000; the drawer then calls
  `authenticate {methodId: "chat-gpt"}`, which opens the browser by itself.
- **Instructions** go in a top-level `systemPrompt: {mode: "append", content:
  [{type: "text", text}]}`. They are the same as Claude's, plus how Codex must
  run `drawer ctl` (`CODEX_PROMPT`).
- `session/resume` and `session/load` answer without a `sessionId`; resuming a
  session that is gone fails with -32603.
- **A prompt sent mid-turn waits** for the turn to end. To join it, the drawer
  sends `_session/steering` with `_meta.steering.idleBehavior:
  "promptRequired"`, and an ordinary prompt if that is the outcome.
- Command output comes in chunks, `_meta.terminal_output_delta.data`, which
  are added up. The chunks can miss some of it. `item/completed` has all of it,
  which codex-acp drops if anything was streamed, so `default.nix` patches it
  to pass it on as `_meta.terminal_output_whole`, which replaces the chunks.
- `usage_update` has only `used` and `size`. No rewind, no cursors, no cost.
- Options: `model`, `reasoning_effort`, `fast-mode`, `mode` (read-only,
  workspace-write, agent, agent-full-access), `collaboration_mode`.
- **Its sandbox** has no access to the drawer's socket, and `sudo` fails in
  it. `~/.codex/rules/drawer.rules` (home/dev/agents.nix) lets out `drawer ctl
  state|messages|tag|change` and `widget todo`, each only as a command by
  itself, not in a pipe. Not all of `drawer ctl`: its `shell` would let
  anything out. Other commands ask, or go to Codex's own reviewer. **Codex
  skips a rules file that is a symlink**, so it is installed as a copy.
- **The Stop hook** (`drawer hook stop`) is passed in `CODEX_CONFIG`. Codex
  runs a hook only once it is trusted: the drawer trusts that exact command
  and no other (`_codex/hooks/list`, `_codex/hooks/trust`), which Codex notes
  in `~/.codex/config.toml`. It also runs for the side session that writes
  the title (`transcript_path: null`), where the hook does nothing. What it
  says comes back as reply text with no message id; it is shown as a thought.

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
| 27 | The UI components must be dumb and live in their own package. | The `ui` crate takes plain values and callbacks only. The control panel (packages/control-panel) draws with the same crate, by path and without the `markdown` feature: UI either app needs goes there, not into one app. |
| 28 | No bloat (assistant logo and the like). | Removed in v1. |
| 29 | Must not drive the user's live screen in tests (xdotool clicks landed in the user's session). Restarting the drawer kills running turns, so only restart when the user is not mid-turn. | Process rules. Use Xvfb for UI tests (7.6). |
| 30 | "nothing happens" when sending must never happen silently. | The first UI had no backend. Errors now show in the chat. |
| 31 | Esc must not close the drawer. A second Esc in plain normal mode hid it for a while ("if im in normal mode and do esc again then close the drawer"); the user then asked to revert that ("remove the last \"Esc\" request revert it"). | Esc leaves insert mode, closes an open footer list, and stops a busy chat; nothing more. `:q` and Ctrl+Q hide. |
| 32 | No desktop notification for anything done through the API ("actions through API = no notification"). A chat asked to open a new tab notified, because the new tab took it off screen. | Notifications only while the drawer is hidden, and never for a turn started over the control socket (`Chat.quiet`). |
| 33 | Reload must keep the process recognisable. Re-exec through `/proc/self/exe` renamed it `exe`, so `pgrep -x drawer` missed it and a restart handed off to the old build. | Reload execs `current_exe()`, the binary's own path. |
| 34 | `$mod+Shift+a` must only show the drawer, making room, and never start a chat, whatever state the drawer is in. | `drawer --push` sends `show {push}` (no hide). A drawer it starts opens the saved chat, else the newest open one (`layout::starting_chat`); it makes one only when none is open. |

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
| `src/i3.rs` | `drawer_rect`, `place_window`, `place`, `hide`, `show`; `Rect` and `drawer_area` come from `ui::edge`, shared with the control panel's drawer. Shells out to `i3-msg` piped through `jq`. |
| `src/store.rs` | `chats.json` load and save. |
| `src/nvim.rs` | Spawns Neovim, a minimal hand-written msgpack codec, fire-and-forget notifications, events, and GPUI keystroke → Neovim notation. `Editing` says how a buffer is edited (`insert`, `single_line`, `cancels`, `vim`; `Editing::field` for titles and the search) and goes to Lua as a table. |
| `src/nvim.lua` | Runs in Neovim: buffers, keymaps, `:q` aliases, and pushes `state`/`submit`/`cancel`/`hide` with `rpcnotify` from autocmds. The channel is found as the `stdio` entry of `nvim_list_chans()`. |
| `src/agent.rs` | The ACP client for both agents (`Agent`): `Session` (send, cancel, answer, reply, set, rewind), the `Reader` thread, the `Event` enum, `Form::parse`, `list_sessions`, `fit_image`. |
| `src/usage.rs` | Tokens and limits from both agents' records (3.20). |
| `src/widget.rs` | The list widget, its line format, ages. |
| `src/schedule.rs` | Cron lines: parse, local time (the offset from `date +%z`), when a schedule is due, its next time (3.1b). |
| `src/voice.rs` | The speaker and listener threads, sentences out of markdown, the sound check. |
| `voice/` | The voice's Nix package and `listen.c` (3.18). |
| `docs/`, `README.md` | The user's documentation (3.19). |
| `src/chat.rs` | The data model (`Chat`, `Message`, `Meta`, `Prompt`), `apply(Event)`, turns, approvals, questions, cut, shell, markdown export, completions, file matching. |
| `src/clipboard.rs` | xclip TARGETS, uri-list and image paste. |
| `src/drawer/` | The `Drawer` view, split by concern: `mod.rs` (state, render), `action` (the `Action` enum and `Drawer::run`), `query` (the `Query` enum, state and message JSON, `wait`), `api` (the API reference generated from both enums' JSON Schema), `layout` (tabs and their split trees), `panes` (drawing and moving in them), `widgets` (the sidebar: the plan and the widgets), `todo` (the todo list's editor and diff), `voice` (reading, muting, dictation, the check), `usage` (the usage page), `window`, `chats`, `session`, `prompt`, `files`, `keys`, `search`, `tab_bar`, `conversation`, `history` (the chat list: folders, projects, scheduled, history), `scheduled` (schedules and read-only chats, their card and bar), `composer`, `menus`, `footer`, `format`, `memo` (per-render caches for markdown and diff colours). |
| `ui/src/` | Shared with the control panel. Components: button (chip, icon_button, meter, pill, segmented, thumbnail), form (card, row, sub_row, setting_row, switch, button, badge, icon, heading, Tooltip), composer, history row, list (scroll_list, scrollbar), menu (menu, context_menu, toast), message (bubbles, thought, plan, copyable, audio_chip), question card, resize handle, selectable text, slide-in, tabs, text field, tool card, picker and preview (7.5a), fuzzy (the matcher), theme (with glass and hairline), edge (where a drawer goes, through i3), and behind the default `markdown` feature highlight (syntect) and markdown (pulldown-cmark parser and renderer). |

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
    `bookmarks`, `vim` (default true), `voice`, `tab`, `widgets`, `agent`
    (default Claude), `parked`, `unseen` (3.7a), `in_folder`, `parent` (3.1d), `read_only`,
    `schedule` (`Schedule{cron, text, paused, since}`, 3.1b).
  - Skipped (not persisted): `commands`, `load`, `settings`, `busy`,
    `fork_of`, `unread`, `scroll`, `model` (asked for, until the session has
    it), `muted`.
- `Message`:
  - `User{text, files, cursor}`;
  - `Agent(text)`;
  - `Thought(text)`;
  - `Plan(entries)`;
  - `Question{form, picked, answer, request(skip)}`;
  - `Tool{id, title, kind, input, output, status, diff, parent, plan,
    approval(skip)}`;
  - `Error(text)`.
- `Meta{model, context, context_size, input, output, limits, cost,
  session_cost}`.
- `Widget{id, title, items, order, moved, collapsed, hidden, pinned, command,
  every, hooks}`; its items are plan entries with a `note`, a `click` and
  `hooks`.
- `Tab{id, name, active, layout}`; `zoomed` is not saved.
- `Prompt{text, cursor(skip), mode(skip), selection(skip)}`.
- The drawer saves, beside the chats: `active`, `width`, `text_size`,
  `skills` (names loaded into new chats' prompts; default `["drawer"]`) and
  `tabs`, `tab_side`,
  `tabs_collapsed`, `prompt_height`, `notifications` (the queue), `models`,
  `hidden_models`, `folded_folders` (folders by name, projects by path).
  (`history_open` was saved while history was a section of the chat list.)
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
- **Per chat**: the `claude-agent-acp` or `codex-acp` child; a stderr drain thread; a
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
| Codex sessions | `~/.codex/sessions` (via ACP) |
| Conversations handed over | `$XDG_STATE_HOME/drawer/handoff/chat-N.md` |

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
    - `PATH`: i3, jq, coreutils, neovim-unwrapped, xclip, claude-agent-acp, codex-acp,
      pipewire, curl, zenity;
    - `DRAWER_VOICE` (3.18), `DRAWER_DOCS` (3.19), `DRAWER_SOUNDS`.
  - The desktop item.
- The agents' host under Rex (8.0b) is the drawer binary itself (`drawer
  host`, run by its own store path), so it needs no package of its own;
  `rex` comes from the user's profile (`home/dev/rex.nix`), not the wrapper,
  and its absence only means the fallback.
- At first the lock was a copy of control-panel's, so they shared compiled
  GPUI. The markdown crates (pulldown-cmark, syntect, two-face) forced the
  drawer to vendor and build its own deps (about 10–20 minutes for a cold
  GPUI build).
- Desktop wiring:
  - `home/desktop/wm/i3.nix`: package, bindings, `for_window` rule, and
    the skill (`home.file`, section 11.5);
  - `home/desktop/wm/picom.nix`: glx backend, `dual_kawase` blur, strength
    7, blur only for the drawer, its banners and the control panel. The
    entries of `rules` need commas between them: without one picom refuses
    the whole config and does not start, and everything transparent (a
    banner's corners) is drawn black;
  - `system/desktop/fonts.nix`: Inter;
  - `home/desktop/wm/statusbar.nix`: the `drawer-status` block and the
    shared `showMarks`.
- Test build:
  `nix build --no-link --impure --expr '(builtins.getFlake (toString ./.)).nixosConfigurations.laptop.pkgs.drawer'`.
  Test results are in the inner `binary` derivation's log (`nix log`, strip
  ANSI codes).

### 7.5a The ui crate's picker (telescope-like finder parts)

`ui/src/fuzzy.rs`, `picker.rs` and `preview.rs`: the parts of a finder in
the look of Neovim's telescope, written for the drawer (Rosé Pine, glass),
generic over what is picked. The drawer's finder (3.22) is built on it.

- **Matching** (`ui::fuzzy`): `fuzzy_match(query, candidate)` gives a score
  and the matched char positions, the best alignment by dynamic
  programming (runs of characters, word starts after `/ _ - . space`,
  camelCase humps and an early start score higher; gaps cost a little).
  Smart case; each space-separated word must match. `substring_match` is
  the exact alternative; `rank_with` sorts by score, then shorter, then
  given order (an empty query keeps the order); `match_ranges` turns
  positions into byte ranges for highlights.
- **State** (`PickerState`, owned by the caller, works headless): items
  (`PickerItem`: `id`, `text` matched, `display`, `icon`, `detail`,
  `columns`), the query and text caret, the ranked results, the
  selection; `set_query`, `set_items` (keeps the selected id), `select`,
  `move_by` (wraps when `wrap`), `page` (by the drawn list's rows), and a
  replaceable `Matcher`. `step_selection` and `page_selection` are the pure
  movement rules.
- **Drawing** (`Picker::new(&state)`, a builder with defaults): results
  (a virtual `uniform_list`, the selected row tinted with a caret, matches
  in Gold) with the prompt line (`> `, the text field, `12 / 340`) under
  or over them, and the preview beside them, or on top when the window is
  narrower than the `Flex` width; each pane a `titled_box`, its title in
  the top border. Options: layout, preview on or off and its share,
  prompt position, the three titles, prefix, placeholder, caret,
  counter, empty text, `PickerStyle` (colours, match style, selection
  caret, which row parts show, column width, row height), a `RowRenderer`
  in place of `result_row`, and the `Previewer`. Keys are the caller's;
  `on_click` and `on_confirm` (double click) take the result's index.
  `floating` centres it on a glass panel.
- **Previews** (`Preview`, given the selected item): `text`, `code` (line
  numbers, a highlighted line scrolled to, syntax colours from
  `highlight` with the `markdown` feature), `markdown`, `image`, `diff`
  (the tool card's), `list` (`ListItem`s with marks), `table` (key and
  value), `transcript` (user and agent bubbles), `stack`, `element`,
  `empty`, each with a `title`.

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

## 8. v2 direction

### 8.0 Proposed: the same UI, from scratch, on Pi and Rex (2026-12-15)

Status: proposed, the user has not agreed to it yet, and nothing is built.
If agreed, it replaces the terminal-rendering plan below (8.1 to 8.5), which
stays as reference; 8.1's Rex facts still hold. The user's words:

> givin everyting we know, v2 should be:
> - from scratch
> - use same solution here
> - use PI as a backend
> - use Rex server as a backend

Read as: keep v1's native chat UI ("same solution here"), not a painted
terminal.

**Shape.** Rex runs the agents, Pi is the agent, the drawer is only a view.

- Each Pi chat is the real `pi` TUI in a Rex terminal block
  (`rex new … -- pi --session-id <id>`). It outlives the drawer, and Mac and
  iPhone show the same session through Rex.
- The drawer never reads that terminal. A **bridge**, a Pi extension, opens
  a Unix socket per session and speaks JSON lines: Pi's own events out
  (`message_update`, `tool_execution_*`, `agent_settled`, …), commands in
  (`sendUserMessage` with steer or followUp, `setModel`,
  `setThinkingLevel`, abort, fork). One state, two views: a prompt typed on
  the phone shows in the drawer, and the other way round.
- Rex has no chat block and its terminal writes are unordered (8.1), so a
  protocol inside the terminal was ruled out (8.3). The socket beside it
  avoids that, and libghostty, snapshots and key encoding with it.
- `pi --mode rpc` was the other way in: simpler, but the drawer would own
  the process, so a reload would end the turn and the phone would see
  nothing.

**Claude.** Pi should not run Claude on the subscription. Anthropic's legal
page (code.claude.com/docs/en/legal-and-compliance, read 2026-12-15) does
not permit routing requests through plan credentials on users' behalf, and
wants API keys for products built on it; signing in to the unmodified Claude
Code is allowed. It does not name Pi: applying it to Pi is our reading. So:
- Claude chats keep Claude Code, through v1's ACP adapter, run by a small
  host (`drawer host claude`) in a Rex block that serves the same socket
  protocol. A drawer reload then no longer ends a Claude turn either. The
  phone sees only the host's log for these.
- Claude through Pi stays possible with an API key, billed per token.
- Pi is signed in to `openai-codex` only today.

**The drawer, from scratch.**
- Models (session, chat, window) with views over them, not one `Drawer`
  (7.6, 12). A backend is one trait: start, send, stop, answer, set, events.
- Messages have stable ids. Pi's session entries have `id` and `parentId`
  already, so saved, tags, hidden and expanded survive a retry or a fork
  (7.6, 3).
- The agent's own session file is the transcript. The drawer stores only
  what is the user's: tags, saved, hidden, filters, drafts, names, order,
  panes (7.6, 6).
- i3 and bar updates by event, not polling (7.6, 5).
- Kept as they are: the `ui` crate, the Neovim prompt, `drawer ctl` and its
  generated reference, the settings file, the headless test run (11.6).

**What v1's features become.** Every one in section 3 stays, in the same UI:
filters, Changes, Saved, tags, Hidden, the menus and presets, "N new
messages", todo. What changes is the source:
- Todo: Pi's `todo.ts` extension owns the list, so there is no second list
  and no `drawer ctl todo`. The list goes into each run from
  `before_agent_start`; staleness is checked in `agent_before_settle`, which
  may ask for one more request (`continue: true`), once. Claude chats keep
  `drawer hook stop`.
- Changes: `edit` and `write` results, as now; for shell edits the bridge
  can compare files around a `bash` call, so the agent need not report them
  (inferred). The `change` action stays for the rest.
- Permissions and questions: `permission-modes.ts`, `guardrails.ts` and
  `questions.ts` ask in the TUI (`ctx.ui.select`, `confirm`, `input`). They
  must also ask over the bridge, first answer wins.

- Tabs with several chats, each tab with its split; widgets with their line
  format, click actions and live commands; the plan on the same engine; voice
  and the docs page: all the drawer's own, so they move over as they are.
  `widget.rs`, `layout.rs` and `voice.rs` know nothing of GPUI or Claude, on
  purpose. Pi agents learn widgets and tags from the same `skill/widgets.md`,
  through the bridge's system prompt.
- The cost: Pi reports each message's cost itself (inferred from its usage
  line; check in the spike). Claude chats keep Claude Code's figure.

**Spike first, then decide.** Throwaway; each can sink the plan:
1. The bridge streams a turn and takes a prompt while the TUI is open, with
   the drawer restarted mid-turn: nothing lost, nothing doubled.
2. A permission asked in both places and answered in either closes in both.
3. Fork and rewind from the bridge: the API gives them to command handlers
   only, so it must go through a registered command.
4. `rex new` starts it with the right folder and environment, and the block
   is found again after a drawer restart and after a Rex restart.

**Order.** Spike; bridge and Pi backend with a bare chat view; move the UI
over feature by feature; the Claude host; then retire v1. v1 stays the
daily drawer until v2 has everything in section 3.

**Risks.**
- The bridge depends on Pi's extension API, which moves with Pi: pin Pi and
  test the bridge in the Nix build.
- Two backends to keep up, because of the Claude terms. Dropping Claude
  Code later removes the host and the ACP code.
- v1's lesson 1 (7.6) was the chase after Claude Code's features. It stays
  for Claude chats, and is smaller for Pi, whose events are its public API.

### 8.0b Step one: v1 on Rex (built 2026-12-18)

The first step to v2: v1's UI and `drawer ctl` API exactly as they are, but
each chat's agent runs under the Rex server instead of as the drawer's child,
so a reload, a crash or a rebuild's restart no longer ends a session or the
turn running in it. This is 8.0's "`drawer host claude` in a Rex block",
built for both agents. Code: `src/host.rs` (the host, its framing, the names),
`src/agent.rs` (`Session::start` and `attach`), `src/drawer/session.rs`.

**The PTY never carries ACP.** A Rex block is a terminal: echo, CRLF, line
discipline, the snapshot and the spliced `rex1` APCs would all corrupt
JSON-RPC, and `terminal.write` is unordered (8.1, 8.3). So the block runs a
small host, `drawer host <spec>`, that owns the adapter process
(claude-agent-acp or codex-acp) through plain pipes, as the drawer did, and
serves its stdio on a Unix socket beside the terminal. The terminal only
shows a readable log for people (below).

- **Names, one per chat, from its id alone** (`host::label`, `host::socket`):
  Rex session `drawer-chat-<id>`, socket
  `$XDG_RUNTIME_DIR/drawer/hosts/chat-<id>.sock`. Nothing else is stored to
  find a host again: the chat id is the key, as the chat list already
  persists it. One Rex session per chat (not one block each in a shared
  session) so `rex kill` ends exactly one, and the Mac and iPhone list them by
  name.
- **The spec** (`chat-<id>.json`, mode 0600, read and deleted by the host):
  the program, its arguments, its folder and its whole environment (the
  drawer's own, with `PATH` from its wrapper, `DRAWER_CHAT`, `CODEX_CONFIG`,
  and no API keys). The Rex server's environment is not the drawer's, and
  `rex --env` is saved with the terminal and "not for secrets"; a file avoids
  both and any quoting through Rex.
- **Started** with `rex --autostart=false new drawer-chat-<id> --shell=none
  --cwd <folder> -- <drawer> host <spec>` (any session of that name killed
  first), then the drawer waits up to 3 s for the socket. `--autostart=false`
  so the drawer never starts a Rex server of its own outside systemd.
- **Ended on purpose** (the chat closed with no turn running, deleted, handed
  to the other agent, rewound without a cursor): dropping the `Session` runs
  `rex kill drawer-chat-<id>`, which hangs up the terminal, and with it the
  host and the adapter in its process group. A reload `exec`s and a crash
  drops nothing, so both leave the hosts running, which is the point.
- **The host ends** when its adapter does: it tells the drawer (`exited`,
  with the last lines of stderr), removes its socket and exits. The empty Rex
  session it leaves is killed by the drawer, then or at its next start.

**The socket's protocol** (`host::Frame`), newline-delimited both ways:

- Drawer → host: first a hello, `{"from": N}`, the journal number of the
  last agent line the drawer has applied (0 for a new session); then ACP
  JSON-RPC lines, passed to the adapter's stdin unchanged.
- Host → drawer: `<seq> <json>` for each line the adapter wrote, numbered
  from 1; `~ <json>` for a line sent again (below), which carries no number;
  `! <json>` for the host's own word: first `{"attached": {"next_id",
  "requests", "lost"}}`, last `{"exited": {"stderr"}}`.
- **The journal**: the host keeps every adapter line, numbered, up to 32 MiB
  (`host::JOURNAL`), oldest dropped first. On hello it replays the lines
  after `from`; when some of those were already dropped, `lost` is true and
  the chat says so.
- **What the host tracks**, since it sees both directions: the drawer's
  requests (id, method) until answered, and the agent's requests
  (permissions, questions) until answered. `attached.next_id` is the highest
  id used, so the new drawer's ids never collide; `attached.requests` are
  those not answered as of `from`, so a `session/prompt` answered in the
  replay still ends the turn, and one still running makes the chat busy.
- **Sent again** (`~`) on attach, before the replay: the last settings (the
  open session's `configOptions` or a `config_option_update`) and the last
  `available_commands_update`, since the chips and `/` commands are not
  saved; after the replay, every agent request still unanswered that came
  at or before `from`, so a pending permission or question gets its buttons
  back (a question already shown takes its request back rather than being
  added twice).
- One drawer at a time: a new connection replaces the old one.

**Finding them again.** A chat saves the number of the last host line it
applied (`Chat::host_seq`) in the same snapshot as its messages, so the two
always agree: a host line's events and its number arrive as one
`Event::Host`, applied in one update, so a save never falls between them. On start, every chat with a session id and a socket on disk is
attached at once (`Drawer::reattach_hosts`), shown or not, so a running
turn's output keeps coming, its notifications fire, and a scheduled run ends
as it should. A chat with no session id yet (it died in its handshake) is
started afresh. A socket that refuses the connection, or a host that does
not answer the hello within 2 s, is dead: its Rex session is killed and the
chat resumes its session as before (5.2). Rex sessions named
`drawer-chat-<id>` with no such chat, or no socket, are killed at start.

**Fallback.** No `rex` on PATH, Rex not running (`--autostart=false`
fails), or no socket within 3 s: the agent is spawned directly as before,
and the drawer logs why on stderr (`drawer: Rex: …`), once per start of a
session. `DRAWER_NO_REX=1` forces it (tests, a second drawer).

**Pending permissions and questions across a restart.** The adapter keeps
waiting; the request comes back with the reattach (above) and is answered
from the new drawer as before. A quest in its working stage answers it
itself, as it would have.

**What else Rex gives, and what is used.**
- Used: **program status** (OSC 7501, Rex's docs `build/program-status`).
  The host reports each chat's state into its terminal: `working` while a
  prompt is out, `blocked` with `kind=permission` or `question` and the ask
  as `msg`, `idle` after a cancel, `done` at a turn's end, `error` when the
  adapter dies, all with `app=claude` or `codex`. Rex's session picker and
  tab headers (Mac, iPhone) show them.
- Used: **a readable terminal.** The host prints the conversation into its
  terminal as it goes: the user's prompts (`›`), the agent's text, a line per
  tool call. So the Mac and iPhone clients, and `rex capture -s
  drawer-chat-<id>` on this machine, show what a chat is doing. Read-only:
  the host does not read the terminal's input.
- Later: **prompts and answers from the phone.** The host would read the
  terminal's input and send it as a prompt or an answer; the drawer would
  have to show a prompt it did not send (needs a host event for it).
- Later: **notifications to the phone.** Rex plans push for program status;
  until then the drawer's own banners stay the only ones (OSC 9/777 would
  duplicate them on the Mac).
- Later: **reading Rex's events in the drawer** (`program_status_changed`,
  `desktop_notification`): the drawer gets the same facts from ACP first
  hand, so they would only matter for sessions it did not start.
- Not needed: **Rex's Claude resume** (OSC 7577, `rex skill setup`): it
  restarts the `claude` TUI after a Rex restart. A Rex restart kills the
  host and adapter; the drawer sees the socket close (the turn, if one was
  running, ends with "Claude stopped") and resumes the session on the next
  message, as after any adapter crash.
- Later: **a terminal view of a session in the drawer**: needs v2's
  libghostty view (8.0a); `rex capture` covers a look today.
- Not used: **Tailscale** (`server.tailscale.*`): no new network access. The
  socket is local; the readable terminal reaches a phone only through Rex's
  own pairing, if the user turns it on.

**Limits** (shortcuts): starting a host blocks the UI thread for the `rex`
call and the socket wait (about 50 ms); a turn's token sum across prompts
that joined it is lost at a restart; the Stop hook's "todo updated this turn"
flag and the turn's reply tags are not saved, so a turn reattached mid-way may
be sent back once to update its list.

### 8.0a Earlier direction: Rex + libghostty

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

**Already on Rex (8.0b)**: each chat's agent runs under the Rex server
(`drawer host` in a `drawer-chat-<id>` session) and outlives the drawer;
the drawer reattaches at start, replaying what it missed. v2 keeps the
names and the reattach, and swaps the ACP host for the real TUI or Pi's
bridge.

**Kept as the drawer's own shell** (re-implement, mostly unchanged):
- window placement, sticky floating, snap-back, push mode, presets, resize,
  slide-in;
- single instance, the toggle and new and attend keys, hide-not-quit,
  reload;
- glass look, Rosé Pine, header, text size (it becomes the terminal font
  size);
- tabs (one per Rex block or session): new, close, rename, pin, reorder,
  Ctrl+Tab and Ctrl+1–9, tab marks;
- history (Rex sessions plus Claude Code sessions), as a page of its own,
  grouped by folder and project as the chat list is;
- the chat list (3.1a): the user's folders, and projects as Codex desktop
  and T3 Code have them, which in v2 is simply each block's cwd, with `+`
  starting a session there;
- sub-folders (3.1a): a folder stays a `/`-joined path on the session, the
  tree, folds and counts computed from the paths as now; the breadcrumb
  (3.13) a line over the block (folders or project, parent session, title);
- scheduled sessions (3.1b): the same cron engine, typing the text into the
  block's terminal through bracketed paste plus Enter; read-only becomes a
  block that takes no input (a terminal that ignores keys, with the same
  bar: Run now, Pause, Change time, Fork, Delete). Forking needs Claude
  Code's `--fork-session` (inferred);
- widget placement (3.4a): one block the user drags into order and places
  from the settings page's Layout; agents only add and fill lists;
- shared widgets (3.4a): one list kept by the drawer, shown in every
  session that uses it, each placing and folding it as its own; its command
  runs once for all of them;
- pull request widgets (3.4a, `github`): the same shared `gh:owner/repo#N`
  list and `drawer gh-pr` command, run by the drawer as now;
- Linear ticket widgets (3.4a, `linear`): the same shared `linear:<KEY>`
  list, filled by one background session sent `linear.md`, refreshed only
  from its Refresh row;
- notifications and bar counts, now driven by Rex `desktop_notification` and
  `program_status_changed`, fed by Claude Code's terminal notifications
  (`preferredNotifChannel` set to OSC 777/9) and hooks (Notification, Stop,
  UserPromptSubmit, PreToolUse) that emit OSC 7501, or that talk to the
  drawer directly;
- the MCP footer (it can keep polling `claude mcp list`).
- the finder (3.22): the same sources and previews over the drawer's own
  data; a session's transcript comes from its JSONL rather than messages,
  and changes from Rex's file events (inferred).
- background sessions (`new_chat {background}`, 3.1): a block and its tab
  made without taking focus, for quest workers and scripts;
- related chats (3.1d): a block started by another's `drawer ctl` keeps its
  `parent` (`DRAWER_CHAT` is set in every block's environment), is listed
  under it, fills the lead's "Related chats" list, and Ctrl+B ] / [ step
  through the group;
- tabs holding several sessions, Ctrl+B n asking for a title, widgets and
  their hooks and popups (3.4a), the docs page (3.19), and
  dictation (3.18), which types into the terminal, ends on a pause and runs
  spoken commands, in the voice's language; reading aloud needs the
  transcript JSONL, as the filters do;
- spoken commands turned off for 15 min, 1 h, 8 h or with no end, the off
  saved across restarts (3.18), a drawer pref as before;
- reading aloud (3.18): the play/stop badge on each reply, clips kept in
  `/tmp/drawer-voice/` for a week, and the voice, a saved pref with its
  settings chips and `voice_name`;
- panes: the split tree, Ctrl+B keys, the close confirm (pane or tab), and dragging borders to
  resize; each pane holds a terminal instead of a conversation;
- the tab bar on any edge, the herdr-style sidebar and its folded strip,
  plan progress on tabs, the settings page, the todos page (3.21: every
  session's plan and todo-like widgets, by session);
- the drawer's own notifications: banners, sounds and the queue, fed by the
  same hooks;
- scheduled runs that check Claude's windows first, predicted from the
  last run, retried every 10 minutes and given up after 6 tries with a red
  error; and each run's CPU time and peak memory, from the block's
  processes (in v2, the Rex block's process tree rather than `DRAWER_CHAT`);
- the todo sidebar, with "ago" per step and editing sent as a diff. In v2
  the list comes from Claude Code's TodoWrite (hooks or transcript), not
  ACP plan updates. Its status chips keep their colours (to do iris, doing
  gold, done foam; none grey). Its strip (3.4b) previews each list: mark,
  count, bar, failed, the current step in a tooltip, a click opening it;
- **the todo list never stale**: the same `drawer hook stop` Stop hook
  (with `DRAWER_CHAT` in each block's environment), checking the list
  TodoWrite feeds and naming TodoWrite, not `drawer ctl todo`, in its
  reason; and the list as it stands added through a UserPromptSubmit hook's `additionalContext`
  instead of the prompt text; the step menu (Was it done?, Where does it
  stand?, Do this next, Break it down, Still needed?, Ask about it…, Mark
  done, Hide) sends into the terminal through bracketed paste;
- **message presets** (Remember this, the ask presets, Quote in prompt),
  over a selection in the terminal (libghostty selection) rather than a
  message: the menu opens on the selection and pastes the quoted preset;
- **"N new messages"** on the back-to-bottom button, counted in terminal
  rows or prompt marks (OSC 133) rather than messages (inferred);
- **the Changes review** (§3.4), as a side view beside the terminal, since
  a terminal has no structured diffs: every change in the session, each
  diff whole (LCS, one line of context, `⋯` gaps), scrolled or stepped
  with j/k; a click on a diff line quotes it (`> /path`, ``> `+line` ``)
  into the prompt (in v2, pasted into the terminal through bracketed
  paste) to comment or ask. It is fed by PostToolUse hooks on Edit, Write
  and MultiEdit (the tool input gives the old and new text) and by the same
  `change {chat?, path, before?, after?, text?}` action, so the
  `drawer-changes` skill (fill it for shell edits; keep each change small,
  one concern, with a one-line why) carries over unchanged. It opens from a
  button in the same diff green; the filter chips themselves go (below).
- **`$mod+Shift+a` only shows** (with push), never hides and never starts
  a chat; a drawer started by it opens the saved chat, else the newest open
  one, and makes a chat only when none is open at all.
- **The answer card**: a row per question a reply asks in its text (the
  quest's ❓/➡️ rounds, or closing questions), with answers to click,
  Yes/No, a field each, "Use recommended" and one Submit. It reads the text
  of the last reply, which Rex's transcript still gives, and sends through
  `paste`; it is drawn over or beside the terminal.
- **Codex as a second agent, and the handoff** (3.7a): a block runs
  `codex` instead of `claude`, so a session is either agent's; `agent
  {chat?, agent, model?}` or a model of the other agent starts the other
  CLI in the block and pastes `<conversation-so-far>` (built from the
  transcript JSONL of either agent, not from the drawer's messages, with
  the same 60,000-character cap and `handoff/chat-N.md`) before the next
  message; the session left behind is kept so going back resumes it with
  only what it missed (inferred: Codex's TUI takes bracketed paste too).
- **The usage page** (3.20): unchanged, since it already reads both
  agents' own records (`~/.claude/projects`, `~/.codex/sessions`) rather
  than the session; Claude's limits come from the status line instead of
  ACP. Its button `󰄨` is in the footer's usage line, beside the limits
  (3.14), no longer in the tab bar.
- **The model list setting** (3.7): the settings page's chip per model,
  `show_model`, `hidden_models`; in v2 it filters the drawer's own menu of
  both agents' models (the one that hands over), since `/model` inside a
  block only knows its own agent's.
- **The speaker and mute icon on tabs** (3.18): `󰕾` while a block's words
  are read or its mic is open, a click muting it (`󰖁`) or dropping the
  dictation; `mute {chat?, muted}`, not saved.
- **Banner position** (3.15): the six places (`banner_position`, saved,
  in the settings file); banners stay the drawer's own windows.
- **The todos page's board** (3.21): List or Board (`todos_layout
  {board}`, saved), three columns To do, In progress, Done, a card per
  step with its session's title, cards not dragged.
- **Side-by-side diffs** (3.4): the Diffs setting (`diff_view {split}`,
  saved) applies to the Changes side view; Claude Code's own diffs in the
  terminal stay as its TUI draws them.
- **Quests** (3.1c): the flag button and `quest {folder?, text?}`, the
  brief (`quest.md`, from mattpocock/skills and obra/superpowers), the
  `Quest` folder, `quest_stage` (asking, working, done); while working,
  permissions in the folder's blocks are allowed once and questions
  skipped, through Claude Code's PermissionRequest hook or
  `--dangerously-skip-permissions` in workers' blocks rather than ACP
  (inferred), and the Stop hook keeps a working lead going.
- **The Schedules page** (3.1b): the same page, `toggle_schedules` and
  `schedules_layout {graph}`, from the same run log; `state.schedules`
  with the 20 newest runs a chat, and the `runs` query for all. The run
  rules carry over: the last run not skipped is the one a turn ends, a
  run still running at load is lost, a fork takes no runs.
- **The runs graph** (3.1b): unchanged, since it reads the run log the
  shell keeps (`Chat::runs`), with tokens from the block's status line.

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
- image paste, and Ctrl+G to edit the prompt in the real `$EDITOR`;
- the ui crate's picker (7.5a): finders over chats, files, sessions and
  messages are drawer UI over the terminal blocks, unchanged.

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
  rewind. The presets survive over selections (kept, above).
- Hiding messages and the Hidden filter: no messages to hide; could come
  back with filters over the transcript JSONL (inferred).
- Drag and drop, and clipboard files: paste paths through bracketed paste.
  Thumbnails and audio chips go.
- Chat bubbles and the per-chat folder chip: the folder is the block's cwd.
- Message filters (by kind) and the image viewer: a terminal has no kinds of
  message and no thumbnails. Filters could come back over the transcript
  JSONL in a side view (inferred).

- Tooltips on icon-only controls (1, `ui::Tip`): the panel's own buttons
  keep them; a terminal has no hover, so the block view names its keys in
  its status line instead (inferred).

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
- A Pi backend for non-Claude models was offered and not built; OpenAI's
  come through Codex (5.10).
- The v2 spike (8.3) has not started. The user chose to finish v1 features
  first, then asked for this spec "so when we make v2 we can rewrite from
  first principles".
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
  `attend`. `drawer --push` no longer sends `toggle-push` but `show
  {push}`, so `$mod+Shift+a` never hides.
- Requests reach the GPUI thread the way the bare words always did: the
  50 ms tick drains them (7.3).

### 11.2 Actions

`src/drawer/action.rs`. Where the UI asks with a dialog, the action takes
the path instead (`export {path}`, `set_folder {folder}`); without one it
opens the same dialog.

- **Window**: `show {push?}`, `hide`, `toggle {push?}`, `new_chat_or_show`,
  `attend`, `resize {percent}` (25 to 100), `text_size {size}`, `tab_bar
  {side?, collapsed?}`, `toggle_settings`, `toggle_usage`, `toggle_todos`, `toggle_schedules`,
  `schedules_layout {graph}` (3.1b), `view_image {path?}`,
  `resize_prompt {height}`, `notify {chat?, text}` (3.15),
  `clear_notifications`, `reload` (answers, then
  re-executes 200 ms later, as the first `drawer` on PATH outside
  `/nix/store`, the profile's link to the newest build; it used to re-execute
  its own store path, so a reload after a rebuild kept the old build).
- **Tabs and chats**: `new_chat {here?, folder?, background?, parent?}`, `open {chat}`, `step_tab {by}`,
  `step_chat {by}`, `step_related {by}` (3.1d), `last_tab`, `move_chat {chat?, to?}`, `docs`, `close
  {chat?, tab?}` (refused when pinned; `tab` here and in `rename`,
  `start_rename`, `pin` means the whole tab), `close_tabs {chat?, side:
  right|left|all}` (pinned tabs stay), `delete`, `start_rename`, `rename
  {title}`, `cancel_rename`, `fork {chat?, parent?}`, `pin {pinned}`, `move_tab {chat, to}`,
  `import {session}` (a session listed by `toggle_history`), `export
  {path?}`, `set_folder {folder?}`, `toggle_history`, `file_chat {chat?,
  folder?, tab?}`, `new_folder {chat?, tab?, parent?}`, `folder {folder, to?,
  folded?}`, `start_rename_folder {folder}`, `project {folder, folded}`
  (3.1a; a folder is a `/`-joined path, `file_chat` makes it, `folder`'s
  `to` is the new path and carries the sub-folders, blank moves what is in
  it up one level), `fold_related {chat, folded}` (3.1d). `drawer ctl` gives
  `new_chat` and `fork` a `parent`, its `DRAWER_CHAT`, when they name none.
- **Schedules and read-only chats**: `read_only {chat?, on}`, `schedule
  {chat?, cron, text?, paused?}`, `run_schedule {chat?}`, `start_schedule
  {chat?}` (3.1b).
- **Prompt**: `set_prompt {text}`, `keys {keys}` (Neovim notation, into the
  buffer being typed in), `send {text?, files?}` (without text: the prompt,
  through Neovim as Ctrl+Enter; mid-turn it joins the turn, as in the UI;
  `!cmd` runs a shell command), `stop`, `retry {message}`, `edit
  {message}`, `shell {command}`, `attach {files}`, `remove_file {index}`,
  `complete {index}`, `play {path}`.
- **Answering**: `answer {message?, choice?}` (choice: its number from 1 or
  its id; none: allow once), `pick {message?, field, option}`,
  `answer_question {message?, text?}` (text, else the prompt's, for a
  free-text field), `skip_question {message?}`, the answer card's
  `open_answers`, `fill_answer {row, text}`, `edit_answer {row}`,
  `use_recommended`, `submit_answers` (sends; answers `chat`), `cycle_mode`, `set
  {setting, value}` (validated against the setting's options),
  `toggle_menu {setting}`.
- **Conversation**: `expand {message, expanded}`, `copy_message {message}`,
  `copy_selection`, `note {message, noted}`, `hide_message {chat?,
  message, hidden}`, `tag {chat?, message, tags}`, `start_tag {chat?,
  message}`, `todo {items}` (the whole todo
  list: `[{content, status: pending|in_progress|completed}]`, applied as an
  ACP plan), `focus {message?}`, `scroll {by}`, `search {query?}`,
  `search_step {by}`, `close_search`, `find {source?, query?}`,
  `find_select {by?, index?}`, `find_open {index?, alt}`, `close_find`
  (3.22), `filter {chat?, kinds}` (kinds
  include `changes`, `hidden`, `saved` and `tag:<name>`), `change {chat?, path, before?, after?, text?}` (adds
  a change to the Changes filter),
  `toggle_footer_menu {menu:
  mcp|notes|skills}`, `close_menus`.
- **Widgets**: `widget` (`shared`: 3.4a), `use_widget {chat?, id, used}`, `pin_item`, `remove_widget`, `click_item`,
  `move_widget {chat?, id, to}`, `linear {chat?, ticket}` (answers the
  background `chat` that fills it), `github {chat?, pr}` (3.4a).
- **Voice**: `voice`, `mute {chat?, muted}`, `read_message`, `say`, `hush`, `dictate`,
  `cancel_dictation`, `check_audio`, `voice_language {language}`, `voice_name {name}`,
  `voice_hook {words, on, minutes?}` (3.18).
- **Panes**: `split {down?, with?}` (answers the `chat`), `close_pane
  {chat?}` (refused for the last pane), `focus_pane {to:
  left|right|up|down}`, `zoom_pane` (a toggle), `resize_pane {chat?,
  width?, height?}` (shares from 0 to 1).
- **Settings**: `agent {chat?, agent, model?}`, `show_model {model, shown}`,
  `vim {chat?, on}`, `skill {name, loaded}` (refused for a
  name not in `state.skills`; takes effect for sessions started after it).

Toggles in the UI are explicit in the API (`pin {pinned}`, `expand
{expanded}`, `note {noted}`): the click handler computes the new value.

### 11.3 Queries

`src/drawer/query.rs`.

- `notifications {since?}`: the notification queue, oldest first.
- `state {chat?}`: window (visible, push, width, percent, text size,
  view), active chat, `panes` (with their places) and `zoomed`, tabs in order (title,
  the chat shown, and `chats`: each with title, pinned, busy, unread,
  waiting), `voice` (speaking, listening, level, the last check), every chat with its folder and agent, its `parent` and `children` (3.1d), `folders` (the tree: `path`, `name`, `parent`, `depth`, `folded`, `count`), the chat's `breadcrumb` (3.13), stored sessions of both agents, `models`, `hidden_models`,
  `talking`, `usage`, `schedules` (3.1b: each chat with a schedule or
  runs, its `runs` count and its 20 newest in `last_runs`), `schedules_graph`,
  rename/search/focus/menu/footer/completion state, MCP servers, `skills`
  (each: name, description, loaded), and the
  chat's details: busy, waiting, queued prompts (`Session::queued`, the
  prompts not yet answered), prompt text and mode, `vim`, attached files, pending
  `!` output, settings with options, the waiting permission (numbered
  choices) and question (fields, options, picks), the answer card
  (`answers`: message, open, rows with id, title, text, options,
  recommended, answer), notes, expanded cards,
  meta, message count, slash commands.
- `messages {chat?, from?}`: index, kind and `copy_text` for each, plus a
  tool's title, kind, status, parent and whether it waits; a question's
  answer; a user message's files; `noted`.
- `files {pattern, chat?, limit?}`: what `@pattern` lists (`match_files` on
  the folder's list, built off the UI thread the first time; `browse` for
  `/` and `~`).
- `runs {chat?, from?, limit?}`: the chat's scheduled runs (3.1b), oldest
  first, from index `from`, `limit` at most (all by default), each with
  `index`, `at`, `end`, `status`, `input`, `output`, `cost`; and `total`.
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
`rename "Notes"`, `open 3`, `widget ci`, `say "hi"`). `widget`'s `--text -` and
`--patch -` read stdin. `--wait` follows an action answering a `chat`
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
and that only the changes are then sent. It also says the list is never
stale: each user message carries it (`<drawer-todo>`) and the Stop hook
(`drawer hook stop`) sends Claude back if it was not updated (3.4).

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
- A stand-in for OpenAI's server (a script answering `POST /v1/responses`
  with server-sent events), set as Codex's `model_provider`, runs the real
  `codex-acp` without an account.
- A stand-in `claude-agent-acp` earlier on `PATH` (a small script answering
  `initialize`, `session/new` and `session/prompt`) plays whole turns,
  questions and costs without the subscription.
- Voice, silently: a private `pipewire` and `wireplumber` in the scratch
  `XDG_RUNTIME_DIR`, with a null sink linked to a null source. What the
  drawer says then comes in at its mic, and `say` followed by `dictate` must
  give the same words back.
- To see it and click in it: a 1920x1080 Xvfb screen, `import -window root`
  for a screenshot, `xdotool` for mouse and keys. Move the pointer a few
  times first: the first frames stay black without it.
