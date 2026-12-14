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
    /// Shows or hides, as $mod+a ($mod+Shift+a with `push`).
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
    /// How opaque the drawer's background is, in percent: 25 to 100 (85 default).
    Opacity { percent: f32 },
    /// Puts the tab bar on the `top`, `bottom`, `left` or `right` edge, and collapses it to
    /// its marks (`collapsed`) or opens it again.
    TabBar { side: Option<TabSide>, collapsed: Option<bool> },
    /// Saves and restarts the drawer in place, as the newest build; running turns are lost.
    Reload,

    /// A new chat in the folder of the one on screen; answers `chat`.
    #[schemars(extend("x-group" = "Tabs and chats"))]
    NewChat,
    /// Shows a chat, giving it a tab again if it was in history. A chat with a pane gets focus;
    /// any other takes the focused pane's place.
    Open { chat: usize },
    /// The tab `by` places along (wraps).
    StepTab { by: isize },
    /// Closes the tab; the chat stays in history (an empty one is deleted). Pinned tabs refuse.
    Close { chat: Option<usize> },
    /// Closes the tabs to the `right` or `left` of the chat's tab, or `all` tabs; pinned ones stay.
    CloseTabs { chat: Option<usize>, side: Side },
    /// Deletes the chat and its session.
    Delete { chat: Option<usize> },
    /// Opens the in-place title editor, as Ctrl+R.
    StartRename { chat: Option<usize> },
    /// Sets the title (whitespace collapsed; blank refused).
    Rename { chat: Option<usize>, title: String },
    /// Closes the title editor.
    CancelRename,
    /// Copies the chat and its session; answers the copy's `chat`.
    Fork { chat: Option<usize> },
    /// Pins or unpins.
    Pin { chat: Option<usize>, pinned: bool },
    /// Puts `chat`'s tab where chat `to`'s is.
    MoveTab { chat: usize, to: usize },
    /// Shows or leaves the settings page (width, text size, tab bar).
    ToggleSettings,
    /// Shows or leaves the history view (and lists `stored` sessions in `state`).
    ToggleHistory,
    /// Opens a stored Claude Code session (from `state.stored`) as a chat.
    Import { session: String },
    /// Writes the chat as markdown to `path`; without one, a save dialog asks the user.
    Export { chat: Option<usize>, path: Option<PathBuf> },
    /// The folder Claude works in, only before the first message; without one, a dialog asks.
    SetFolder { chat: Option<usize>, folder: Option<PathBuf> },

    /// A new chat in a pane right of the focused one (Ctrl+B %), or under it with `down`
    /// (Ctrl+B "); answers `chat`.
    #[schemars(extend("x-group" = "Panes"))]
    Split {
        #[serde(default)]
        down: bool,
    },
    /// Takes the chat's pane away (Ctrl+B x); the chat keeps its tab. The last pane stays.
    ClosePane { chat: Option<usize> },
    /// Focuses the pane `left`, `right`, `up` or `down` of the focused one (Ctrl+h/j/k/l).
    FocusPane { to: Direction },
    /// The focused pane alone fills the drawer, or the panes come back (Ctrl+B z).
    ZoomPane,
    /// Sets the chat's pane to `width` of its row and its row to `height` of the
    /// panes (each 0 to 1, as dragging a border does); the neighbour after it, or
    /// before it when last, gives or takes the difference.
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

    /// The next permission mode, as Alt+M.
    #[schemars(extend("x-group" = "Settings"))]
    CycleMode { chat: Option<usize> },
    /// Sets a setting chip (`model`, `effort`, `mode`, …) to one of its option values
    /// (`state.chat.settings`).
    Set { chat: Option<usize>, setting: String, value: String },
    /// Opens or closes a setting chip's menu.
    ToggleMenu { setting: String },
    /// Turns vim editing of the chat's prompt on or off; off, it stays in insert mode as a plain
    /// text field.
    Vim { chat: Option<usize>, on: bool },
    /// Loads a skill (from `state.skills`) into every new chat's base prompt, or leaves it out.
    /// The drawer skill is loaded by default. Chats already running keep the prompt they started
    /// with.
    Skill { name: String, loaded: bool },

    /// Shows a tool card or thought whole, or collapses it.
    #[schemars(extend("x-group" = "Conversation"))]
    Expand { chat: Option<usize>, message: usize, expanded: bool },
    /// Copies a message to the clipboard.
    CopyMessage { chat: Option<usize>, message: usize },
    /// *On screen*: copies the text selected with the mouse.
    CopySelection,
    /// Adds a message to the chat's notes, or removes it.
    Note { chat: Option<usize>, message: usize, noted: bool },
    /// Sets the chat's todo list, the whole of it: `[{"content":"…","status":"pending"}]`,
    /// status `pending`, `in_progress` or `completed`. It floats over the chat while any of it
    /// is left to do; `state` reads it back as `chat.todo`.
    Todo { chat: Option<usize>, items: Vec<agent::PlanEntry> },
    /// The todo sidebar: `collapsed` to a strip showing progress, or whole; on the `left` of the
    /// conversation, or the right; `width` in px, 180 to 480 (240 default), as dragging its inner
    /// edge sets it. Each is left as it is when not given.
    TodoSidebar { collapsed: Option<bool>, left: Option<bool>, width: Option<f32> },
    /// Opens the chat's todo list for editing in its sidebar, as checkbox lines (`- [ ]`
    /// pending, `- [~]` in progress, `- [x]` done); Ctrl+Enter saves, Esc in normal mode cancels.
    StartTodoEdit { chat: Option<usize> },
    /// Closes the todo list's editor without saving.
    CancelTodoEdit,
    /// Sets the chat's todo list as the user does: the whole of it, and Claude is sent only
    /// what changed (added, removed, status changes), joining its turn if it is working.
    EditTodo { chat: Option<usize>, items: Vec<agent::PlanEntry> },
    /// *On screen*: picks a message as j/k do; without one, back to the prompt.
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
    /// Empties the notification queue (`notifications` query).
    ClearNotifications,
    /// Puts the filter chip of message kind `kind` where `to`'s is, in every chat (a drag).
    MoveFilter { kind: String, to: String },
    /// Shows only the messages of these `kinds` (`user`, `agent`, `thought`, `plan`,
    /// `question`, `tool`, `error`) in the chat; an empty list shows them all.
    Filter { chat: Option<usize>, kinds: Vec<String> },
    /// Shows the image at `path` whole over the drawer (a click on a thumbnail); without one,
    /// closes it.
    ViewImage { path: Option<PathBuf> },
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
                }
            }
            Hide => self.hide(cx),
            Toggle { push } => self.toggle(push, cx),
            NewChatOrShow => self.new_chat_or_show(cx),
            Attend => self.attend(cx),
            Resize { percent } => self.resize(percent_of(self.area, percent), cx),
            TextSize { size } => self.set_text_size(size, cx),
            Opacity { percent } => {
                self.opacity = percent.clamp(*OPACITIES.start(), *OPACITIES.end());
                cx.notify();
            }
            TabBar { side, collapsed } => {
                self.tab_side = side.unwrap_or(self.tab_side);
                self.tabs_collapsed = collapsed.unwrap_or(self.tabs_collapsed);
                self.scrolled_to = None;
                cx.notify();
            }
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
                if let Some(bad) = kinds.iter().find(|k| !Message::KINDS.contains(&k.as_str())) {
                    return Err(format!("no message kind {bad:?}; they are {:?}", Message::KINDS));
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

            NewChat => return made(self.new_chat(cx)),
            Open { chat } => self.open(self.chat_id(Some(chat))?, cx),
            StepTab { by } => self.step_tab(by, cx),
            Close { chat } => {
                let id = self.chat_id(chat)?;
                if self.chat(id).is_some_and(|c| c.pinned) {
                    return Err(format!("chat {id} is pinned: unpin it to close it"));
                }
                self.close(id, cx);
            }
            CloseTabs { chat, side } => {
                let id = self.chat_id(chat)?;
                let order = self.tab_order();
                let at = order.iter().position(|&c| c == id).ok_or_else(|| format!("chat {id} has no tab"))?;
                let closing = match side {
                    Side::Right => &order[at + 1..],
                    Side::Left => &order[..at],
                    Side::All => &order[..],
                };
                for &tab in closing {
                    if !self.chat(tab).is_some_and(|c| c.pinned) {
                        self.close(tab, cx);
                    }
                }
            }
            Delete { chat } => self.delete(self.chat_id(chat)?, cx),
            StartRename { chat } => self.start_rename(self.chat_id(chat)?, cx),
            Rename { chat, title } => {
                let id = self.chat_id(chat)?;
                if self.renaming.as_ref().is_some_and(|(r, _)| *r == id) {
                    self.finish_rename(Some(title));
                } else if !self.retitle(id, &title) {
                    return Err("the title is blank".into());
                }
                cx.notify();
            }
            CancelRename => {
                self.finish_rename(None);
                cx.notify();
            }
            Fork { chat } => return self.fork(self.chat_id(chat)?, cx).map_or_else(|| Err("cannot copy the chat".into()), made),
            Pin { chat, pinned } => {
                let id = self.chat_id(chat)?;
                if let Some(chat) = self.chat_mut(id) {
                    chat.pinned = pinned;
                }
                cx.notify();
            }
            Todo { chat, items } => {
                let id = self.chat_id(chat)?;
                if let Some(chat) = self.chat_mut(id) {
                    chat.apply(agent::Event::Plan(items));
                }
                cx.notify();
            }
            Split { down } => return made(self.split(down, cx)),
            StartTodoEdit { chat } => self.start_todo_edit(self.chat_id(chat)?, cx),
            CancelTodoEdit => self.finish_todo_edit(None, cx),
            EditTodo { chat, items } => self.edit_todo(self.chat_id(chat)?, items, cx)?,
            TodoSidebar { collapsed, left, width } => {
                self.todo_collapsed = collapsed.unwrap_or(self.todo_collapsed);
                self.todo_left = left.unwrap_or(self.todo_left);
                self.todo_width = width.unwrap_or(self.todo_width).clamp(*TODO_WIDTHS.start(), *TODO_WIDTHS.end());
                cx.notify();
            }
            ClosePane { chat } => self.close_pane(self.chat_id(chat)?, cx)?,
            FocusPane { to } => self.focus_pane(to, cx),
            ZoomPane => {
                self.zoomed = !self.zoomed;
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

            SetPrompt { chat, text } => self.set_prompt(self.chat_id(chat)?, text, cx),
            Recall { chat, by } => self.recall(self.chat_id(chat)?, by, cx),
            Keys { keys } => self.nvim.input(&keys),
            Send { chat, text, files } => {
                let id = self.chat_id(chat)?;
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
                let Some(chat) = self.chat_mut(id) else { return Err(format!("no chat {id}")) };
                let (text, files) = chat.send(text).ok_or("nothing to send")?;
                // What `!` commands printed goes along, ahead of the message.
                let context = std::mem::take(&mut chat.shell_context);
                let text = if context.is_empty() { text } else { format!("{context}\n{text}") };
                self.ask(id, text, files);
                cx.notify();
                return made(id);
            }
            Stop { chat } => self.stop(self.chat_id(chat)?),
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
                chat.bookmarks.retain(|&i| i != message);
                if noted {
                    chat.bookmarks.push(message);
                }
                self.show_toast(if noted { "Saved to notes" } else { "Removed from notes" }, cx);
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
    fn choice(&self, id: usize, message: Option<usize>, choice: Option<Choice>) -> Result<(usize, String), String> {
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
    fn open_question(&self, id: usize, message: Option<usize>) -> Result<usize, String> {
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
            Opacity { percent: 60. },
            TabBar { side: Some(TabSide::Left), collapsed: None },
            ClearNotifications,
            ToggleSettings,
            MoveFilter { kind: "tool".into(), to: "user".into() },
            Filter { chat: Some(1), kinds: vec!["tool".into(), "agent".into()] },
            ViewImage { path: Some("/tmp/a.png".into()) },
            ResizePane { chat: Some(2), width: Some(0.3), height: None },
            Reload,
            NewChat,
            Open { chat: 2 },
            StepTab { by: -1 },
            Close { chat: None },
            CloseTabs { chat: Some(2), side: Side::Right },
            CloseTabs { chat: None, side: Side::All },
            Delete { chat: Some(3) },
            StartRename { chat: None },
            Rename { chat: Some(1), title: "Mine".into() },
            CancelRename,
            Fork { chat: None },
            Pin { chat: Some(1), pinned: true },
            Vim { chat: Some(2), on: false },
            Skill { name: "drawer".into(), loaded: false },
            Split { down: true },
            TodoSidebar { collapsed: Some(true), left: None, width: None },
            StartTodoEdit { chat: None },
            CancelTodoEdit,
            EditTodo { chat: Some(1), items: vec![] },
            ClosePane { chat: Some(2) },
            FocusPane { to: Direction::Left },
            ZoomPane,
            Todo { chat: None, items: vec![agent::PlanEntry { content: "Build".into(), status: "in_progress".into(), ..Default::default() }] },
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
            Answer { chat: None, message: None, choice: Some(Choice::Number(2)) },
            Pick { chat: None, message: Some(3), field: 0, option: "Rust".into() },
            AnswerQuestion { chat: None, message: None, text: Some("note".into()) },
            SkipQuestion { chat: None, message: None },
            CycleMode { chat: None },
            Set { chat: None, setting: "model".into(), value: "opus".into() },
            ToggleMenu { setting: "effort".into() },
            Expand { chat: None, message: 2, expanded: true },
            CopyMessage { chat: None, message: 2 },
            CopySelection,
            Note { chat: None, message: 2, noted: true },
            Focus { message: Some(1) },
            Scroll { by: -60. },
            Search { query: Some("error".into()) },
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
    fn answers_carry_ok() {
        assert_eq!(respond(Ok(Value::Null)), json!({ "ok": true }));
        assert_eq!(respond(Ok(json!({ "chat": 2 }))), json!({ "ok": true, "chat": 2 }));
        assert_eq!(respond(Err("no".into())), json!({ "ok": false, "error": "no" }));
    }
}
