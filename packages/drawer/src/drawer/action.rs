//! Everything the user can do, as one `Action` enum, and `Drawer::run`, the
//! one place each is done. Keys, clicks and menu items build an Action and
//! run it; so does the control socket (instance.rs), which is how other
//! programs and agents drive the drawer. `chat` is the active chat when
//! left out. Paths must be absolute.

use std::path::PathBuf;

use gpui::Context;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::*;
use super::query::Query;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub enum Action {
    /// Shows the drawer (`push`: tiled windows make room).
    #[schemars(extend("x-group" = "Window"))]
    Show {
        #[serde(default)]
        push: bool,
    },
    /// Hides it (it keeps running).
    Hide,
    /// Shows or hides, as $mod+a (`push`: the old `toggle-push` word).
    Toggle {
        #[serde(default)]
        push: bool,
    },
    /// Shows it, or starts a chat if shown, as $mod+n.
    NewChatOrShow,
    /// Shows the chat waiting on the user, else one with an unread answer.
    Attend,
    /// Width, 25 to 100 % of the workspace.
    Resize { percent: f32 },
    /// Text size in px, 12 to 24 (16 default).
    TextSize { size: f32 },
    /// How opaque the drawer's background is, in `percent` from 25 to 95 (85 default), which
    /// turns transparency on; `transparent` false turns it off: an opaque background.
    Opacity { percent: Option<f32>, transparent: Option<bool> },
    /// Puts the tab bar on the `top`, `bottom`, `left` or `right` edge, and collapses it to
    /// its marks (`collapsed`) or opens it again.
    TabBar { side: Option<TabSide>, collapsed: Option<bool> },
    /// Shows diffs side by side (`split`, old on the left, new on the right) or unified, one
    /// column of removed and added lines (the default). Saved, for every chat.
    DiffView { split: bool },
    /// Puts notification banners at `position` on the screen: `top` (the middle, the default),
    /// `top_left`, `top_right`, `bottom`, `bottom_left` or `bottom_right`. Saved.
    BannerPosition { position: super::BannerPosition },
    /// Lays the todos page out as a board (`board`: To do, In progress and Done columns, each
    /// step a card under its chat's title) or as a list grouped by chat (the default). Saved.
    TodosLayout { board: bool },
    /// Shows the schedules page's runs as a graph (`graph`: a bar per run over time) or as a
    /// table, newest first (the default). Saved.
    SchedulesLayout { graph: bool },
    /// Saves and restarts the drawer in place, as the newest build; running turns go on under Rex and are picked up again (lost without Rex).
    Reload,

    /// A new chat in the folder of the one on screen, in a tab of its own (Ctrl+N), or `here`, in
    /// the tab on screen (Ctrl+Shift+N); with `folder`, working there instead (a project's +).
    /// With `background`, the chat and its tab are made but not shown: what is on screen and in focus
    /// stays (quest workers). `parent` is the chat that starts it: it is listed under that one, as
    /// one of its related chats; `drawer ctl` gives its caller's chat (`DRAWER_CHAT`) when the request
    /// names none, so a chat an agent starts is linked to the agent's own. Answers `chat`.
    #[schemars(extend("x-group" = "Tabs and chats"))]
    NewChat {
        #[serde(default)]
        here: bool,
        #[serde(default)]
        folder: Option<PathBuf>,
        #[serde(default)]
        background: bool,
        #[serde(default)]
        parent: Option<usize>,
    },
    /// Shows a chat and its tab, giving it one again if it was in history. A chat with a pane gets
    /// focus; any other takes the place of its tab's focused pane.
    Open { chat: usize },
    /// The tab `by` places along (wraps).
    StepTab { by: isize },
    /// The chat `by` places along in the tab on screen (wraps).
    StepChat { by: isize },
    /// The related chat `by` places along (wraps; Ctrl+B ] and Ctrl+B [): among the open chats of
    /// the group of the chat on screen, the lead first, then the chats it started, in the order they
    /// were started. A chat with a parent is in its parent's group; one without leads its own.
    StepRelated { by: isize },
    /// Back to the tab that was on screen before this one (Ctrl+B Tab).
    LastTab,
    /// Moves the chat to chat `to`'s tab (in the same one, to its place); without `to`, to a tab
    /// of its own.
    MoveChat { chat: Option<usize>, to: Option<usize> },
    /// Closes the chat, and its tab with the last one in it; it stays in history (an empty one is
    /// deleted). With `tab`, every chat of its tab. Pinned ones refuse.
    Close {
        chat: Option<usize>,
        #[serde(default)]
        tab: bool,
    },
    /// Closes the tabs to the `right` or `left` of the chat's tab, or `all` tabs; pinned ones stay.
    CloseTabs { chat: Option<usize>, side: Side },
    /// Deletes the chat and its session.
    Delete { chat: Option<usize> },
    /// Opens the in-place title editor, as Ctrl+R; with `tab`, the name of its tab, where that has
    /// several chats.
    StartRename {
        chat: Option<usize>,
        #[serde(default)]
        tab: bool,
    },
    /// Sets the title (whitespace collapsed; blank refused); with `tab`, the name of its tab (blank
    /// takes it away: the tab then goes by its first chat's title).
    Rename {
        chat: Option<usize>,
        title: String,
        #[serde(default)]
        tab: bool,
    },
    /// Closes the title editor, or the tags one.
    CancelRename,
    /// Copies the chat and its session, in the same tab; answers the copy's `chat`. The copy keeps
    /// the chat's `parent`, or takes `parent` (filled in by `drawer ctl` as for `new_chat`).
    Fork {
        chat: Option<usize>,
        #[serde(default)]
        parent: Option<usize>,
    },
    /// Pins or unpins; with `tab`, every chat of its tab.
    Pin {
        chat: Option<usize>,
        pinned: bool,
        #[serde(default)]
        tab: bool,
    },
    /// Puts the chat in folder `folder` of the chat list, made if new; without one, out of any
    /// folder. Folders nest: `folder` is a path of names joined by `/` (`Work/Clients/Acme`),
    /// every folder on it made too. With `tab`, every chat of its tab.
    FileChat {
        chat: Option<usize>,
        folder: Option<String>,
        #[serde(default)]
        tab: bool,
    },
    /// Puts the chat (with `tab`, every chat of its tab) in a new folder, inside folder path
    /// `parent` if given (a sub-folder), and opens its name to edit.
    NewFolder {
        chat: Option<usize>,
        #[serde(default)]
        tab: bool,
        parent: Option<String>,
    },
    /// Moves folder `folder` (a path, `Work/Acme`) to path `to`, its sub-folders with it:
    /// `Work/Clients` renames it, `Acme` takes it to the top, `Clients/Acme` nests it under
    /// `Clients` (a folder of that path already there merges). Blank `to` removes it: its chats
    /// and sub-folders go up one level. `folded` folds it in the chat list or opens it. Only
    /// what is given changes.
    Folder { folder: String, to: Option<String>, folded: Option<bool> },
    /// Opens the in-place editor for the last name of folder path `folder`; Enter renames it
    /// where it is, blank removes it.
    StartRenameFolder { folder: String },
    /// Folds project `folder` (the chats working in that folder) in the chat list, or opens it.
    Project { folder: PathBuf, folded: bool },
    /// Folds the related chats listed under chat `chat` in the chat list (the chats it started),
    /// or opens them. Saved.
    FoldRelated { chat: usize, folded: bool },
    /// Sets the key that starts a reference to another chat in the prompt: one of `>`, `#`, `%`,
    /// `&`, `^`, `+` (default `>`).
    AgentKey { key: String },
    /// Copies chat `chat`'s id to the clipboard, for an agent to drive it with `--chat`.
    CopyChatId { chat: usize },
    /// Puts `chat`'s tab where chat `to`'s is.
    MoveTab { chat: usize, to: usize },
    /// Opens the drawer's documentation in the browser (F1).
    Docs,
    /// Shows or leaves the settings page (width, text size, tab bar).
    ToggleSettings,
    /// Shows or leaves the history page: the closed chats, grouped by folder and project as the
    /// chat list groups the open ones, and the agents' sessions from a terminal (then listed in
    /// `state.stored`).
    ToggleHistory,
    /// Shows or leaves the usage page, as the footer's 󰄨 button does: both agents' limits and tokens (and reads them into `state.usage`).
    ToggleUsage,
    /// Shows or leaves the todos page: every chat's plan, and its widgets named as todo lists
    /// (todo, plan, task, checklist), grouped by chat.
    ToggleTodos,
    /// Shows or leaves the schedules page: every scheduled chat, with Run now, Pause and Delete,
    /// and every run they made, with its status, time and tokens (`state.schedules`).
    ToggleSchedules,
    /// Opens a stored Claude Code or Codex session (from `state.stored`) as a chat.
    Import { session: String },
    /// Writes the chat as markdown to `path`; without one, a save dialog asks the user.
    Export { chat: Option<usize>, path: Option<PathBuf> },
    /// The folder the agent works in, only before the first message; without one, a dialog asks.
    SetFolder { chat: Option<usize>, folder: Option<PathBuf> },

    /// A new chat in a pane right of the focused one (Ctrl+B %), or under it with `down`
    /// (Ctrl+B "): it takes half of that pane, in the same tab. With `with`, that chat instead of a
    /// new one, moved to this tab if it is in another. Answers `chat`.
    #[schemars(extend("x-group" = "Panes"))]
    Split {
        #[serde(default)]
        down: bool,
        with: Option<usize>,
    },
    /// Takes the chat's pane away (Ctrl+B x); the chat stays in its tab. The last pane stays.
    ClosePane { chat: Option<usize> },
    /// Focuses the pane `left`, `right`, `up` or `down` of the focused one (Ctrl+h/j/k/l).
    FocusPane { to: Direction },
    /// The focused pane alone fills the drawer, or the panes come back (Ctrl+B z).
    ZoomPane,
    /// Sets the chat's pane to `width` of the innermost side-by-side split it is in, and to
    /// `height` of the innermost one over the other (each 0 to 1, as dragging a border does); the
    /// neighbour after it, or before it when last, gives or takes the difference.
    ResizePane { chat: Option<usize>, width: Option<f32>, height: Option<f32> },

    /// Replaces the prompt's text (the draft).
    #[schemars(extend("x-group" = "Prompt and sending"))]
    SetPrompt { chat: Option<usize>, text: String },
    /// Puts a message the user sent in the chat back in the prompt, as a shell's history:
    /// `by` -1 an older one (Ctrl+Up), 1 a newer one (Ctrl+Down); past the newest, the draft.
    Recall { chat: Option<usize>, by: isize },
    /// Keys for the prompt's Neovim in its notation (`<Esc>`, `dd`, `ihi<Esc>`, `<C-CR>`), into
    /// the buffer being typed in.
    Keys { keys: String },
    /// Sends `text` (or, without it, the prompt's text) with the attached files plus `files`.
    /// While Claude works it joins the running turn, as in the UI. `!cmd` runs a shell command
    /// instead. Answers `chat`.
    Send {
        chat: Option<usize>,
        text: Option<String>,
        #[serde(default)]
        files: Vec<PathBuf>,
    },
    /// Stops the turn.
    Stop { chat: Option<usize> },
    /// Rewinds to before user message `message` and sends it again.
    Retry { chat: Option<usize>, message: usize },
    /// Rewinds the same way and puts the message back in the prompt.
    Edit { chat: Option<usize>, message: usize },
    /// Runs a command in the chat's folder; its output goes with the next message.
    Shell { chat: Option<usize>, command: String },
    /// Attaches files (a list) to the next message.
    Attach { chat: Option<usize>, files: Vec<PathBuf> },
    /// Removes attached file `index`.
    RemoveFile { chat: Option<usize>, index: usize },
    /// *On screen*: writes completion `index` of the `/` or `@` menu into the prompt
    /// (`state.completion`).
    Complete { index: usize },
    /// Plays a sound file, or stops it.
    Play { path: PathBuf },

    /// Reads the chat's replies aloud as they are written, or no longer (F3). It is off in a new
    /// chat.
    #[schemars(extend("x-group" = "Voice"))]
    Voice { chat: Option<usize>, on: bool },
    /// Mutes the chat's voice, as the speaker on its tab does: it stops talking, and what it writes
    /// while muted is never read.
    Mute { chat: Option<usize>, muted: bool },
    /// Reads message `message` aloud.
    ReadMessage { chat: Option<usize>, message: usize },
    /// Reads `text` (markdown) aloud, after what is being read.
    Say { text: String },
    /// Falls silent, and forgets what was still to read.
    Hush,
    /// Opens the mic (F2); again, closes it and writes what was said into the chat's prompt, or
    /// with `send` (Shift+F2) sends it. With no working mic, it opens the settings at Voice instead.
    Dictate {
        chat: Option<usize>,
        #[serde(default)]
        send: bool,
    },
    /// Closes the mic and forgets what it heard (Esc).
    CancelDictation,
    /// Checks the mic and the speakers, listening for 4 seconds: the answer is in `state.voice`
    /// (`audio`, then `heard`). `mic` turns one on first: the `headphones`' (meeting mode) or the
    /// `laptop`'s.
    CheckAudio { mic: Option<OwnMic> },
    /// The language replies are read aloud in, and spoken commands are heard in: `en`, `fr` or
    /// `it`. Dictation hears any of them.
    VoiceLanguage { language: crate::settings::Language },
    /// The voice replies are read aloud in, by name (`alba`, the default, `anna`, `charles`…:
    /// `state.voice.voices` lists them all). Saved.
    VoiceName { name: String },
    /// Turns spoken command `words` (the settings file's `voice_hooks`) on, or off: for
    /// `minutes` (the settings offer 15, 60 and 480), or with no end. Saved: an off outlives a
    /// restart. `state.voice.hooks` shows `back_at`, when each comes back on.
    VoiceHook { words: String, on: bool, minutes: Option<u64> },

    /// Answers the permission request (latest, or on `message`) with `choice`: its number from
    /// 1, as the pills show, or its `id`. Without `choice`: allow once.
    #[schemars(extend("x-group" = "Answering Claude (only when the user asked you to)"))]
    Answer { chat: Option<usize>, message: Option<usize>, choice: Option<Choice> },
    /// Picks or unpicks `option` (by its value) of a question's field `field`.
    Pick { chat: Option<usize>, message: Option<usize>, field: usize, option: String },
    /// Answers with what is picked, and `text` (else the prompt's text) for a free-text field.
    AnswerQuestion { chat: Option<usize>, message: Option<usize>, text: Option<String> },
    /// Skips the question.
    SkipQuestion { chat: Option<usize>, message: Option<usize> },

    /// Opens the answer card of the chat's latest reply, as its "Answer" button does: a row per
    /// question it asks (`state.chat.answers`).
    #[schemars(extend("x-group" = "The answer card (only when the user asked you to)"))]
    OpenAnswers { chat: Option<usize> },
    /// Fills row `row` (from 0) of the answer card with `text`; blank empties it.
    FillAnswer { chat: Option<usize>, row: usize, text: String },
    /// Opens row `row`'s text field to type in, as a click on it: Tab and Shift+Tab move
    /// between rows, Enter submits.
    EditAnswer { chat: Option<usize>, row: usize },
    /// Fills every empty row of the answer card with its recommended answer.
    UseRecommended { chat: Option<usize> },
    /// Sends the answer card as one message, `Qn: answer` a line ("no answer" for an empty
    /// row; a lone plain question's answer alone). Answers `chat`.
    SubmitAnswers { chat: Option<usize> },

    /// The next permission mode, as Alt+M.
    #[schemars(extend("x-group" = "Settings"))]
    CycleMode { chat: Option<usize> },
    /// Sets a setting chip (`model`, `effort`, `mode`, …) to one of its option values
    /// (`state.chat.settings`).
    Set { chat: Option<usize>, setting: String, value: String },
    /// Hands the chat to `agent` (`claude`, or `codex` for OpenAI's models), on `model` if given.
    /// At any point: the agent is told the conversation so far with the next message, and going
    /// back later only tells the first one what it missed. Refused while a turn runs.
    Agent { chat: Option<usize>, agent: agent::Agent, model: Option<String> },
    /// Shows a model (by its value, from `state.models`) in the model menu, or leaves it out.
    ShowModel { model: String, shown: bool },
    /// Opens or closes a setting chip's menu.
    ToggleMenu { setting: String },
    /// Turns vim editing of the chat's prompt on or off; off, it stays in insert mode as a plain
    /// text field.
    Vim { chat: Option<usize>, on: bool },
    /// Loads a skill (from `state.skills`) into every new chat's base prompt, or leaves it out.
    /// The drawer skill is loaded by default. Chats already running keep the prompt they started
    /// with.
    Skill { name: String, loaded: bool },

    /// Makes the chat read-only (`on`), or writable again: no prompt, and nothing sent to it but
    /// what its schedule sends.
    #[schemars(extend("x-group" = "Schedules and read-only chats"))]
    ReadOnly { chat: Option<usize>, on: bool },
    /// Sends `text` to the chat at the times `cron` gives (5 fields in local time, as cron: minute
    /// hour day month weekday; or `@daily`, `@hourly`…), and makes it read-only; or changes its
    /// schedule: only what is given changes, `paused` holds it. `cron` blank takes the schedule
    /// away (the chat stays read-only). A time missed while asleep runs once, within a day.
    Schedule { chat: Option<usize>, cron: Option<String>, text: Option<String>, paused: Option<bool> },
    /// Sends the chat's scheduled message now (skipped while it is still working).
    RunSchedule { chat: Option<usize> },
    /// Opens the card that schedules the chat: when, for the message in its prompt (or the one
    /// scheduled).
    StartSchedule { chat: Option<usize> },

    /// Starts a quest: a new chat (working in `folder`, else where the one on screen works), in a
    /// folder of the chat list of its own, that leads it. It asks the user about `text` (without
    /// it, what the quest is) until it understands, writes a spec, then hands the work to chats it
    /// starts in that folder, until the spec is met. Answers `chat`.
    #[schemars(extend("x-group" = "Quests"))]
    Quest { folder: Option<PathBuf>, text: Option<String> },
    /// Moves the quest chat `chat` leads to `stage`: `asking` (it asks the user), `working` (no one
    /// is asked anything: its folder's chats have their permissions allowed and their questions
    /// skipped, and its turns go on until it is `done`) or `done`.
    QuestStage { chat: Option<usize>, stage: crate::chat::Stage },

    /// Shows a tool card or thought whole, or collapses it.
    #[schemars(extend("x-group" = "Conversation"))]
    Expand { chat: Option<usize>, message: usize, expanded: bool },
    /// Copies a message to the clipboard.
    CopyMessage { chat: Option<usize>, message: usize },
    /// *On screen*: copies the text selected with the mouse.
    CopySelection,
    /// Saves a message (the chat's notes, the `saved` filter), or removes it from them.
    Note { chat: Option<usize>, message: usize, noted: bool },
    /// Hides a message (`hidden`), or shows it again: only the `hidden` filter shows hidden
    /// ones. `messages` marks them `hidden`.
    HideMessage { chat: Option<usize>, message: usize, hidden: bool },
    /// Sets a message's tags, the whole list (empty: none); each tag in the chat is a filter,
    /// `tag:<name>`. A `#` in front is dropped, and a comma splits one into two. Without
    /// `message`, adds them to the last message Claude wrote; with `reply`, to the reply that
    /// ends the turn now running.
    Tag {
        chat: Option<usize>,
        message: Option<usize>,
        #[serde(default)]
        reply: bool,
        tags: Vec<String>,
    },
    /// Opens the field for a message's tags under it, comma-separated: Enter sets them.
    StartTag { chat: Option<usize>, message: usize },
    /// Adds a change to the chat's Changes filter, as an edit's card: file `path` as it was
    /// (the text in file `before`; none for a new file) against as it is (file `after`, `path`
    /// itself by default; `/dev/null` for a deleted one), with `text` saying why. For changes
    /// made other than with Edit or Write (a shell command, a formatter, a generator, git).
    Change { chat: Option<usize>, path: String, before: Option<String>, after: Option<String>, text: Option<String> },
    /// Sets the chat's todo list, the whole of it: `[{"content":"…","status":"pending"}]`,
    /// status `pending`, `in_progress` or `completed`. It floats over the chat while any of it
    /// is left to do; `state` reads it back as `chat.todo`.
    Todo { chat: Option<usize>, items: Vec<agent::PlanEntry> },
    /// The height of the prompt's text in px, at most half the drawer's, as dragging its top edge
    /// sets it; 0 gives it its own height back.
    ResizePrompt { height: f32 },
    /// The todo sidebar: `collapsed` to a strip showing progress, or whole; on the `left` of the
    /// conversation, or the right; `width` in px, 180 to 480 (240 default), as dragging its inner
    /// edge sets it. Each is left as it is when not given.
    TodoSidebar { collapsed: Option<bool>, left: Option<bool>, width: Option<f32> },
    /// Puts the chat's widget `id` where widget `to` is in its sidebar (`todo` for the plan), as a
    /// drag does. The lists there keep these places: a widget's `order` no longer moves them.
    MoveWidget { chat: Option<usize>, id: String, to: String },
    /// Hides the todo step whose text is `item` from the sidebar (`hidden`), or shows it again;
    /// without `item`, every step of the chat. `state` lists the hidden ones in `chat.todo_hidden`.
    /// With `widget`, an item of that widget instead.
    HideTodo { chat: Option<usize>, widget: Option<String>, item: Option<String>, hidden: bool },
    /// Shows only the todo steps with these `statuses` (`pending`, `in_progress`, `completed`) in
    /// the sidebar, in every chat; an empty list shows them all.
    TodoFilter { statuses: Vec<String> },
    /// Opens the chat's todo list for editing in its sidebar, as checkbox lines (`- [ ]`
    /// pending, `- [~]` in progress, `- [x]` done); Ctrl+Enter saves, Esc in normal mode cancels.
    StartTodoEdit { chat: Option<usize> },
    /// Closes the todo list's editor without saving.
    CancelTodoEdit,
    /// Sets the chat's todo list as the user does: the whole of it, and Claude is sent only
    /// what changed (added, removed, status changes), joining its turn if it is working.
    EditTodo { chat: Option<usize>, items: Vec<agent::PlanEntry> },
    /// Adds list widget `id` to the chat's sidebar, or changes it: only what is given changes.
    /// `text` is the whole list, `patch` only lines that changed, each line
    /// `[mark] text | description | @age | click | pinned | hidden` (marks `[ ]` `[~]` `[x]` `[!]` or none,
    /// `[-]` drops it; age `@5m` or a time; click a URL or `> send "…"`, any action); `-` reads
    /// them from stdin, and `items` gives the list as JSON (`content`, `status`, `note`, `click`).
    /// `order` is its place, smallest first, the plan at 0. `command` is run in the chat's folder
    /// every `every` seconds (60, at least 5) while the tab is on screen, and prints the list;
    /// blank stops it. `hooks` runs something at an event: `{"done": "say \"{item} is done\""}`.
    /// The events are `before` (items are added or changed: a `$ command` that reads their lines
    /// and prints those to let in), `add` (a popup unless set), `change`, `done`, `fail` and
    /// `remove`; the hook an action, with `{item}`, `{note}` and `{list}` filled in, or
    /// `$ command`, with `$DRAWER_ITEM`; blank stops it. A line has its own as
    /// `on done > notify "…"`. Id `todo` is the plan itself. With `shared` true, `id` is the
    /// shared widget, one list every chat using it shows: all of the above acts on it, its
    /// command runs once while any of those chats is on screen, and this chat starts showing it.
    #[schemars(extend("x-group" = "Widgets"))]
    Widget {
        chat: Option<usize>,
        id: String,
        #[serde(flatten)]
        set: WidgetSet,
    },
    /// Keeps item `item` (its text) of widget `id` at the top of it, or no longer. Id `todo` is the
    /// plan.
    PinItem { chat: Option<usize>, id: String, item: String, pinned: bool },
    /// Takes widget `id` out of the sidebar; a shared one, out of this chat's only: it is
    /// deleted once no chat uses it.
    RemoveWidget { chat: Option<usize>, id: String },
    /// Shows (`used`) shared widget `id` in the chat's sidebar, or no longer; it is deleted once
    /// no chat uses it.
    UseWidget { chat: Option<usize>, id: String, used: bool },
    /// Does what a click on item `item` (its text) of widget `id` does.
    ClickItem { chat: Option<usize>, id: String, item: String },
    /// Shows Linear ticket `ticket` (a key like `ENG-123`, or its URL) in the chat as the shared
    /// widget `linear:<KEY>`, and fills it: a background chat, one for every ticket, is sent a
    /// prompt to fetch it with the Linear MCP and write the ticket (status, assignee), its
    /// sub-issues, linked pull requests and branches, and comments, each a click opening its page.
    /// Nothing refreshes by itself: the list's pinned first row, Refresh, does it again, and says
    /// when it last did. Answers the background chat as `chat`, so `--wait` waits for the refresh.
    Linear { chat: Option<usize>, ticket: String },
    /// Shows GitHub pull request `pr` (`owner/repo#N`, or its URL) in the chat as the shared
    /// widget `gh:owner/repo#N`, made or reused. It fills itself every 60 s from the `gh` CLI
    /// (`drawer gh-pr <pr>`), no tokens spent: the pull request pinned first (title, state,
    /// checks), its commits, then its comments, reviews and review comments, each a click opening
    /// its page. When gh is not logged in or the pull request is not found, one row says so.
    Github { chat: Option<usize>, pr: String },
    /// Opens the finder (Ctrl+P), a picker with a preview over everything: every source the
    /// settings name, or `source` alone (`chats`, `files`, `notes`: saved and tagged messages,
    /// `widgets`: plans and lists, `schedules`, `changes`, `sessions`: the agents' from a terminal,
    /// `folders`: the chat list's and projects, `actions`), with `query` typed in. Open already,
    /// it lists anew. `state.finder` shows it.
    #[schemars(extend("x-group" = "Finder"))]
    Find { source: Option<Source>, query: Option<String> },
    /// Moves the finder's pick `by` rows (wrapping round), or to result `index` (from 0).
    FindSelect { by: Option<isize>, index: Option<usize> },
    /// Opens the finder's pick, or result `index`, as Enter does: a chat shows, a file is attached,
    /// a note or change shows in its chat, a list or schedule's chat shows, a session becomes a
    /// chat, a folder or project shows its newest chat, an action runs (one needing fields is
    /// written in the prompt as a `!drawer ctl` command). With `alt` (Ctrl+Enter): a chat opens in
    /// a pane beside, a file opens in its app, a list shows the todos page, a schedule the
    /// schedules page, a project starts a chat there. The finder closes.
    FindOpen {
        index: Option<usize>,
        #[serde(default)]
        alt: bool,
    },
    /// Closes the finder.
    CloseFind,

    /// *On screen*: picks a message as j/k do; without one, back to the prompt.
    #[schemars(extend("x-group" = "Moving around"))]
    Focus { message: Option<usize> },
    /// *On screen*: scrolls `by` px, down for positive.
    Scroll { by: f32 },
    /// *On screen*: opens the search, with `query` typed in.
    Search { query: Option<String> },
    /// -1 older match, 1 newer.
    SearchStep { by: isize },
    /// Closes the search.
    CloseSearch,
    /// Opens or closes the footer's `mcp`, `notes` or `skills` list.
    ToggleFooterMenu { menu: FooterMenu },
    /// Closes the right-click, footer and setting menus.
    CloseMenus,
    /// Shows `text` in a popup at the top right of the screen, without a sound; a click on it opens
    /// the chat. It joins the `notifications`.
    Notify { chat: Option<usize>, text: String },
    /// Empties the notification queue (`notifications` query).
    ClearNotifications,
    /// Puts the filter chip of message kind `kind` where `to`'s is, in every chat (a drag).
    MoveFilter { kind: String, to: String },
    /// Shows only the messages of these `kinds` (`user`, `agent`, `thought`, `plan`,
    /// `question`, `tool`, `error`, `changes`: every edit, each diff whole, `hidden`: the
    /// messages hidden, `saved`, and `tag:<name>`: those tagged so) in the chat;
    /// an empty list shows them all.
    Filter { chat: Option<usize>, kinds: Vec<String> },
    /// Shows the image at `path` whole over the drawer (a click on a thumbnail); without one,
    /// closes it.
    ViewImage { path: Option<PathBuf> },
}

/// What `widget` sets.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
pub struct WidgetSet {
    pub title: Option<String>,
    pub text: Option<String>,
    pub patch: Option<String>,
    pub items: Option<Vec<agent::PlanEntry>>,
    pub order: Option<i32>,
    pub collapsed: Option<bool>,
    pub command: Option<String>,
    pub every: Option<u64>,
    pub hooks: Option<std::collections::BTreeMap<String, String>>,
    pub shared: Option<bool>,
}

impl Action {
    /// Setting some of chat `chat`'s widget `id`.
    pub(super) fn widget(chat: usize, id: &str, set: impl FnOnce(&mut WidgetSet)) -> Self {
        let mut what = WidgetSet::default();
        set(&mut what);
        Self::Widget { chat: Some(chat), id: id.into(), set: what }
    }
}

/// A mic the control panel can turn on.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum OwnMic {
    Headphones,
    Laptop,
}

/// Which tabs `close_tabs` closes, by where they are from its tab.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Side {
    Right,
    Left,
    All,
}

/// A permission choice: its number as shown (from 1), or its id.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(untagged)]
pub enum Choice {
    Number(usize),
    Id(String),
}

/// A line from the control socket.
#[derive(Debug, PartialEq)]
pub enum Request {
    Action(Action),
    Query(Query),
}

impl Request {
    /// A JSON object with "action" or "query", or one of the first
    /// protocol's bare words, which i3's bindings and older drawers send.
    pub fn parse(line: &str) -> Result<Self, String> {
        let line = line.trim();
        let word = match line {
            "toggle" => Some(Action::Toggle { push: false }),
            "toggle-push" => Some(Action::Toggle { push: true }),
            "new-chat" => Some(Action::NewChatOrShow),
            "attend" => Some(Action::Attend),
            _ => None,
        };
        if let Some(action) = word {
            return Ok(Self::Action(action));
        }
        let value: Value = serde_json::from_str(line).map_err(|e| format!("not JSON: {e}"))?;
        let error = |e: serde_json::Error| e.to_string();
        if value.get("action").is_some() {
            serde_json::from_value(value).map(Self::Action).map_err(error)
        } else if value.get("query").is_some() {
            serde_json::from_value(value).map(Self::Query).map_err(error)
        } else {
            Err("a request needs an \"action\" or a \"query\"".into())
        }
    }
}

/// Where a request's answer goes: the socket's thread, which writes it back.
pub type Reply = std::sync::mpsc::Sender<Value>;

/// The answer to a request, as one JSON object: `{"ok":true,...}` with the
/// result's fields, or `{"ok":false,"error":...}`.
pub fn respond(result: Result<Value, String>) -> Value {
    match result {
        Ok(Value::Object(mut fields)) => {
            fields.insert("ok".into(), true.into());
            Value::Object(fields)
        }
        Ok(_) => json!({ "ok": true }),
        Err(error) => json!({ "ok": false, "error": error }),
    }
}

impl Drawer {
    /// A request from the control socket.
    pub fn handle(&mut self, request: Request, reply: Reply, cx: &mut Context<Self>) {
        match request {
            Request::Action(action) => {
                self.from_api = true;
                let result = self.run(action, cx);
                self.from_api = false;
                reply.send(respond(result)).ok();
            }
            Request::Query(query) => self.query(query, reply, cx),
        }
    }

    /// Runs `action` for a click or key, where a failure has no one to tell.
    pub(super) fn dispatch(&mut self, action: Action, cx: &mut Context<Self>) {
        if let Err(e) = self.run(action, cx) {
            eprintln!("drawer: {e}");
        }
    }

    /// A click handler running `action`.
    pub(super) fn act(cx: &Context<Self>, action: Action) -> ui::OnClick {
        Self::on(cx, move |d, cx| d.dispatch(action.clone(), cx))
    }

    /// The chat `chat` names, or the active one.
    pub(super) fn chat_id(&self, chat: Option<usize>) -> Result<usize, String> {
        let id = chat.unwrap_or(self.active);
        self.chat(id).map(|_| id).ok_or_else(|| format!("no chat {id}"))
    }

    /// Does `action`: what every key, click and control request comes to.
    /// Some return what they made, such as `{"chat": id}`.
    pub fn run(&mut self, action: Action, cx: &mut Context<Self>) -> Result<Value, String> {
        use Action::*;
        // A turn an agent starts is the agent's to watch: no notification at its end.
        if let Send { chat, .. } | Retry { chat, .. } | Edit { chat, .. } = &action
            && let Ok(id) = self.chat_id(*chat)
        {
            let quiet = self.from_api;
            if let Some(c) = self.chat_mut(id) {
                c.quiet = quiet;
            }
        }
        let made = |id: usize| Ok(json!({ "chat": id }));
        match action {
            Show { push } => {
                if !self.visible {
                    self.show(push, cx);
                } else if push && !self.push {
                    // Shown floating, asked to push: tiled windows make room now.
                    self.push = true;
                    i3::place(self.rect(), true);
                }
            }
            Hide => self.hide(cx),
            Toggle { push } => self.toggle(push, cx),
            NewChatOrShow => self.new_chat_or_show(cx),
            Attend => self.attend(cx),
            Resize { percent } => self.resize(percent_of(self.area, percent), cx),
            TextSize { size } => self.set_text_size(size, cx),
            Opacity { percent, transparent } => {
                if let Some(percent) = percent {
                    self.opacity = percent.clamp(*OPACITIES.start(), *OPACITIES.end());
                    self.transparent = true;
                }
                self.transparent = transparent.unwrap_or(self.transparent);
                cx.notify();
            }
            TabBar { side, collapsed } => {
                self.tab_side = side.unwrap_or(self.tab_side);
                self.tabs_collapsed = collapsed.unwrap_or(self.tabs_collapsed);
                self.scrolled_to = None;
                cx.notify();
            }
            BannerPosition { position } => self.banner_position = position,
            DiffView { split } => {
                self.diff_split = split;
                cx.notify();
            }
            TodosLayout { board } => {
                self.todos_board = board;
                cx.notify();
            }
            SchedulesLayout { graph } => {
                self.schedules_graph = graph;
                cx.notify();
            }
            Notify { chat, text } => self.popup(self.chat_id(chat)?, &text, cx),
            ClearNotifications => self.notifications.clear(),
            ToggleSettings => self.toggle_settings(cx),
            MoveFilter { kind, to } => {
                let mut order: Vec<String> = conversation::filter_order(&self.filter_order).into_iter().map(String::from).collect();
                let from = order.iter().position(|k| *k == kind).ok_or(format!("no message kind {kind:?}"))?;
                let at = order.iter().position(|k| *k == to).ok_or(format!("no message kind {to:?}"))?;
                let kind = order.remove(from);
                order.insert(at, kind);
                self.filter_order = order;
                cx.notify();
            }
            Filter { chat, kinds } => {
                if let Some(bad) = kinds.iter().find(|k| !Message::KINDS.contains(&k.as_str()) && !k.starts_with("tag:")) {
                    return Err(format!("no message kind {bad:?}; they are {:?} and tag:<name>", Message::KINDS));
                }
                let chat = self.chat_mut(self.chat_id(chat)?).expect("checked");
                chat.filter = kinds;
                // The list's items are other messages now: measure them again.
                chat.scroll.reset(chat.shown().len());
                chat.scroll_to_bottom();
                cx.notify();
            }
            ViewImage { path } => {
                self.viewing = path;
                cx.notify();
            }
            ResizePane { chat, width, height } => self.resize_pane(self.chat_id(chat)?, width, height, cx)?,
            Reload => {
                // After this request's answer has gone: the process is replaced.
                cx.spawn(async move |this, cx| {
                    cx.background_executor().timer(Duration::from_millis(200)).await;
                    this.update(cx, |d, _| d.reload()).ok();
                })
                .detach();
            }

            Docs => {
                let docs = std::env::var("DRAWER_DOCS").map_err(|_| "this build has no docs: DRAWER_DOCS is not set")?;
                // Not cx.open_url: the desktop portal it asks opens no local file.
                i3::open_page(format!("file://{docs}/index.html"), "The drawer · Documentation");
            }
            NewChat { here, folder, background, parent } => {
                if let Some(f) = &folder && !absolute(f)?.is_dir() {
                    return Err(format!("{}: no such folder", f.display()));
                }
                let parent = parent.map(|p| self.chat_id(Some(p))).transpose()?;
                let id = if background { self.new_chat_behind(here, folder) } else { self.new_chat(here, folder, cx) };
                if let Some(chat) = self.chat_mut(id) {
                    chat.parent = parent;
                }
                cx.notify();
                return made(id);
            }
            FoldRelated { chat, folded } => {
                let key = format!("#{chat}");
                self.folded_folders.retain(|f| *f != key);
                if folded {
                    self.folded_folders.push(key);
                }
                cx.notify();
            }
            Project { folder, folded } => {
                // shortcut: kept with the folders' fold marks, by path; a folder named like a path would share it.
                let key = folder.display().to_string();
                self.folded_folders.retain(|f| *f != key);
                if folded {
                    self.folded_folders.push(key);
                }
                cx.notify();
            }
            Open { chat } => self.open(self.chat_id(Some(chat))?, cx),
            StepTab { by } => self.step_tab(by, cx),
            StepChat { by } => self.step_chat(by, cx),
            StepRelated { by } => {
                let group = self.related_group(self.active);
                if group.len() < 2 {
                    return Err(format!("chat {} has no open related chats", self.active));
                }
                self.step(group, by, cx);
            }
            LastTab => {
                if let Some(id) = self.last.filter(|&id| self.chat(id).is_some_and(|c| c.open)) {
                    self.open(id, cx);
                }
            }
            MoveChat { chat, to } => {
                let id = self.chat_id(chat)?;
                if let Some(to) = to
                    && !self.chat(to).is_some_and(|c| c.open)
                {
                    return Err(format!("chat {to} has no tab"));
                }
                self.move_chat(id, to, cx);
            }
            Close { chat, tab } => {
                let id = self.chat_id(chat)?;
                let closing = if tab { self.tab_chats(id) } else { vec![id] };
                if closing.iter().all(|&c| self.chat(c).is_some_and(|c| c.pinned)) {
                    return Err(format!("chat {id} is pinned: unpin it to close it"));
                }
                if tab { self.close_tab(id, cx) } else { self.close(id, cx) }
            }
            CloseTabs { chat, side } => {
                let id = self.chat_id(chat)?;
                let order = self.tab_order();
                let own = self.tab_chats(id);
                let at = order.iter().position(|c| own.contains(c)).ok_or_else(|| format!("chat {id} has no tab"))?;
                let closing = match side {
                    Side::Right => &order[at + 1..],
                    Side::Left => &order[..at],
                    Side::All => &order[..],
                };
                for &tab in closing {
                    self.close_tab(tab, cx);
                }
            }
            Delete { chat } => self.delete(self.chat_id(chat)?, cx),
            FileChat { chat, folder, tab } => self.file_chat(self.chat_id(chat)?, folder, tab, cx),
            NewFolder { chat, tab, parent } => {
                let parent = parent.map(|p| super::folders::normalize(&p)).filter(|p| !p.is_empty());
                let name = (1..)
                    .map(|n| if n == 1 { "New folder".to_string() } else { format!("New folder {n}") })
                    .map(|n| parent.as_ref().map_or_else(|| n.clone(), |p| format!("{p}/{n}")))
                    .find(|n| !self.folders().contains(n))
                    .expect("endless");
                self.file_chat(self.chat_id(chat)?, Some(name.clone()), tab, cx);
                self.start_rename_folder(name, cx)?;
            }
            Folder { folder, to, folded } => self.edit_folder(&folder, to, folded, cx)?,
            StartRenameFolder { folder } => self.start_rename_folder(folder, cx)?,
            ReadOnly { chat, on } => {
                let chat = self.chat_mut(self.chat_id(chat)?).expect("checked");
                chat.read_only = on;
                cx.notify();
            }
            Schedule { chat, cron, text, paused } => self.set_schedule(self.chat_id(chat)?, cron, text, paused, cx)?,
            RunSchedule { chat } => self.run_schedule(self.chat_id(chat)?, cx)?,
            StartSchedule { chat } => self.start_schedule(self.chat_id(chat)?, cx)?,
            Quest { folder, text } => {
                if let Some(f) = &folder && !absolute(f)?.is_dir() {
                    return Err(format!("{}: no such folder", f.display()));
                }
                return self.start_quest(folder, text, cx);
            }
            QuestStage { chat, stage } => {
                let id = self.chat_id(chat)?;
                let chat = self.chat_mut(id).expect("checked");
                if chat.quest.is_none() {
                    return Err(format!("chat {id} leads no quest"));
                }
                chat.quest = Some(stage);
                cx.notify();
            }
            StartRename { chat, tab } => self.start_rename(self.chat_id(chat)?, tab, cx),
            Rename { chat, title, tab } => {
                let id = self.chat_id(chat)?;
                if self.renaming.as_ref().is_some_and(|(r, _)| *r == id) {
                    self.finish_rename(Some(title));
                } else if !self.retitle(id, &title, tab) {
                    return Err("the title is blank".into());
                }
                cx.notify();
            }
            CancelRename => {
                self.keep_typed_answer();
                self.finish_rename(None);
                cx.notify();
            }
            Fork { chat, parent } => {
                let parent = parent.map(|p| self.chat_id(Some(p))).transpose()?;
                let id = self.fork(self.chat_id(chat)?, cx).ok_or("cannot copy the chat")?;
                if parent.is_some() && let Some(copy) = self.chat_mut(id) {
                    copy.parent = parent;
                }
                return made(id);
            }
            Pin { chat, pinned, tab } => {
                let id = self.chat_id(chat)?;
                for id in if tab { self.tab_chats(id) } else { vec![id] } {
                    if let Some(chat) = self.chat_mut(id) {
                        chat.pinned = pinned;
                    }
                }
                cx.notify();
            }
            Todo { chat, items } => {
                let id = self.chat_id(chat)?;
                self.set_widget(id, crate::widget::PLAN.into(), WidgetSet { items: Some(items), ..Default::default() }, cx)?;
            }
            Split { down, with } => {
                let with = with.map(|id| self.chat_id(Some(id))).transpose()?;
                return made(self.split(down, with, cx)?);
            }
            StartTodoEdit { chat } => self.start_todo_edit(self.chat_id(chat)?, cx),
            CancelTodoEdit => self.finish_todo_edit(None, cx),
            EditTodo { chat, items } => self.edit_todo(self.chat_id(chat)?, items, cx)?,
            HideTodo { chat, widget, item, hidden } => {
                let id = self.chat_id(chat)?;
                // Apart from the shared widgets, which a shared one's items are in.
                let chat = self.chats.iter_mut().find(|c| c.id == id).expect("checked");
                let texts = |items: &[agent::PlanEntry]| items.iter().map(|e| e.content.clone()).collect::<Vec<_>>();
                let (all, out) = match widget {
                    Some(id) => {
                        let w = Self::content_mut(&mut self.shared_widgets, chat, &id).ok_or_else(|| format!("no widget {id}"))?;
                        (texts(&w.items), &mut w.hidden)
                    }
                    None => (texts(chat.todo().unwrap_or_default()), &mut chat.todo_hidden),
                };
                match (item, hidden) {
                    (Some(item), true) if !out.contains(&item) => out.push(item),
                    (Some(item), false) => out.retain(|h| *h != item),
                    (None, true) => *out = all,
                    (None, false) => out.clear(),
                    _ => {}
                }
                cx.notify();
            }
            Widget { chat, id, set } => self.set_widget(self.chat_id(chat)?, id, set, cx)?,
            PinItem { chat, id, item, pinned } => {
                let at = self.chat_id(chat)?;
                let chat = self.chats.iter_mut().find(|c| c.id == at).expect("checked");
                if id != crate::widget::PLAN && chat.widget(&id).is_none() {
                    return Err(format!("no widget {id}"));
                }
                chat.widget_mut(&id);
                let pins = &mut Self::content_mut(&mut self.shared_widgets, chat, &id).expect("added").pinned;
                pins.retain(|p| *p != item);
                if pinned {
                    pins.push(item);
                }
                cx.notify();
            }
            RemoveWidget { chat, id } => {
                let chat = self.chat_mut(self.chat_id(chat)?).expect("checked");
                chat.widget(&id).ok_or_else(|| format!("no widget {id}"))?;
                chat.widgets.retain(|w| w.id != id);
                self.forget_unused_widgets();
                cx.notify();
            }
            UseWidget { chat, id, used } => {
                if used && !self.shared_widgets.iter().any(|w| w.id == id) {
                    return Err(format!("no shared widget {id}: make it with `widget {id} --shared true`"));
                }
                self.use_widget(self.chat_id(chat)?, &id, used)?;
                cx.notify();
            }
            ClickItem { chat, id, item } => self.click_item(self.chat_id(chat)?, &id, &item, cx)?,
            Linear { chat, ticket } => return self.linear(self.chat_id(chat)?, &ticket, cx),
            Github { chat, pr } => {
                let (repo, number) = crate::github::pr(&pr).ok_or("a pull request is owner/repo#N or its URL")?;
                let (id, title, command) = crate::github::widget(&repo, number);
                let set = WidgetSet { shared: Some(true), title: Some(title), command: Some(command), every: Some(60), ..Default::default() };
                self.set_widget(self.chat_id(chat)?, id, set, cx)?;
            }
            TodoFilter { statuses } => {
                if let Some(bad) = statuses.iter().find(|s| !TODO_STATUSES.contains(&s.as_str())) {
                    return Err(format!("no todo status {bad:?}; they are {TODO_STATUSES:?}"));
                }
                self.todo_filter = statuses;
                cx.notify();
            }
            ResizePrompt { height } => self.resize_prompt(height, cx),
            TodoSidebar { collapsed, left, width } => {
                self.todo_width = width.unwrap_or(self.todo_width).clamp(*TODO_WIDTHS.start(), *TODO_WIDTHS.end());
                self.todo_collapsed = collapsed.unwrap_or(self.todo_collapsed);
                self.todo_left = left.unwrap_or(self.todo_left);
                cx.notify();
            }
            MoveWidget { chat, id, to } => self.move_widget(self.chat_id(chat)?, &id, &to, cx)?,
            ClosePane { chat } => self.close_pane(self.chat_id(chat)?, cx)?,
            FocusPane { to } => self.focus_pane(to, cx),
            ZoomPane => {
                let tab = self.tab_mut();
                tab.zoomed = !tab.zoomed;
                cx.notify();
            }
            Skill { name, loaded } => {
                if loaded && !session::skills().iter().any(|s| s.name == name) {
                    return Err(format!("no skill {name:?}; state lists them in skills"));
                }
                self.skills.retain(|s| *s != name);
                if loaded {
                    self.skills.push(name);
                }
                cx.notify();
            }
            Vim { chat, on } => {
                let id = self.chat_id(chat)?;
                if let Some(chat) = self.chat_mut(id) {
                    chat.vim = on;
                }
                if id == self.active && self.view == View::Chat && self.search.is_none() && self.renaming.is_none() {
                    self.show_buffer(id);
                }
                cx.notify();
            }
            AgentKey { key } => {
                let c = key.chars().next().filter(|c| key.chars().count() == 1 && AGENT_KEYS.contains(c));
                self.agent_key = c.ok_or(format!("the agent key must be one of {AGENT_KEYS:?}"))?;
                cx.notify();
            }
            CopyChatId { chat } => {
                let id = self.chat_id(Some(chat))?;
                cx.write_to_clipboard(gpui::ClipboardItem::new_string(id.to_string()));
                self.show_toast(&format!("Copied chat ID {id}"), cx);
            }
            MoveTab { chat, to } => self.move_tab(self.chat_id(Some(chat))?, self.chat_id(Some(to))?, cx),
            Import { session } => {
                let stored = self.stored.iter().find(|s| s.id == session).cloned();
                let stored = stored.ok_or("no such session listed: toggle_history lists them")?;
                return made(self.import(stored, cx));
            }
            Export { chat, path } => {
                let id = self.chat_id(chat)?;
                match path {
                    Some(path) => {
                        let markdown = self.chat(id).map(Chat::to_markdown).unwrap_or_default();
                        std::fs::write(absolute(&path)?, markdown).map_err(|e| format!("{}: {e}", path.display()))?;
                    }
                    None => self.export(id, cx),
                }
            }
            SetFolder { chat, folder } => {
                let id = self.chat_id(chat)?;
                if self.chat(id).is_some_and(|c| !c.messages.is_empty()) {
                    return Err("the folder can only change before the first message".into());
                }
                match folder {
                    Some(folder) if absolute(&folder)?.is_dir() => self.set_folder(id, folder, cx),
                    Some(folder) => return Err(format!("{}: not a folder", folder.display())),
                    None => self.pick_folder(id, cx),
                }
            }
            ToggleHistory => self.toggle_history(cx),
            ToggleUsage => self.toggle_usage(cx),
            ToggleTodos => self.toggle_todos(cx),
            ToggleSchedules => self.toggle_schedules(cx),
            Agent { chat, agent, model } => self.switch_agent(self.chat_id(chat)?, agent, model, cx)?,
            ShowModel { model, shown } => {
                self.hidden_models.retain(|m| *m != model);
                if !shown {
                    self.hidden_models.push(model);
                }
                cx.notify();
            }
            Mute { chat, muted } => self.mute(self.chat_id(chat)?, muted, cx),

            SetPrompt { chat, text } => self.set_prompt(self.chat_id(chat)?, text, cx),
            Recall { chat, by } => self.recall(self.chat_id(chat)?, by, cx),
            Keys { keys } => self.nvim.input(&keys),
            Send { chat, text, files } => {
                let id = self.chat_id(chat)?;
                if self.chat(id).is_some_and(|c| c.read_only) && !self.scheduled_send {
                    return Err(format!("chat {id} is read-only: make it writable first (read_only), or fork it"));
                }
                // What it was reading is old news now.
                if self.chat(id).is_some_and(|c| c.voice) {
                    self.hush(cx);
                }
                self.attach(id, files, cx)?;
                let text = match text {
                    Some(text) => text,
                    // The prompt on screen goes through Neovim, which sends it back as text.
                    None if self.current_buffer() == buffer(id) => {
                        self.nvim.submit();
                        return made(id);
                    }
                    None => {
                        let draft = self.chat(id).map(|c| c.prompt.text.clone()).unwrap_or_default();
                        self.set_prompt(id, String::new(), cx);
                        draft
                    }
                };
                // "!command" runs it here, as in Claude Code.
                if let Some(command) = text.trim_start().strip_prefix('!').map(str::trim).filter(|c| !c.is_empty()) {
                    self.run_shell(id, command.to_string(), cx);
                    return made(id);
                }
                let before = self.handoff(id)?;
                let Some(chat) = self.chat_mut(id) else { return Err(format!("no chat {id}")) };
                let (text, files) = chat.send(text).ok_or("nothing to send")?;
                // What `!` commands printed, and the todo list as it stands, go along ahead of the message.
                let context = format!("{before}{}{}", std::mem::take(&mut chat.shell_context), chat.todo_context());
                let text = format!("{context}\n{text}");
                self.ask(id, text, files);
                cx.notify();
                return made(id);
            }
            Stop { chat } => self.stop(self.chat_id(chat)?),
            Retry { chat, .. } | Edit { chat, .. } if self.chat(self.chat_id(chat)?).is_some_and(|c| c.read_only) => {
                return Err("the chat is read-only: fork it to change what was said".into());
            }
            Retry { chat, message } => self.redo(self.chat_id(chat)?, message, false, cx)?,
            Edit { chat, message } => self.redo(self.chat_id(chat)?, message, true, cx)?,
            Shell { chat, command } => self.run_shell(self.chat_id(chat)?, command, cx),
            Attach { chat, files } => self.attach(self.chat_id(chat)?, files, cx)?,
            RemoveFile { chat, index } => {
                let id = self.chat_id(chat)?;
                let chat = self.chat_mut(id).filter(|c| index < c.files.len()).ok_or("no such file attached")?;
                chat.files.remove(index);
                cx.notify();
            }
            Complete { index } => self.complete(index, cx)?,
            Play { path } => self.play(path, cx),
            Voice { chat, on } => self.set_voice(self.chat_id(chat)?, on, cx),
            ReadMessage { chat, message } => {
                let id = self.chat_id(chat)?;
                let chat = self.chat(id).expect("checked");
                let text = match chat.messages.get(message) {
                    Some(Message::Agent(text)) => text.to_string(),
                    Some(Message::User { text, .. }) => text.to_string(),
                    _ => return Err(format!("message {message} has nothing to read aloud")),
                };
                self.read_message(id, message, &text, cx);
            }
            Say { text } => self.say(self.active, &text, cx),
            Hush => self.hush(cx),
            Dictate { chat, send } => self.dictate(self.chat_id(chat)?, send, cx)?,
            CancelDictation => self.cancel_dictation(cx),
            CheckAudio { mic } => self.check_audio(mic, cx),
            VoiceLanguage { language } => self.set_language(language, cx),
            VoiceName { name } => self.set_voice_name(&name, cx)?,
            VoiceHook { words, on, minutes } => self.set_voice_hook(&words, on, minutes, cx)?,

            Answer { chat, message, choice } => {
                let id = self.chat_id(chat)?;
                let (index, choice) = self.choice(id, message, choice)?;
                self.answer(id, index, choice, cx);
            }
            Pick { chat, message, field, option } => {
                let id = self.chat_id(chat)?;
                let index = self.open_question(id, message)?;
                let offered = |m: &Message| match m {
                    Message::Question { form, .. } => form.fields.get(field).is_some_and(|f| f.options.iter().any(|(v, _)| *v == option)),
                    _ => false,
                };
                if !self.chat(id).and_then(|c| c.messages.get(index)).is_some_and(offered) {
                    return Err(format!("field {field} has no option {option:?}"));
                }
                if let Some(chat) = self.chat_mut(id) {
                    chat.pick(index, field, option);
                }
                cx.notify();
            }
            AnswerQuestion { chat, message, text } => {
                let id = self.chat_id(chat)?;
                let index = self.open_question(id, message)?;
                self.reply_question(id, index, Some(text), cx);
            }
            SkipQuestion { chat, message } => {
                let id = self.chat_id(chat)?;
                let index = self.open_question(id, message)?;
                self.reply_question(id, index, None, cx);
            }
            OpenAnswers { chat } => {
                self.card_mut(self.chat_id(chat)?)?.open = true;
                cx.notify();
            }
            FillAnswer { chat, row, text } => {
                let id = self.chat_id(chat)?;
                // A row being typed in keeps its typing now, not over this later.
                let typing = self.typing_answer().is_some();
                self.keep_typed_answer();
                let card = self.card_mut(id)?;
                *card.answers.get_mut(row).ok_or(format!("the answer card has no row {row}"))? = text.trim().to_string();
                card.open = true;
                // Clicked while typing: the card keeps the keys, in the row clicked, so Enter submits.
                if typing {
                    self.edit_answer(id, row, cx)?;
                }
                cx.notify();
            }
            EditAnswer { chat, row } => self.edit_answer(self.chat_id(chat)?, row, cx)?,
            UseRecommended { chat } => {
                let id = self.chat_id(chat)?;
                // A row being typed in keeps its typing now, not over this later.
                let typing = self.typing_answer();
                self.keep_typed_answer();
                let card = self.card_mut(id)?;
                card.use_recommended();
                card.open = true;
                // Clicked while typing: that row's field stays open, so Enter submits.
                if let Some(row) = typing {
                    self.edit_answer(id, row, cx)?;
                }
                cx.notify();
            }
            SubmitAnswers { chat } => return self.submit_answers(self.chat_id(chat)?, cx),
            CycleMode { chat } => self.cycle_mode(self.chat_id(chat)?, cx)?,
            Set { chat, setting, value } => self.set(self.chat_id(chat)?, setting, value, cx)?,
            ToggleMenu { setting } => {
                self.menu = if self.menu.as_ref() == Some(&setting) { None } else { Some(setting) };
                cx.notify();
            }

            Expand { chat, message, expanded } => {
                let id = self.chat_id(chat)?;
                if expanded {
                    self.expanded.insert((id, message));
                } else {
                    self.expanded.remove(&(id, message));
                }
                cx.notify();
            }
            CopyMessage { chat, message } => self.copy_message(self.chat_id(chat)?, message, cx)?,
            CopySelection => self.copy_selection(cx),
            Note { chat, message, noted } => {
                let id = self.chat_id(chat)?;
                let chat = self.chat_mut(id).filter(|c| message < c.messages.len()).ok_or("no such message")?;
                chat.remark(|chat| {
                    chat.bookmarks.retain(|&i| i != message);
                    if noted {
                        chat.bookmarks.push(message);
                    }
                });
                self.show_toast(if noted { "Saved" } else { "No longer saved" }, cx);
            }
            HideMessage { chat, message, hidden } => {
                let id = self.chat_id(chat)?;
                let chat = self.chat_mut(id).filter(|c| message < c.messages.len()).ok_or("no such message")?;
                chat.remark(|chat| {
                    chat.hidden.retain(|&i| i != message);
                    if hidden {
                        chat.hidden.push(message);
                    }
                });
                self.show_toast(if hidden { "Hidden: the Hidden filter shows it" } else { "Shown again" }, cx);
            }
            Tag { chat, message, reply, tags } => {
                let id = self.chat_id(chat)?;
                let chat = self.chat_mut(id).expect("checked");
                match message {
                    _ if reply && chat.busy => chat.reply_tags.extend(tags),
                    Some(message) if message < chat.messages.len() => chat.remark(|chat| chat.set_tags(message, &tags)),
                    Some(_) => return Err("no such message".into()),
                    None => {
                        let last = chat.last_reply().ok_or("Claude has written nothing yet")?;
                        chat.remark(|chat| chat.add_tags(last, &tags));
                    }
                }
                cx.notify();
            }
            StartTag { chat, message } => {
                let id = self.chat_id(chat)?;
                self.chat(id).filter(|c| message < c.messages.len()).ok_or("no such message")?;
                self.start_tag(id, message, cx);
            }
            Change { chat, path, before, after, text } => {
                let id = self.chat_id(chat)?;
                let read = |file: Option<&str>| -> Result<String, String> {
                    let Some(file) = file else { return Ok(String::new()) };
                    if !file.starts_with('/') {
                        return Err(format!("{file} is not an absolute path"));
                    }
                    std::fs::read_to_string(file).map_err(|e| format!("{file}: {e}"))
                };
                let old = read(before.as_deref())?;
                let new = read(Some(after.as_deref().unwrap_or(&path)))?;
                if old == new {
                    return Err(format!("{path} has no change"));
                }
                let chat = self.chat_mut(id).expect("checked");
                chat.messages.push(Message::Tool {
                    id: format!("change-{}", chat.messages.len()),
                    title: format!("Changed {path}").into(),
                    kind: "edit".into(),
                    input: SharedString::default(),
                    output: text.unwrap_or_default().into(),
                    status: "completed".into(),
                    diff: Some(agent::Diff { path, old, new }),
                    parent: None,
                    plan: None,
                    approval: None,
                });
                chat.touch();
                cx.notify();
            }
            Focus { message } => {
                self.footer_menu = None;
                match message {
                    Some(index) if index < self.active_chat().messages.len() => self.focus_message(index, cx),
                    Some(_) => return Err("no such message".into()),
                    None => {
                        self.focused = None;
                        cx.notify();
                    }
                }
            }
            Scroll { by } => self.scroll_by(by, cx),
            Search { query } => self.start_search(query, cx),
            Find { source, query } => self.start_find(source, query, cx),
            FindSelect { by, index } => {
                let finder = self.finder.as_mut().ok_or("the finder is not open")?;
                match (by, index) {
                    (_, Some(index)) if index >= finder.picker.results().len() => return Err(format!("no result {index}")),
                    (_, Some(index)) => finder.picker.select(index),
                    (Some(by), None) => finder.picker.move_by(by),
                    (None, None) => return Err("give `by` or `index`".into()),
                }
                cx.notify();
            }
            FindOpen { index, alt } => return self.find_open(index, alt, cx),
            CloseFind => self.close_find(cx),
            SearchStep { by } => self.search_step(by, cx),
            CloseSearch => self.finish_search(cx),
            ToggleFooterMenu { menu } => {
                self.footer_menu = if self.footer_menu == Some(menu) { None } else { Some(menu) };
                cx.notify();
            }
            CloseMenus => {
                self.context = None;
                self.footer_menu = None;
                self.menu = None;
                cx.notify();
            }
        }
        Ok(Value::Null)
    }

    /// The Neovim buffer being typed into.
    pub(super) fn current_buffer(&self) -> String {
        if self.renaming.is_some() {
            RENAME.into()
        } else if self.finder.is_some() {
            FIND.into()
        } else if self.search.is_some() {
            SEARCH.into()
        } else {
            buffer(self.active)
        }
    }

    /// Attaches files to go with the chat's next message.
    fn attach(&mut self, id: usize, files: Vec<PathBuf>, cx: &mut Context<Self>) -> Result<(), String> {
        for file in &files {
            if !absolute(file)?.exists() {
                return Err(format!("{}: no such file", file.display()));
            }
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.files.extend(files);
        }
        cx.notify();
        Ok(())
    }

    /// The permission request to answer, and the id of the choice.
    pub(super) fn choice(&self, id: usize, message: Option<usize>, choice: Option<Choice>) -> Result<(usize, String), String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        let waiting = chat.messages.iter().enumerate().rev().find_map(|(i, m)| match m {
            Message::Tool { approval: Some(a), .. } if message.is_none_or(|n| n == i) => Some((i, a)),
            _ => None,
        });
        let (index, approval) = waiting.ok_or("no permission request is waiting")?;
        let found = match &choice {
            None => approval.choices.iter().find(|c| c.kind == "allow_once").or(approval.choices.first()),
            Some(Choice::Number(n)) => n.checked_sub(1).and_then(|n| approval.choices.get(n)),
            Some(Choice::Id(wanted)) => approval.choices.iter().find(|c| c.id == *wanted),
        };
        found.map(|c| (index, c.id.clone())).ok_or_else(|| format!("no such choice: {choice:?}"))
    }

    /// The question to answer: `message`, else the latest still open.
    pub(super) fn open_question(&self, id: usize, message: Option<usize>) -> Result<usize, String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        chat.messages
            .iter()
            .enumerate()
            .rev()
            .find_map(|(i, m)| matches!(m, Message::Question { request: Some(_), .. } if message.is_none_or(|n| n == i)).then_some(i))
            .ok_or_else(|| "no question is waiting".into())
    }
}

/// `path`, if it is absolute: relative to what would be anyone's guess.
fn absolute(path: &std::path::Path) -> Result<&std::path::Path, String> {
    if path.is_absolute() { Ok(path) } else { Err(format!("{}: paths must be absolute", path.display())) }
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;

    /// The variant names serde knows, from its error for an unknown one, so
    /// a variant added without an example below fails the test.
    pub(crate) fn variants<T: serde::de::DeserializeOwned + std::fmt::Debug>(tag: &str) -> Vec<String> {
        let error = serde_json::from_value::<T>(json!({ tag: "?" })).unwrap_err().to_string();
        let list = error.split("expected one of ").nth(1).expect("serde lists the variants");
        list.split(", ").map(|v| v.trim_matches(|c: char| c == '`' || c.is_whitespace()).to_string()).collect()
    }

    fn examples() -> Vec<Action> {
        use Action::*;
        let path = || Some(PathBuf::from("/tmp/x.md"));
        vec![
            Show { push: true },
            Hide,
            Toggle { push: false },
            NewChatOrShow,
            Attend,
            Resize { percent: 33. },
            TextSize { size: 18. },
            Opacity { percent: Some(60.), transparent: None },
            TabBar { side: Some(TabSide::Left), collapsed: None },
            DiffView { split: true },
            BannerPosition { position: super::BannerPosition::BottomRight },
            TodosLayout { board: true },
            SchedulesLayout { graph: true },
            ClearNotifications,
            ToggleSettings,
            Docs,
            MoveFilter { kind: "tool".into(), to: "user".into() },
            Filter { chat: Some(1), kinds: vec!["tool".into(), "agent".into()] },
            ViewImage { path: Some("/tmp/a.png".into()) },
            ResizePane { chat: Some(2), width: Some(0.3), height: None },
            Reload,
            NewChat { here: true, folder: None, background: false, parent: None },
            NewChat { here: false, folder: Some("/tmp".into()), background: true, parent: Some(3) },
            Project { folder: "/home/me/app".into(), folded: true },
            FoldRelated { chat: 3, folded: true },
            Open { chat: 2 },
            StepTab { by: -1 },
            StepRelated { by: -1 },
            StepChat { by: 1 },
            LastTab,
            MoveChat { chat: Some(1), to: None },
            Close { chat: None, tab: true },
            CloseTabs { chat: Some(2), side: Side::Right },
            CloseTabs { chat: None, side: Side::All },
            Delete { chat: Some(3) },
            FileChat { chat: Some(3), folder: Some("Work".into()), tab: true },
            Folder { folder: "Work".into(), to: Some("Clients".into()), folded: Some(true) },
            StartRenameFolder { folder: "Work".into() },
            NewFolder { chat: None, tab: false, parent: None },
            NewFolder { chat: Some(3), tab: false, parent: Some("Work/Clients".into()) },
            ReadOnly { chat: Some(3), on: true },
            Schedule { chat: Some(3), cron: Some("0 9 * * 1-5".into()), text: Some("Summarise my open PRs".into()), paused: None },
            RunSchedule { chat: None },
            StartSchedule { chat: Some(3) },
            Quest { folder: Some("/tmp".into()), text: Some("A blog".into()) },
            QuestStage { chat: Some(3), stage: crate::chat::Stage::Working },
            StartRename { chat: None, tab: true },
            Rename { chat: Some(1), title: "Mine".into(), tab: false },
            CancelRename,
            Fork { chat: None, parent: None },
            Fork { chat: Some(2), parent: Some(1) },
            Pin { chat: Some(1), pinned: true, tab: false },
            Vim { chat: Some(2), on: false },
            Skill { name: "drawer".into(), loaded: false },
            Split { down: true, with: None },
            TodoSidebar { collapsed: Some(true), left: None, width: None },
            MoveWidget { chat: Some(1), id: "prs".into(), to: "todo".into() },
            ResizePrompt { height: 300. },
            HideTodo { chat: None, widget: None, item: Some("Build".into()), hidden: true },
            Action::widget(1, "prs", |w| w.text = Some("[~] #4 Fix | https://x.io/4".into())),
            Action::widget(1, "prs", |w| w.hooks = Some([("add".to_string(), "say {item}".to_string())].into())),
            Notify { chat: None, text: "Merged".into() },
            PinItem { chat: None, id: "prs".into(), item: "#4 Fix".into(), pinned: true },
            RemoveWidget { chat: None, id: "prs".into() },
            Action::widget(1, "linear", |w| (w.shared, w.title) = (Some(true), Some("Linear".into()))),
            UseWidget { chat: Some(2), id: "linear".into(), used: true },
            ClickItem { chat: None, id: "prs".into(), item: "#4 Fix".into() },
            Linear { chat: Some(1), ticket: "ENG-123".into() },
            Github { chat: Some(1), pr: "octo/app#42".into() },
            TodoFilter { statuses: vec!["in_progress".into()] },
            StartTodoEdit { chat: None },
            CancelTodoEdit,
            EditTodo { chat: Some(1), items: vec![] },
            ClosePane { chat: Some(2) },
            FocusPane { to: Direction::Left },
            ZoomPane,
            Todo { chat: None, items: vec![agent::PlanEntry { content: "Build".into(), status: "in_progress".into(), ..Default::default() }] },
            CopyChatId { chat: 1 },
            AgentKey { key: "#".into() },
            MoveTab { chat: 1, to: 2 },
            Import { session: "abc".into() },
            Export { chat: None, path: path() },
            SetFolder { chat: None, folder: Some("/tmp".into()) },
            ToggleHistory,
            SetPrompt { chat: None, text: "hi".into() },
            Recall { chat: None, by: -1 },
            Keys { keys: "<Esc>dd".into() },
            Send { chat: Some(1), text: Some("hi".into()), files: vec!["/tmp/a.png".into()] },
            Stop { chat: None },
            Retry { chat: None, message: 0 },
            Edit { chat: None, message: 4 },
            Shell { chat: None, command: "ls".into() },
            Attach { chat: None, files: vec!["/tmp/a".into()] },
            RemoveFile { chat: None, index: 0 },
            Complete { index: 1 },
            Play { path: "/tmp/a.wav".into() },
            Voice { chat: None, on: true },
            ReadMessage { chat: None, message: 2 },
            Say { text: "Done.".into() },
            Hush,
            Dictate { chat: None, send: true },
            CancelDictation,
            CheckAudio { mic: Some(OwnMic::Laptop) },
            VoiceLanguage { language: crate::settings::Language::Fr },
            VoiceName { name: "anna".into() },
            VoiceHook { words: "send now".into(), on: false, minutes: Some(60) },
            Answer { chat: None, message: None, choice: Some(Choice::Number(2)) },
            Pick { chat: None, message: Some(3), field: 0, option: "Rust".into() },
            AnswerQuestion { chat: None, message: None, text: Some("note".into()) },
            SkipQuestion { chat: None, message: None },
            OpenAnswers { chat: Some(1) },
            FillAnswer { chat: None, row: 1, text: "Yes".into() },
            EditAnswer { chat: None, row: 0 },
            UseRecommended { chat: None },
            SubmitAnswers { chat: Some(1) },
            CycleMode { chat: None },
            Set { chat: None, setting: "model".into(), value: "opus".into() },
            Action::Agent { chat: Some(1), agent: agent::Agent::Codex, model: Some("gpt-6.3-astra".into()) },
            ShowModel { model: "haiku".into(), shown: false },
            Mute { chat: Some(1), muted: true },
            ToggleUsage,
            ToggleTodos,
            ToggleSchedules,
            ToggleMenu { setting: "effort".into() },
            Expand { chat: None, message: 2, expanded: true },
            CopyMessage { chat: None, message: 2 },
            CopySelection,
            Note { chat: None, message: 2, noted: true },
            HideMessage { chat: None, message: 2, hidden: true },
            Tag { chat: None, message: Some(2), reply: false, tags: vec!["bug".into()] },
            StartTag { chat: None, message: 2 },
            Change { chat: Some(1), path: "/tmp/a.rs".into(), before: Some("/tmp/a.rs.orig".into()), after: None, text: Some("why".into()) },
            Focus { message: Some(1) },
            Scroll { by: -60. },
            Search { query: Some("error".into()) },
            Find { source: Some(Source::Files), query: Some("mod.rs".into()) },
            FindSelect { by: Some(-1), index: None },
            FindOpen { index: Some(2), alt: true },
            CloseFind,
            SearchStep { by: 1 },
            CloseSearch,
            ToggleFooterMenu { menu: FooterMenu::Notes },
            CloseMenus,
        ]
    }

    #[test]
    fn every_action_round_trips() {
        let examples = examples();
        for action in &examples {
            let json = serde_json::to_string(action).unwrap();
            assert_eq!(Request::parse(&json), Ok(Request::Action(action.clone())), "{json}");
        }
        let mut named: Vec<String> =
            examples.iter().map(|a| serde_json::to_value(a).unwrap()["action"].as_str().unwrap().to_string()).collect();
        named.sort();
        named.dedup();
        let mut all = variants::<Action>("action");
        all.sort();
        assert_eq!(named, all, "every action needs an example");
    }

    #[test]
    fn requests_are_read_as_the_ui_builds_them() {
        let parse = |s: &str| Request::parse(s);
        assert_eq!(parse(r#"{"action":"send","chat":3,"text":"hi"}"#), Ok(Request::Action(Action::Send {
            chat: Some(3),
            text: Some("hi".into()),
            files: vec![],
        })));
        assert_eq!(
            parse(r#"{"action":"answer","choice":"allow"}"#),
            Ok(Request::Action(Action::Answer { chat: None, message: None, choice: Some(Choice::Id("allow".into())) }))
        );
        assert!(parse(r#"{"action":"send","chats":3}"#).unwrap_err().contains("unknown field"));
        assert!(parse(r#"{"action":"fly"}"#).unwrap_err().contains("unknown variant"));
        assert!(parse(r#"{"chat":1}"#).is_err());
        assert!(parse("hello").is_err());
    }

    #[test]
    fn bare_words_still_work() {
        let parse = |s: &str| Request::parse(s);
        assert_eq!(parse("toggle\n"), Ok(Request::Action(Action::Toggle { push: false })));
        assert_eq!(parse("toggle-push"), Ok(Request::Action(Action::Toggle { push: true })));
        assert_eq!(parse("new-chat"), Ok(Request::Action(Action::NewChatOrShow)));
        assert_eq!(parse("attend"), Ok(Request::Action(Action::Attend)));
    }

    #[test]
    fn new_chat_shows_itself_unless_in_the_background() {
        let new_chat = |json: &str| match Request::parse(json) {
            Ok(Request::Action(Action::NewChat { background, .. })) => background,
            other => panic!("{other:?}"),
        };
        assert!(!new_chat(r#"{"action":"new_chat"}"#));
        assert!(new_chat(r#"{"action":"new_chat","folder":"/tmp","background":true}"#));
    }

    #[test]
    fn answers_carry_ok() {
        assert_eq!(respond(Ok(Value::Null)), json!({ "ok": true }));
        assert_eq!(respond(Ok(json!({ "chat": 2 }))), json!({ "ok": true, "chat": 2 }));
        assert_eq!(respond(Err("no".into())), json!({ "ok": false, "error": "no" }));
    }
}
