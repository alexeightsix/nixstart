//! The drawer view: tabs of open chats, the open chat or the history of all
//! of them, and the composer. The one place app state meets the ui
//! components, which only take plain values.

use std::{
    collections::{HashMap, HashSet},
    path::PathBuf,
    rc::Rc,
    time::{Duration, Instant, SystemTime},
};

use gpui::{
    AnyElement, App, ClipboardItem, Context, DragMoveEvent, SharedString, FocusHandle, KeyDownEvent, ScrollHandle, Subscription,
    Task, Window, div, prelude::*, px, rgb,
};

use crate::{
    agent,
    chat::{self, Chat, Message, Prompt},
    markdown,
    clipboard,
    i3::{self, Rect},
    nvim::{self, Event, Nvim},
    store,
    theme::*,
    ui,
};

/// The width it opens at and the widths it can be dragged between, as
/// percentages of the workspace.
const MIN_PERCENT: i32 = 25;
const MAX_PERCENT: i32 = 75;
/// The quick-size buttons.
const PRESETS: [i32; 4] = [25, 33, 50, 75];
/// What Ctrl+Left and Ctrl+Right change the width by.
const STEP_PERCENT: i32 = 5;
/// The rem size, in px, and what Ctrl+= and Ctrl+- move between.
const TEXT_SIZE: f32 = 16.;
const TEXT_SIZES: std::ops::RangeInclusive<f32> = 12.0..=24.0;
/// How long the window must sit still before its position is checked.
const SETTLE: Duration = Duration::from_millis(150);
/// How long changes wait before being written to disk.
const SAVE_AFTER: Duration = Duration::from_secs(1);
/// Neovim's buffer for the title being renamed.
const RENAME: &str = "rename";
/// The Neovim buffer of the search field (Ctrl+F).
const SEARCH: &str = "search";
/// How tall the prompt is; longer text scrolls inside it.
const PROMPT_HEIGHT: f32 = 6.;

/// The width it opens at until it is resized, which is remembered.
const OPEN_PERCENT: i32 = 50;

/// Where the drawer opens on `area`.
pub fn opening_rect(area: Rect) -> Rect {
    area.right_strip(percent_of(area, OPEN_PERCENT))
}

fn percent_of(area: Rect, percent: i32) -> i32 {
    area.w * percent / 100
}

/// Neovim's buffer for a chat's prompt.
fn buffer(id: usize) -> String {
    format!("chat-{id}")
}

fn chat_of_buffer(name: &str) -> Option<usize> {
    name.strip_prefix("chat-")?.parse().ok()
}

/// Text selected with the mouse: in one block of one message, from where
/// the drag started to where it got, as byte offsets into that block.
#[derive(Clone)]
struct Selection {
    message: usize,
    block: usize,
    anchor: usize,
    head: usize,
    text: SharedString,
}

impl Selection {
    fn range(&self) -> std::ops::Range<usize> {
        self.anchor.min(self.head)..self.anchor.max(self.head)
    }
}

/// A search over the chat's messages: the query, the messages it matches
/// (oldest first), and which match is on screen.
struct Search {
    prompt: Prompt,
    matches: Vec<usize>,
    current: usize,
}

/// What a right-click menu is for.
#[derive(Clone, Copy)]
enum MenuFor {
    /// A message of the chat on screen, by index.
    Message(usize),
    /// A tab, by chat id.
    Tab(usize),
}

/// The completions for the prompt: the stretch they replace, and each
/// one's label and the text it writes.
struct Completion {
    range: std::ops::Range<usize>,
    items: Vec<(String, String)>,
    title: &'static str,
}

#[derive(PartialEq)]
enum View {
    Chat,
    History,
}

pub struct Drawer {
    /// Every chat, open in a tab or not: the history.
    chats: Vec<Chat>,
    /// The id of the chat on screen.
    active: usize,
    next_id: usize,
    view: View,
    history_scroll: ScrollHandle,
    tab_scroll: ScrollHandle,
    /// The chat the tab strip last scrolled to.
    scrolled_to: Option<usize>,
    /// The chat whose title is being edited, and the edit.
    renaming: Option<(usize, Prompt)>,
    /// Ctrl+F: the search over the chat on screen.
    search: Option<Search>,
    /// Text selected with the mouse: a message of the chat on screen, and
    /// where the drag started and has got to, as byte offsets.
    selection: Option<Selection>,
    /// The message just copied, marked "Copied" for a moment.
    copied: Option<usize>,
    /// A right-click menu: where, and what it is for.
    context: Option<(gpui::Point<gpui::Pixels>, MenuFor)>,
    /// The files of each folder chats work in, for "@" mentions.
    file_lists: HashMap<PathBuf, Rc<Vec<String>>>,
    /// `!` commands started, to name their cards.
    shells: usize,
    /// Claude Code's MCP servers and how each is: (name, status).
    mcp: Vec<(String, String)>,
    /// Agent replies' markdown as last parsed, by the text's hash.
    markdown: std::cell::RefCell<HashMap<u64, Rc<Vec<markdown::Block>>>>,
    /// The prompt's scroll, kept on its caret's line.
    prompt_scroll: ScrollHandle,
    nvim: Nvim,
    /// Chats with a Neovim buffer, made the first time each is shown.
    buffered: HashSet<usize>,
    /// Neovim was last in insert mode: switching chats keeps it there.
    inserting: bool,
    text_size: f32,
    focus: FocusHandle,
    area: Rect,
    width: i32,
    push: bool,
    visible: bool,
    /// Times shown, so the slide-in plays again on each.
    shown: usize,
    /// When the window last moved or resized, until checked against i3.
    moved_at: Option<Instant>,
    /// When something first changed since the last save.
    changed_at: Option<Instant>,
    saved: String,
    /// The bar's counts as last written (`write_status`).
    status: String,
    /// Each chat's Claude Code process, started when the chat is first shown.
    sessions: HashMap<usize, agent::Session>,
    /// The setting whose menu is open above the composer.
    menu: Option<String>,
    /// Tool cards and thoughts shown whole: (chat, message).
    expanded: HashSet<(usize, usize)>,
    /// Diffs' colours as last worked out, by the diff's hash.
    diff_colors: std::cell::RefCell<HashMap<u64, Rc<Vec<Vec<(std::ops::Range<usize>, u32)>>>>>,
    /// The sound playing, and its player.
    playing: Rc<std::cell::RefCell<Option<(PathBuf, std::process::Child)>>>,
    /// Claude Code's own sessions (a terminal's), listed in the history.
    stored: Vec<agent::StoredSession>,
    /// The completion picked in the menu over the composer.
    pick: usize,
    /// Where those processes' events go, tagged with their chat.
    agent_events: smol::channel::Sender<(usize, agent::Event)>,
    _moves: Subscription,
    _nvim_events: Task<()>,
    _agent_events: Task<()>,
}

impl Drawer {
    pub fn new(area: Rect, push: bool, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let moves = cx.observe_window_bounds(window, |this, _, _| {
            this.moved_at.get_or_insert_with(Instant::now);
        });
        let (nvim, nvim_events) = start_nvim(cx);
        let (agent_events, agent_rx) = smol::channel::unbounded();
        let agent_task = cx.spawn(async move |this, cx| {
            while let Ok((id, event)) = agent_rx.recv().await {
                if this.update(cx, |d, cx| d.on_agent(id, event, cx)).is_err() {
                    break;
                }
            }
        });
        let saved = store::load();
        let width = saved.as_ref().map_or(percent_of(area, OPEN_PERCENT), |s| (s.width * area.w as f32) as i32);
        let text_size = saved.as_ref().map_or(TEXT_SIZE, |s| s.text_size);
        let (mut chats, mut active) = saved.map_or((Vec::new(), 0), |s| (s.chats, s.active));
        if !chats.iter().any(|c| c.id == active && c.open) {
            active = chats.iter().map(|c| c.id).max().unwrap_or(0) + 1;
            chats.push(Chat::new(active));
        }
        let mut drawer = Self {
            next_id: chats.iter().map(|c| c.id).max().unwrap_or(0) + 1,
            chats,
            active,
            view: View::Chat,
            history_scroll: ScrollHandle::new(),
            tab_scroll: ScrollHandle::new(),
            scrolled_to: None,
            renaming: None,
            search: None,
            selection: None,
            copied: None,
            context: None,
            file_lists: HashMap::new(),
            shells: 0,
            mcp: Vec::new(),
            markdown: Default::default(),
            prompt_scroll: ScrollHandle::new(),
            nvim,
            buffered: HashSet::new(),
            inserting: true,
            text_size: text_size.clamp(*TEXT_SIZES.start(), *TEXT_SIZES.end()),
            focus: cx.focus_handle(),
            area,
            width: width.clamp(percent_of(area, MIN_PERCENT), percent_of(area, MAX_PERCENT)),
            push,
            visible: true,
            shown: 0,
            // Checked once mapped, which places it exactly.
            moved_at: Some(Instant::now()),
            changed_at: None,
            saved: String::new(),
            status: String::new(),
            sessions: HashMap::new(),
            menu: None,
            expanded: HashSet::new(),
            diff_colors: Default::default(),
            playing: Default::default(),
            stored: Vec::new(),
            pick: 0,
            agent_events,
            _moves: moves,
            _nvim_events: nvim_events,
            _agent_events: agent_task,
        };
        drawer.show_buffer(active);
        drawer.ensure_session(active);
        drawer.watch_mcp(cx);
        drawer
    }

    pub fn focus(&self) -> &FocusHandle {
        &self.focus
    }

    // --- showing and hiding ------------------------------------------------

    /// $mod+a: hide if shown, show if hidden.
    pub fn toggle(&mut self, push: bool, cx: &mut Context<Self>) {
        if self.visible { self.hide(cx) } else { self.show(push, cx) }
    }

    /// $mod+n: show the drawer, or start another chat if it is showing.
    pub fn new_chat_or_show(&mut self, cx: &mut Context<Self>) {
        if self.visible { self.new_chat(cx) } else { self.show(self.push, cx) }
    }

    /// Closing only hides: the chats are still there when it comes back.
    pub fn hide(&mut self, cx: &mut Context<Self>) {
        if self.visible {
            i3::hide(self.push);
            self.visible = false;
            self.moved_at = None;
            self.save();
            cx.notify();
        }
    }

    fn show(&mut self, push: bool, cx: &mut Context<Self>) {
        self.push = push;
        i3::show();
        i3::place(self.rect(), push);
        self.visible = true;
        self.shown += 1;
        let active = self.active;
        if let Some(chat) = self.chat_mut(active) {
            chat.unread = false;
        }
        cx.notify();
    }

    // --- size and place ----------------------------------------------------

    fn rect(&self) -> Rect {
        self.area.right_strip(self.width)
    }

    fn resize(&mut self, width: i32, cx: &mut Context<Self>) {
        let width =
            width.clamp(percent_of(self.area, MIN_PERCENT), percent_of(self.area, MAX_PERCENT));
        if width != self.width {
            self.width = width;
            i3::place(self.rect(), self.push);
            cx.notify();
        }
    }

    fn set_text_size(&mut self, size: f32, cx: &mut Context<Self>) {
        self.text_size = size.clamp(*TEXT_SIZES.start(), *TEXT_SIZES.end());
        cx.notify();
    }

    /// Puts the window back if something else moved it, such as i3's
    /// $mod+drag. Called on a timer.
    pub fn keep_in_place(&mut self, cx: &mut Context<Self>) {
        let Some(moved_at) = self.moved_at else { return };
        if !self.visible || cx.has_active_drag() || moved_at.elapsed() < SETTLE {
            return;
        }
        match i3::drawer_rect() {
            // Not mapped yet.
            None => return,
            Some(rect) if rect == self.rect() => {}
            Some(_) => i3::place(self.rect(), self.push),
        }
        self.moved_at = None;
    }

    // --- saving ------------------------------------------------------------

    /// Writes the chats and settings once they have been still for a moment.
    /// Called on a timer.
    pub fn save_when_settled(&mut self) {
        if self.changed_at.is_some_and(|at| at.elapsed() >= SAVE_AFTER) {
            self.save();
        }
    }

    fn save(&mut self) {
        self.changed_at = None;
        let json = serde_json::json!({
            "chats": &self.chats,
            "active": self.active,
            "width": self.width as f32 / self.area.w as f32,
            "text_size": self.text_size,
        })
        .to_string();
        if json != self.saved {
            match store::save(&json) {
                Ok(()) => self.saved = json,
                Err(e) => eprintln!("drawer: cannot save the chats: {e}"),
            }
        }
    }

    // --- chats -------------------------------------------------------------

    fn chat(&self, id: usize) -> Option<&Chat> {
        self.chats.iter().find(|c| c.id == id)
    }

    fn chat_mut(&mut self, id: usize) -> Option<&mut Chat> {
        self.chats.iter_mut().find(|c| c.id == id)
    }

    fn active_chat(&self) -> &Chat {
        self.chat(self.active).expect("the active chat exists")
    }

    fn new_chat(&mut self, cx: &mut Context<Self>) {
        let id = self.next_id;
        self.next_id += 1;
        let mut chat = Chat::new(id);
        // Started in the same folder as the chat on screen.
        chat.cwd = self.active_chat().cwd.clone();
        self.chats.push(chat);
        self.open(id, cx);
    }

    /// The open chats in the tab strip's order: pinned first.
    fn tab_order(&self) -> Vec<usize> {
        let open = self.chats.iter().filter(|c| c.open);
        open.clone().filter(|c| c.pinned).chain(open.filter(|c| !c.pinned)).map(|c| c.id).collect()
    }

    /// Shows the tab `by` places along, wrapping round.
    fn step_tab(&mut self, by: isize, cx: &mut Context<Self>) {
        let order = self.tab_order();
        let at = order.iter().position(|id| *id == self.active).unwrap_or(0) as isize;
        let next = order[(at + by).rem_euclid(order.len() as isize) as usize];
        self.open(next, cx);
    }

    /// Asks for the folder a chat works in. Only before its first message:
    /// the session is started over there.
    fn pick_folder(&mut self, id: usize, cx: &mut Context<Self>) {
        let start = self.chat(id).and_then(|c| c.cwd.clone()).or_else(|| std::env::var_os("HOME").map(PathBuf::from));
        cx.spawn(async move |this, cx| {
            let picked = cx
                .background_executor()
                .spawn(async move {
                    let mut zenity = std::process::Command::new("zenity");
                    zenity.args(["--file-selection", "--directory", "--title=Folder for Claude to work in"]);
                    if let Some(start) = start {
                        zenity.arg(format!("--filename={}/", start.display()));
                    }
                    let out = zenity.output().ok().filter(|o| o.status.success())?;
                    let path = String::from_utf8_lossy(&out.stdout).trim().to_string();
                    (!path.is_empty()).then(|| PathBuf::from(path))
                })
                .await;
            let Some(folder) = picked else { return };
            this.update(cx, |d, cx| {
                let Some(chat) = d.chat_mut(id).filter(|c| c.messages.is_empty()) else { return };
                chat.cwd = Some(folder);
                chat.session = None;
                d.sessions.remove(&id);
                d.ensure_session(id);
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    /// Lists Claude Code's stored sessions for the history, off the UI thread.
    fn load_stored(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            let listed = cx.background_executor().spawn(async { agent::list_sessions() }).await;
            this.update(cx, |d, cx| match listed {
                Ok(sessions) => {
                    d.stored = sessions;
                    cx.notify();
                }
                Err(e) => eprintln!("drawer: cannot list Claude Code's sessions: {e}"),
            })
            .ok();
        })
        .detach();
    }

    /// Opens a session started elsewhere as a chat, its history replayed into it.
    fn import(&mut self, stored: agent::StoredSession, cx: &mut Context<Self>) {
        if let Some(id) = self.chats.iter().find(|c| c.session.as_ref() == Some(&stored.id)).map(|c| c.id) {
            return self.open(id, cx);
        }
        let id = self.next_id;
        self.next_id += 1;
        let mut chat = Chat::new(id);
        if !stored.title.is_empty() {
            chat.title = stored.title.into();
            chat.named = true;
        }
        chat.session = Some(stored.id);
        chat.load = true;
        chat.cwd = Some(stored.cwd);
        self.chats.push(chat);
        self.open(id, cx);
    }

    /// Plays a sound, or stops it if it is the one playing.
    fn play(&mut self, path: PathBuf, cx: &mut Context<Self>) {
        let mut playing = self.playing.borrow_mut();
        let same = playing.as_ref().is_some_and(|(p, _)| *p == path);
        if let Some((_, mut child)) = playing.take() {
            child.kill().ok();
            child.wait().ok();
        }
        if !same {
            match std::process::Command::new("pw-play").arg(&path).spawn() {
                Ok(child) => *playing = Some((path, child)),
                Err(e) => eprintln!("drawer: cannot play {}: {e}", path.display()),
            }
        }
        drop(playing);
        cx.notify();
        // Redraws the button once the sound ends by itself.
        let watched = self.playing.clone();
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(300)).await;
                let mut playing = watched.borrow_mut();
                match playing.as_mut().map(|(_, child)| child.try_wait()) {
                    Some(Ok(None)) => continue,
                    Some(_) => *playing = None,
                    None => {}
                }
                break;
            }
            this.update(cx, |_, cx| cx.notify()).ok();
        })
        .detach();
    }

    fn is_playing(&self, path: &std::path::Path) -> bool {
        self.playing.borrow().as_ref().is_some_and(|(p, _)| p == path)
    }

    /// The completions for the prompt on screen, if it is completing.
    fn completion(&self) -> Option<Completion> {
        let chat = self.active_chat();
        let (text, cursor) = (&chat.prompt.text, chat.prompt.cursor);
        match chat::completing(text, cursor)? {
            chat::Completing::Command(query) => {
                let mut found: Vec<&agent::SlashCommand> = chat.commands.iter().filter(|c| c.name.contains(query)).collect();
                found.sort_by_key(|c| !c.name.starts_with(query));
                let items = found.into_iter().take(COMPLETIONS).map(|c| {
                    let about = c.description.lines().next().unwrap_or("");
                    let label = if about.is_empty() { format!("/{}", c.name) } else { format!("/{}  ·  {about}", c.name) };
                    (label, format!("/{} ", c.name))
                });
                Some(Completion { range: 0..text.len(), items: items.collect(), title: "Commands  ·  Tab to complete" })
            }
            chat::Completing::File { start, query } => {
                let files = self.file_lists.get(&self.folder(chat))?;
                let items = chat::match_files(files, query, COMPLETIONS).into_iter().map(|f| (f.clone(), format!("@{f} ")));
                Some(Completion { range: start..cursor, items: items.collect(), title: "Files  ·  Tab to complete" })
            }
        }
        .filter(|c| !c.items.is_empty())
    }

    /// Writes completion `index` into the prompt.
    fn complete(&mut self, index: usize, cx: &mut Context<Self>) {
        let Some(completion) = self.completion() else { return };
        let Some((_, insert)) = completion.items.get(index) else { return };
        let id = self.active;
        let text = &self.active_chat().prompt.text;
        let text = format!("{}{insert}{}", &text[..completion.range.start], &text[completion.range.end..]);
        let caret = completion.range.start + insert.len();
        if let Some(chat) = self.chat_mut(id) {
            chat.prompt.text = text.clone();
            chat.prompt.cursor = caret;
        }
        self.pick = 0;
        self.nvim.replace(&text, caret);
        cx.notify();
    }

    /// The folder a chat works in.
    fn folder(&self, chat: &Chat) -> PathBuf {
        chat.cwd.clone().unwrap_or_else(|| std::env::var_os("HOME").map_or_else(|| "/".into(), PathBuf::from))
    }

    /// Checks Claude Code's MCP servers now and every few minutes, for the footer.
    fn watch_mcp(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            loop {
                let listed = cx
                    .background_executor()
                    .spawn(async {
                        let out = std::process::Command::new("claude")
                            .args(["mcp", "list"])
                            .env_remove("ANTHROPIC_API_KEY")
                            .stdin(std::process::Stdio::null())
                            .output();
                        out.map(|o| mcp_servers(&String::from_utf8_lossy(&o.stdout))).unwrap_or_default()
                    })
                    .await;
                if this
                    .update(cx, |d, cx| {
                        d.mcp = listed;
                        cx.notify();
                    })
                    .is_err()
                {
                    break;
                }
                cx.background_executor().timer(MCP_CHECK).await;
            }
        })
        .detach();
    }

    /// Lists the files of the active chat's folder for "@", once, off the UI thread.
    fn list_files(&mut self, cx: &mut Context<Self>) {
        let folder = self.folder(self.active_chat());
        if self.file_lists.contains_key(&folder) {
            return;
        }
        // Marks it listed at once, so the list starts once.
        self.file_lists.insert(folder.clone(), Rc::new(Vec::new()));
        cx.spawn(async move |this, cx| {
            let listed = {
                let folder = folder.clone();
                cx.background_executor().spawn(async move { files_in(&folder) }).await
            };
            this.update(cx, |d, cx| {
                d.file_lists.insert(folder, Rc::new(listed));
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    /// Runs a `!` command in the chat's folder; its output goes to Claude
    /// with the next message.
    fn run_shell(&mut self, id: usize, command: String, cx: &mut Context<Self>) {
        self.shells += 1;
        let card = format!("shell-{}", self.shells);
        let Some(chat) = self.chat(id) else { return };
        let folder = self.folder(chat);
        if let Some(chat) = self.chat_mut(id) {
            chat.push_shell(card.clone(), &command);
        }
        cx.spawn(async move |this, cx| {
            let run = command.clone();
            let (output, ok) = cx
                .background_executor()
                .spawn(async move {
                    match std::process::Command::new("sh").arg("-c").arg(&run).current_dir(&folder).stdin(std::process::Stdio::null()).output() {
                        Ok(out) => {
                            let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
                            (text.trim_end().to_string(), out.status.success())
                        }
                        Err(e) => (format!("Cannot run it: {e}"), false),
                    }
                })
                .await;
            this.update(cx, |d, cx| {
                if let Some(chat) = d.chat_mut(id) {
                    chat.finish_shell(&card, &command, output, ok);
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
        cx.notify();
    }

    /// Answers question `index` of the chat on screen with what is picked
    /// (and typed in the prompt), or skips it.
    fn reply_question(&mut self, index: usize, answer: bool, cx: &mut Context<Self>) {
        let id = self.active;
        let typed = self.active_chat().prompt.text.clone();
        let free_text = matches!(self.active_chat().messages.get(index),
            Some(Message::Question { form, .. }) if form.fields.iter().any(|f| f.options.is_empty()));
        let Some((request, answers)) = self.chat_mut(id).and_then(|c| c.answer_question(index, answer.then_some(typed.as_str()))) else {
            return;
        };
        // What was typed went into the answer.
        if answer && free_text && !typed.trim().is_empty() {
            if let Some(chat) = self.chat_mut(id) {
                chat.prompt.text.clear();
            }
            self.nvim.replace("", 0);
        }
        if let Some(Err(e)) = self.sessions.get_mut(&id).map(|s| s.reply(&request, answers)) {
            self.fail(id, format!("Claude Code stopped: {e}"));
        }
        cx.notify();
    }

    /// Answers the permission waiting in the chat on screen with its choice
    /// `n` (from 0), or its first "allow once" for None; whether one waited.
    fn answer_by_key(&mut self, n: Option<usize>, cx: &mut Context<Self>) -> bool {
        let chat = self.active_chat();
        let waiting = chat.messages.iter().enumerate().rev().find_map(|(i, m)| match m {
            Message::Tool { approval: Some(a), .. } => Some((i, a)),
            _ => None,
        });
        let Some((index, approval)) = waiting else { return false };
        let choice = match n {
            Some(n) => approval.choices.get(n),
            None => approval.choices.iter().find(|c| c.kind == "allow_once").or(approval.choices.first()),
        };
        let Some(choice) = choice.map(|c| c.id.clone()) else { return false };
        let id = self.active;
        self.answer(id, index, choice, cx);
        true
    }

    /// Alt+M: the next permission mode, as Claude Code's Shift+Tab.
    fn cycle_mode(&mut self, cx: &mut Context<Self>) {
        let Some(mode) = self.active_chat().settings.iter().find(|s| s.id == "mode") else { return };
        let at = mode.options.iter().position(|(v, _)| *v == mode.current).unwrap_or(0);
        let Some((next, _)) = mode.options.get((at + 1) % mode.options.len().max(1)).cloned() else { return };
        self.set("mode".into(), next, cx);
    }

    /// Saves a chat as markdown where the user picks.
    fn export(&mut self, id: usize, cx: &mut Context<Self>) {
        self.context = None;
        let Some(chat) = self.chat(id) else { return };
        let markdown = chat.to_markdown();
        let name: String = chat.title.chars().map(|c| if c.is_alphanumeric() || c == ' ' || c == '-' { c } else { '_' }).collect();
        let home = std::env::var("HOME").unwrap_or_default();
        cx.background_executor()
            .spawn(async move {
                let out = std::process::Command::new("zenity")
                    .args(["--file-selection", "--save", "--confirm-overwrite", "--title=Export chat"])
                    .arg(format!("--filename={home}/{}.md", name.trim()))
                    .output();
                let Some(path) = out.ok().filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
                else {
                    return;
                };
                if let Err(e) = std::fs::write(&path, markdown) {
                    notify("Cannot export the chat", &format!("{path}: {e}"), true);
                }
            })
            .detach();
    }

    /// Sends user message `index` again, or puts it back in the prompt to
    /// change (`edit`): the session is rewound to before it either way.
    fn redo(&mut self, index: usize, edit: bool, cx: &mut Context<Self>) {
        self.context = None;
        let id = self.active;
        let chat = self.active_chat();
        let Some(Message::User { text, files, cursor }) = chat.messages.get(index) else { return };
        let (text, files, cursor) = (text.clone(), files.clone(), cursor.clone());
        let first = !chat.messages[..index].iter().any(|m| matches!(m, Message::User { .. }));
        if cursor.is_none() && !first {
            self.fail(id, "This message cannot be sent again: it has no point to rewind the session to.".into());
            return cx.notify();
        }
        if chat.busy {
            self.stop();
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.cut(index);
        }
        match cursor {
            Some(cursor) => {
                if let Some(Err(e)) = self.sessions.get_mut(&id).map(|s| s.rewind(&cursor)) {
                    self.fail(id, format!("Cannot rewind: {e}"));
                }
            }
            // Before the first message: a new session is the same thing.
            None => {
                self.sessions.remove(&id);
                if let Some(chat) = self.chat_mut(id) {
                    chat.session = None;
                }
            }
        }
        let text = text.to_string();
        if let Some(chat) = self.chat_mut(id) {
            chat.files = files;
            if edit {
                chat.prompt.text = text.clone();
            }
        }
        if edit {
            self.nvim.open(&buffer(id), Some(&text), true, false);
        } else if let Some((text, files)) = self.chat_mut(id).and_then(|c| c.send(text)) {
            self.ask(id, text, files);
        }
        cx.notify();
    }


    /// Starts the drawer afresh, as a new build or after a hang: saves, then
    /// becomes a new drawer in the same process. Its Neovim and Claude
    /// processes lose their pipes and exit; chats resume their sessions.
    fn reload(&mut self) {
        use std::os::unix::process::CommandExt;
        self.save();
        let args: Vec<String> = std::env::args().skip(1).collect();
        // The wrapper's environment (PATH, SUDO_ASKPASS) is still this one.
        let error = std::process::Command::new("/proc/self/exe").args(args).exec();
        eprintln!("drawer: cannot reload: {error}");
    }

    /// A copy of a chat to go another way from, with its own copy of the
    /// session: the original carries on untouched.
    fn fork(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat(id) else { return };
        // Chat holds UI handles and so is not Clone; its saved form copies it.
        let Ok(mut copy) = serde_json::to_value(chat).and_then(serde_json::from_value::<Chat>) else { return };
        let fork_id = self.next_id;
        self.next_id += 1;
        copy.id = fork_id;
        copy.rename(format!("{} (fork)", copy.title));
        copy.pinned = false;
        copy.fork_of = copy.session.take();
        copy.updated = SystemTime::now();
        self.chats.push(copy);
        self.open(fork_id, cx);
    }

    /// Shows a chat, giving it a tab again if it had none.
    fn open(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.open = true;
        chat.unread = false;
        self.active = id;
        self.view = View::Chat;
        self.renaming = None;
        self.search = None;
        self.selection = None;
        self.menu = None;
        self.show_buffer(id);
        self.ensure_session(id);
        cx.notify();
    }

    /// Puts Neovim on the chat's prompt, restoring a saved draft the first time.
    fn show_buffer(&mut self, id: usize) {
        let draft = if self.buffered.insert(id) {
            self.chat(id).map(|c| c.prompt.text.clone()).filter(|t| !t.is_empty())
        } else {
            None
        };
        self.nvim.open(&buffer(id), draft.as_deref(), self.inserting, false);
    }

    /// Closes a tab. The chat stays in history.
    fn close(&mut self, id: usize, cx: &mut Context<Self>) {
        // The last tab stays: closing it would only open a fresh one in its place.
        if self.chats.iter().filter(|c| c.open).count() <= 1 {
            return;
        }
        // Its session ends, unless Claude is working: that finishes first, in
        // the background. The next message resumes it.
        let busy = self.chat(id).is_some_and(|c| c.busy);
        if !busy {
            self.sessions.remove(&id);
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.open = false;
        }
        self.after_removing(id, cx);
    }

    /// Deletes a chat outright.
    fn delete(&mut self, id: usize, cx: &mut Context<Self>) {
        self.chats.retain(|c| c.id != id);
        self.sessions.remove(&id);
        self.buffered.remove(&id);
        self.nvim.drop_buffer(&buffer(id));
        self.after_removing(id, cx);
    }

    /// When a chat lost its tab: the last open one takes over the screen, or
    /// a new chat if none is open.
    fn after_removing(&mut self, id: usize, cx: &mut Context<Self>) {
        let was_renaming = self.renaming.as_ref().is_some_and(|(renaming, _)| *renaming == id);
        if self.active == id {
            match self.chats.iter().rev().find(|c| c.open).map(|c| c.id) {
                Some(next) => self.open(next, cx),
                None => self.new_chat(cx),
            }
        } else if was_renaming {
            self.renaming = None;
            self.show_buffer(self.active);
        }
        cx.notify();
    }

    /// Puts chat `from` where chat `to` is, as when dropping its tab there.
    fn move_tab(&mut self, from: usize, to: usize, cx: &mut Context<Self>) {
        let position = |chats: &[Chat], id| chats.iter().position(|c| c.id == id);
        let (Some(i), Some(j)) = (position(&self.chats, from), position(&self.chats, to)) else { return };
        let chat = self.chats.remove(i);
        self.chats.insert(j, chat);
        cx.notify();
    }

    fn toggle_pin(&mut self, id: usize, cx: &mut Context<Self>) {
        if let Some(chat) = self.chat_mut(id) {
            chat.pinned = !chat.pinned;
            cx.notify();
        }
    }

    fn start_rename(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(title) = self.chat(id).map(|c| c.title.to_string()) else { return };
        self.nvim.open(RENAME, Some(&title), true, true);
        let prompt = Prompt { cursor: title.len(), text: title, ..Prompt::default() };
        self.renaming = Some((id, prompt));
        cx.notify();
    }

    /// Ends a rename, keeping `title` if given and not blank.
    fn finish_rename(&mut self, title: Option<String>) {
        let Some((id, _)) = self.renaming.take() else { return };
        let title = title.map(|t| t.split_whitespace().collect::<Vec<_>>().join(" "));
        if let (Some(chat), Some(title)) = (self.chat_mut(id), title.filter(|t| !t.is_empty())) {
            chat.rename(title);
        }
        self.inserting = true;
        self.show_buffer(self.active);
    }

    /// Ctrl+F: a field over the chat; the newest message matching it shows.
    fn start_search(&mut self, cx: &mut Context<Self>) {
        self.view = View::Chat;
        self.nvim.open(SEARCH, Some(""), true, true);
        self.search = Some(Search { prompt: Prompt::default(), matches: Vec::new(), current: 0 });
        cx.notify();
    }

    fn finish_search(&mut self, cx: &mut Context<Self>) {
        if self.search.take().is_some() {
            self.inserting = true;
            self.show_buffer(self.active);
            cx.notify();
        }
    }

    /// Goes `by` matches along, newer for positive, wrapping round.
    fn search_step(&mut self, by: isize, cx: &mut Context<Self>) {
        let Some(search) = &mut self.search else { return };
        let n = search.matches.len() as isize;
        if n > 0 {
            search.current = (search.current as isize + by).rem_euclid(n) as usize;
            self.show_match();
        }
        cx.notify();
    }

    fn update_search(&mut self, prompt: Prompt) {
        let query = prompt.text.trim().to_lowercase();
        let matches: Vec<usize> = if query.is_empty() {
            Vec::new()
        } else {
            let chat = self.active_chat();
            (0..chat.messages.len()).filter(|i| copy_text(&chat.messages[*i]).to_lowercase().contains(&query)).collect()
        };
        let current = matches.len().saturating_sub(1);
        self.search = Some(Search { prompt, matches, current });
        self.show_match();
    }

    fn show_match(&self) {
        if let Some(index) = self.search.as_ref().and_then(|s| s.matches.get(s.current)) {
            self.active_chat().scroll.scroll_to_item(*index);
        }
    }

    fn toggle_history(&mut self, cx: &mut Context<Self>) {
        if self.view == View::Chat {
            self.load_stored(cx);
        }
        self.view = if self.view == View::History { View::Chat } else { View::History };
        cx.notify();
    }

    /// Attaches the clipboard's files or image. False if it holds neither,
    /// so Neovim pastes the text.
    fn paste_files(&mut self, cx: &mut Context<Self>) -> bool {
        let files = clipboard::files(&store::dir());
        if files.is_empty() {
            return false;
        }
        let active = self.active;
        if let Some(chat) = self.chat_mut(active) {
            chat.files.extend(files);
        }
        cx.notify();
        true
    }

    fn remove_file(&mut self, index: usize, cx: &mut Context<Self>) {
        let active = self.active;
        if let Some(chat) = self.chat_mut(active).filter(|c| index < c.files.len()) {
            chat.files.remove(index);
            cx.notify();
        }
    }

    // --- the agent ---------------------------------------------------------

    /// Starts the chat's Claude Code session (resuming its saved one) if
    /// it has none running.
    fn ensure_session(&mut self, id: usize) {
        if self.sessions.contains_key(&id) {
            return;
        }
        let Some(chat) = self.chat_mut(id) else { return };
        let fork = chat.fork_of.take();
        // Claude Code keeps a session only once it has a message: an empty one is started afresh.
        let resume = if chat.messages.is_empty() && !chat.load { None } else { chat.session.clone() };
        let mut options = agent::Options { fork: fork.is_some(), load: chat.load, resume: fork.or(resume), ..Default::default() };
        if let Some(cwd) = chat.cwd.clone() {
            options.cwd = cwd;
        }
        match agent::Session::start(&options) {
            Ok((session, events)) => {
                let tx = self.agent_events.clone();
                std::thread::spawn(move || {
                    for event in events {
                        if tx.send_blocking((id, event)).is_err() {
                            break;
                        }
                    }
                });
                self.sessions.insert(id, session);
            }
            Err(e) => self.fail(id, format!("Cannot start Claude Code: {e}")),
        }
    }

    /// Sends a message to the chat's Claude Code session.
    fn ask(&mut self, id: usize, text: String, files: Vec<PathBuf>) {
        self.ensure_session(id);
        let sent = self.sessions.get_mut(&id).map(|s| s.send(&text, &files));
        match sent {
            Some(Ok(())) => {
                if let Some(chat) = self.chat_mut(id) {
                    chat.busy = true;
                }
            }
            Some(Err(e)) => {
                self.sessions.remove(&id);
                self.fail(id, format!("Claude Code stopped: {e}"));
            }
            None => {}
        }
    }

    fn fail(&mut self, id: usize, error: String) {
        if let Some(chat) = self.chat_mut(id) {
            chat.apply(agent::Event::Error(error));
            chat.busy = false;
        }
    }

    /// Answers the permission request on message `index` of chat `id` with
    /// one of its choices.
    fn answer(&mut self, id: usize, index: usize, choice: String, cx: &mut Context<Self>) {
        let Some(approval) = self.chat_mut(id).and_then(|c| c.take_approval(index)) else { return };
        let answered = self.sessions.get_mut(&id).map(|s| s.answer(&approval.request, Some(&choice)));
        if let Some(Err(e)) = answered {
            self.fail(id, format!("Claude Code stopped: {e}"));
        }
        cx.notify();
    }

    /// Stops the answer being written in the chat on screen.
    fn stop(&mut self) {
        if let Some(Err(e)) = self.sessions.get_mut(&self.active).map(|s| s.cancel()) {
            eprintln!("drawer: cannot cancel: {e}");
        }
    }

    fn toggle_menu(&mut self, setting: String, cx: &mut Context<Self>) {
        self.menu = if self.menu.as_ref() == Some(&setting) { None } else { Some(setting) };
        cx.notify();
    }

    /// Changes a setting of the chat on screen; the session confirms it
    /// with new settings.
    fn set(&mut self, setting: String, value: String, cx: &mut Context<Self>) {
        self.menu = None;
        if let Some(Err(e)) = self.sessions.get_mut(&self.active).map(|s| s.set(&setting, &value)) {
            eprintln!("drawer: cannot set {setting}: {e}");
        }
        cx.notify();
    }

    fn on_agent(&mut self, id: usize, event: agent::Event, cx: &mut Context<Self>) {
        if matches!(event, agent::Event::Exited { .. }) {
            // Closed on purpose (its tab, or the chat deleted): nothing to say.
            if self.sessions.remove(&id).is_none() {
                return;
            }
        }
        let on_screen = self.visible && self.active == id && matches!(self.view, View::Chat);
        let asks = match &event {
            agent::Event::Permission { tool, .. } => tool.input.clone().or(tool.title.clone()).map(|c| format!("Wants to run: {c}")),
            agent::Event::Question { form, .. } => Some(form.message.clone()),
            _ => None,
        };
        let done = matches!(event, agent::Event::TurnDone { .. });
        // A tab closed while Claude worked: its session ends with the turn.
        if done && self.chat(id).is_some_and(|c| !c.open) {
            self.sessions.remove(&id);
        }
        let Some(chat) = self.chat_mut(id) else { return };
        chat.apply(event);
        if !on_screen {
            if let Some(asks) = asks {
                notify(&chat.title, &asks, true);
            } else if done {
                chat.unread = true;
                notify(&chat.title, chat.last_answer().unwrap_or("Done."), false);
            }
        }
        cx.notify();
    }

    /// The bar's block or a notification: shows the chat waiting on the
    /// user, else the first with an unread answer, else just the drawer.
    pub fn attend(&mut self, cx: &mut Context<Self>) {
        let wanted = self.chats.iter().find(|c| c.waiting()).or_else(|| self.chats.iter().find(|c| c.unread));
        if let Some(id) = wanted.map(|c| c.id) {
            self.open(id, cx);
        }
        if !self.visible {
            self.show(self.push, cx);
        }
    }

    /// Writes what the chats are doing for the bar (home/desktop/wm/statusbar.nix)
    /// when it changes. Called on a timer.
    pub fn write_status(&mut self) {
        let count = |f: &dyn Fn(&Chat) -> bool| self.chats.iter().filter(|c| f(c)).count();
        let status = serde_json::json!({
            "waiting": count(&|c| c.waiting()),
            "unread": count(&|c| c.unread),
            "working": count(&|c| c.busy && !c.waiting()),
        })
        .to_string();
        if status != self.status {
            if let Err(e) = std::fs::write(status_file(), &status) {
                eprintln!("drawer: cannot write its status: {e}");
            }
            self.status = status;
        }
    }

    // --- neovim ------------------------------------------------------------

    fn on_nvim(&mut self, event: Event, cx: &mut Context<Self>) {
        match event {
            Event::State { name, text, cursor, mode, selection } => {
                self.inserting = mode.starts_with('i');
                let state = Prompt { text, cursor, mode, selection };
                if name == SEARCH {
                    if self.search.is_some() {
                        self.update_search(state);
                    }
                    return cx.notify();
                }
                let chat = chat_of_buffer(&name);
                if chat == Some(self.active) {
                    // Keeps the caret's line in view.
                    let line = state.text.get(..state.cursor).unwrap_or(&state.text).matches('\n').count();
                    self.prompt_scroll.scroll_to_item(line);
                }
                let prompt = if name == RENAME {
                    self.renaming.as_mut().map(|(_, p)| p)
                } else {
                    chat.and_then(|id| self.chat_mut(id)).map(|c| &mut c.prompt)
                };
                if let Some(prompt) = prompt {
                    *prompt = state;
                }
                let active = &self.active_chat().prompt;
                if chat == Some(self.active)
                    && matches!(chat::completing(&active.text, active.cursor), Some(chat::Completing::File { .. }))
                {
                    self.list_files(cx);
                }
            }
            Event::Cancel { name } if name == SEARCH => self.finish_search(cx),
            Event::Submit { name, text } if name == RENAME => self.finish_rename(Some(text)),
            Event::Cancel { name } if name == RENAME => self.finish_rename(None),
            Event::Submit { name, text } => {
                let Some(id) = chat_of_buffer(&name) else { return };
                // "!command" runs it here, as in Claude Code.
                if let Some(command) = text.trim_start().strip_prefix('!').map(str::trim).filter(|c| !c.is_empty()) {
                    return self.run_shell(id, command.to_string(), cx);
                }
                let Some(chat) = self.chat_mut(id) else { return };
                if let Some((text, files)) = chat.send(text) {
                    // What `!` commands printed goes along, ahead of the message.
                    let context = std::mem::take(&mut chat.shell_context);
                    let text = if context.is_empty() { text } else { format!("{context}\n{text}") };
                    self.ask(id, text, files);
                }
            }
            Event::Cancel { .. } => {}
            Event::Hide => self.hide(cx),
            Event::Exited => {
                // A fresh Neovim, with each chat's draft put back as it is opened.
                (self.nvim, self._nvim_events) = start_nvim(cx);
                self.buffered.clear();
                self.renaming = None;
                self.search = None;
                self.show_buffer(self.active);
            }
        }
        cx.notify();
    }

    // --- keys --------------------------------------------------------------

    fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let key = &event.keystroke;
        let m = &key.modifiers;
        if self.context.is_some() && key.key == "escape" {
            self.context = None;
            return cx.notify();
        }
        if m.control && !m.alt && !m.platform {
            let step = percent_of(self.area, STEP_PERCENT);
            match key.key.as_str() {
                "q" => return self.hide(cx),
                "r" if !m.shift && self.renaming.is_none() => return self.start_rename(self.active, cx),
                "n" if !m.shift => return self.new_chat(cx),
                "tab" => return self.step_tab(if m.shift { -1 } else { 1 }, cx),
                n @ ("1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9") if !m.shift => {
                    let order = self.tab_order();
                    // Ctrl+9 is the last tab, as in a browser.
                    let index = if n == "9" { order.len() - 1 } else { n.parse::<usize>().unwrap() - 1 };
                    if let Some(id) = order.get(index) {
                        self.open(*id, cx);
                    }
                    return;
                }
                // Copies the text selected with the mouse; without one, it is Neovim's.
                "c" if !m.shift && let Some(text) = self.selected_text() => {
                    return cx.write_to_clipboard(ClipboardItem::new_string(text));
                }
                "f" if self.renaming.is_none() => {
                    return if self.search.is_some() { self.finish_search(cx) } else { self.start_search(cx) };
                }
                // Like a browser tab; a pinned one stays, as it has no close button.
                "w" => {
                    if !self.active_chat().pinned {
                        self.close(self.active, cx);
                    }
                    return;
                }
                // The left edge moves the way the arrow points.
                "left" => return self.resize(self.width + step, cx),
                "right" => return self.resize(self.width - step, cx),
                "=" | "+" => return self.set_text_size(self.text_size + 1., cx),
                "-" => return self.set_text_size(self.text_size - 1., cx),
                "0" => return self.set_text_size(TEXT_SIZE, cx),
                "v" if self.renaming.is_none()
                    && self.view == View::Chat
                    && self.active_chat().prompt.inserting()
                    && self.paste_files(cx) =>
                {
                    return;
                }
                _ => {}
            }
        }
        // The search field's Enter and Escape are the drawer's, not Neovim's.
        if self.search.is_some() && !m.control && !m.alt {
            match key.key.as_str() {
                "enter" => return self.search_step(if m.shift { 1 } else { -1 }, cx),
                "escape" => return self.finish_search(cx),
                _ => {}
            }
        }
        if m.alt && !m.control && key.key == "m" {
            return self.cycle_mode(cx);
        }
        let plain = !m.control && !m.alt && !m.platform;
        let in_chat = self.view == View::Chat && self.renaming.is_none() && self.search.is_none();
        // Esc in normal mode stops Claude, as Esc does in Claude Code (the first
        // Esc leaves insert mode).
        if in_chat && plain && key.key == "escape" && self.active_chat().busy && !self.active_chat().prompt.inserting() {
            return self.stop();
        }
        // A permission waiting, with nothing typed: 1-9 pick a choice, Enter allows once.
        if in_chat && plain && !m.shift && self.active_chat().prompt.text.is_empty() {
            let n = match key.key.as_str() {
                "enter" => Some(None),
                k if k.len() == 1 && k.as_bytes()[0].is_ascii_digit() && k != "0" => Some(Some(k.parse::<usize>().unwrap() - 1)),
                _ => None,
            };
            if let Some(n) = n
                && self.answer_by_key(n, cx)
            {
                return;
            }
        }
        // Shift+Tab: the next tab.
        if key.key == "tab" && m.shift && !m.control && !m.alt && self.renaming.is_none() {
            return self.step_tab(1, cx);
        }
        // The completion menu takes the arrows and Tab while it is open.
        let matches = if in_chat { self.completion().map_or(0, |c| c.items.len()) } else { 0 };
        if matches > 0 && plain && !m.shift {
            match key.key.as_str() {
                "up" => {
                    self.pick = (self.pick + matches - 1) % matches;
                    return cx.notify();
                }
                "down" => {
                    self.pick = (self.pick + 1) % matches;
                    return cx.notify();
                }
                "tab" => return self.complete(self.pick.min(matches - 1), cx),
                _ => {}
            }
        }
        // The arrows scroll the conversation, except within a prompt of several lines.
        if self.view == View::Chat && self.renaming.is_none() && self.search.is_none() && !m.control && !m.alt {
            let prompt = &self.active_chat().prompt;
            let before = prompt.text.get(..prompt.cursor).unwrap_or("");
            let page = f32::from(self.active_chat().scroll.bounds().size.height) * 0.9;
            let by = match key.key.as_str() {
                "up" if !before.contains('\n') => Some(-60.),
                "down" if !prompt.text[before.len()..].contains('\n') => Some(60.),
                "pageup" => Some(-page),
                "pagedown" => Some(page),
                _ => None,
            };
            if let Some(by) = by {
                return self.scroll_by(by, cx);
            }
        }
        // The history has no prompt: Escape goes back to the chat.
        if self.view == View::History && self.renaming.is_none() {
            if key.key == "escape" {
                self.toggle_history(cx);
            }
            return;
        }
        if let Some(keys) = nvim::notation(key) {
            self.nvim.input(&keys);
        }
    }

    // --- rendering ---------------------------------------------------------

    /// A click handler calling `f` on the drawer.
    fn on(cx: &mut Context<Self>, f: impl Fn(&mut Self, &mut Context<Self>) + 'static) -> ui::OnClick {
        let this = cx.weak_entity();
        Rc::new(move |_, cx: &mut App| {
            this.update(cx, |d, cx| f(d, cx)).ok();
        })
    }

    /// A chat's title, or the field editing it.
    fn title(&self, chat: &Chat) -> AnyElement {
        match &self.renaming {
            Some((id, prompt)) if *id == chat.id => text_field(prompt).into_any_element(),
            _ => chat.title.clone().into_any_element(),
        }
    }

    fn tab_bar(&mut self, cx: &mut Context<Self>) -> impl IntoElement {
        let ids = self.tab_order();
        // Brings a newly shown chat's tab into view, once: the strip
        // otherwise scrolls freely with the wheel.
        if self.scrolled_to != Some(self.active) {
            if let Some(index) = ids.iter().position(|id| *id == self.active) {
                self.tab_scroll.scroll_to_item(index);
            }
            self.scrolled_to = Some(self.active);
        }
        let order: Vec<&Chat> = ids.into_iter().filter_map(|id| self.chat(id)).collect();
        let lone = order.len() == 1;
        let tabs = order.into_iter().map(|chat| {
            let id = chat.id;
            let current = self.view == View::Chat && id == self.active;
            // The bar's marks (home/desktop/wm/statusbar.nix): waiting, working, unread.
            let status = if chat.waiting() {
                Some(("󰝥", LOVE, false))
            } else if chat.busy {
                Some(("󰝦", GOLD, true))
            } else if chat.unread {
                Some(("󰝥", FOAM, false))
            } else {
                None
            };
            ui::Tab::new(("tab", id), self.title(chat), current)
                .when_some(status, |tab, (glyph, color, working)| tab.status(glyph, color, working))
                .pinned(chat.pinned)
                .on_select(Self::on(cx, move |d, cx| d.open(id, cx)))
                .on_rename(Self::on(cx, move |d, cx| d.start_rename(id, cx)))
                .when(!lone, |tab| tab.on_close(Self::on(cx, move |d, cx| d.close(id, cx))))
                .on_pin(Self::on(cx, move |d, cx| d.toggle_pin(id, cx)))
                .on_menu({
                    let this = cx.weak_entity();
                    Rc::new(move |at, _, cx: &mut App| {
                        this.update(cx, |d, cx| {
                            d.context = Some((at, MenuFor::Tab(id)));
                            cx.notify();
                        })
                        .ok();
                    })
                })
                .draggable(ui::DraggedTab { key: id, title: chat.title.clone() }, {
                    let this = cx.weak_entity();
                    Rc::new(move |dragged, _, cx: &mut App| {
                        this.update(cx, |d, cx| d.move_tab(dragged, id, cx)).ok();
                    })
                })
                })
            .collect::<Vec<_>>();
        let presets = PRESETS.map(|percent| {
            let width = percent_of(self.area, percent);
            ui::chip(("size", percent as usize), format!("{percent}%"), self.width == width)
                .on_click(cx.listener(move |this, _, _, cx| this.resize(width, cx)))
        });
        div()
            .flex()
            .items_center()
            .gap_1()
            .px_2()
            .py_2()
            .border_b_1()
            .border_color(white(0x0e))
            .child(
                div()
                    .id("tabs")
                    .flex()
                    .flex_1()
                    .gap_0p5()
                    // The wheel scrolls it sideways.
                    .overflow_x_scroll()
                    .track_scroll(&self.tab_scroll)
                    .children(tabs),
            )
            .child(
                ui::icon_button("search", "󰍉")
                    .when(self.search.is_some(), |b| b.bg(white(0x16)).text_color(rgb(TEXT)))
                    .on_click(cx.listener(|this, _, _, cx| {
                        if this.search.is_some() { this.finish_search(cx) } else { this.start_search(cx) }
                    })),
            )
            .child(
                ui::icon_button("new-chat", "󰐕")
                    .on_click(cx.listener(|this, _, _, cx| this.new_chat(cx))),
            )
            .child(
                ui::icon_button("history", "󰋚")
                    .when(self.view == View::History, |b| b.bg(white(0x16)).text_color(rgb(TEXT)))
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_history(cx))),
            )
            .child(ui::segmented(presets))
            .child(ui::segmented(vec![
                ui::chip("text-smaller", "A−", false).on_click(cx.listener(|d, _, _, cx| d.set_text_size(d.text_size - 1., cx))),
                ui::chip("text-size", format!("{}", self.text_size as i32), false)
                    .on_click(cx.listener(|d, _, _, cx| d.set_text_size(TEXT_SIZE, cx))),
                ui::chip("text-larger", "A+", false).on_click(cx.listener(|d, _, _, cx| d.set_text_size(d.text_size + 1., cx))),
            ]))
            .child(ui::icon_button("reload", "󰑓").on_click(cx.listener(|this, _, _, _| this.reload())))
            .child(ui::icon_button("close-drawer", "󰅖").on_click(cx.listener(|this, _, _, cx| this.hide(cx))))
    }

    fn conversation(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let chat = self.active_chat();
        let id = chat.id;
        let this = cx.weak_entity();
        let selection = self.selection.clone();
        // Markdown parsed this time, kept for the next: the rest is dropped.
        let parsed = std::cell::RefCell::new(HashMap::new());
        let colored = std::cell::RefCell::new(HashMap::new());
        // A subagent's tool calls are listed in its Task card, not on their own.
        let mut steps: HashMap<&str, Vec<(&'static str, SharedString, bool)>> = HashMap::new();
        for m in &chat.messages {
            if let Message::Tool { parent: Some(parent), title, kind, status, .. } = m {
                let title = if title.is_empty() { SharedString::from(kind.clone()) } else { title.clone() };
                steps.entry(parent.as_str()).or_default().push((tool_glyph(kind), title, status == "failed"));
            }
        }
        let messages = chat.messages.iter().enumerate().filter(|(_, m)| !matches!(m, Message::Tool { parent: Some(_), .. }));
        let messages = messages.map(|(i, m)| {
            // A block of text the mouse can select: a press starts a selection, a drag extends it.
            let selectable = |block: usize, text: SharedString, styles, links| -> AnyElement {
                let (press, drag, pressed) = (this.clone(), this.clone(), text.clone());
                let on_press: ui::OnIndex = Rc::new(move |at, _, cx| {
                    press
                        .update(cx, |d, cx| {
                            let text = pressed.clone();
                            d.selection = Some(Selection { message: i, block, anchor: at, head: at, text });
                            d.context = None;
                            cx.notify();
                        })
                        .ok();
                });
                let on_drag: ui::OnIndex = Rc::new(move |at, _, cx| {
                    drag.update(cx, |d, cx| {
                        if let Some(s) = d.selection.as_mut().filter(|s| (s.message, s.block) == (i, block)) {
                            s.head = at;
                            cx.notify();
                        }
                    })
                    .ok();
                });
                let selected = selection.as_ref().filter(|s| (s.message, s.block) == (i, block)).map(Selection::range);
                ui::SelectableText::new(("text", i * 1000 + block), text, on_press, on_drag)
                    .styles(styles)
                    .links(links)
                    .selected(selected)
                    .into_any_element()
            };
            let plain = |text: &SharedString| selectable(0, text.clone(), Vec::new(), Vec::new());
            let rich = |text: &SharedString| {
                let key = {
                    use std::hash::{Hash, Hasher};
                    let mut h = std::collections::hash_map::DefaultHasher::new();
                    text.hash(&mut h);
                    h.finish()
                };
                let cached = self.markdown.borrow().get(&key).cloned();
                let blocks = cached.unwrap_or_else(|| Rc::new(markdown::parse(text)));
                parsed.borrow_mut().insert(key, blocks.clone());
                let copy_code = |code: String| -> ui::OnClick {
                    Rc::new(move |_, cx: &mut App| cx.write_to_clipboard(ClipboardItem::new_string(code.clone())))
                };
                ui::markdown(&blocks, &selectable, &copy_code).into_any_element()
            };
            let choices = match m {
                Message::Tool { approval: Some(approval), .. } => approval
                    .choices
                    .iter()
                    .enumerate()
                    .map(|(n, c)| {
                        let choice = c.id.clone();
                        let answer = Self::on(cx, move |d, cx| d.answer(id, i, choice.clone(), cx));
                        // The number answers it from the keyboard.
                        (format!("{}  {}", n + 1, c.name), c.kind == "allow_once", answer)
                    })
                    .collect(),
                _ => Vec::new(),
            };
            let found = self.search.as_ref().map_or(None, |s| {
                s.matches.contains(&i).then_some(s.matches.get(s.current) == Some(&i))
            });
            let menu = this.clone();
            let on_menu: ui::OnPoint = Rc::new(move |at, _, cx| {
                menu.update(cx, |d, cx| {
                    d.context = Some((at, MenuFor::Message(i)));
                    cx.notify();
                })
                .ok();
            });
            let colors = |diff: &agent::Diff, lines: &[String]| -> Rc<Vec<Vec<(std::ops::Range<usize>, u32)>>> {
                let key = {
                    use std::hash::{Hash, Hasher};
                    let mut h = std::collections::hash_map::DefaultHasher::new();
                    (&diff.path, lines).hash(&mut h);
                    h.finish()
                };
                let cached = self.diff_colors.borrow().get(&key).cloned();
                let found = cached.unwrap_or_else(|| {
                    let ext = std::path::Path::new(&diff.path).extension().and_then(|e| e.to_str()).unwrap_or("");
                    Rc::new(split_colors(&markdown::highlight(ext, &lines.join("\n")), lines))
                });
                colored.borrow_mut().insert(key, found.clone());
                found
            };
            let play = |path: &std::path::Path| -> (bool, ui::OnClick) {
                let (path, player) = (path.to_path_buf(), this.clone());
                let playing = self.is_playing(&path);
                (playing, Rc::new(move |_, cx: &mut App| {
                    player.update(cx, |d, cx| d.play(path.clone(), cx)).ok();
                }))
            };
            let select = |block: usize, text: &SharedString| selectable(block, text.clone(), Vec::new(), Vec::new());
            let view = MessageView {
                choices,
                rich: &rich,
                plain: &plain,
                select: &select,
                expanded: self.expanded.contains(&(id, i)),
                toggle: Self::on(cx, move |d, cx| {
                    if !d.expanded.remove(&(id, i)) {
                        d.expanded.insert((id, i));
                    }
                    cx.notify();
                }),
                steps: match m {
                    Message::Tool { id, .. } => steps.get(id.as_str()).cloned().unwrap_or_default(),
                    _ => Vec::new(),
                },
                colors: &colors,
                play: &play,
            };
            let body = match m {
                Message::Question { .. } => self.question(i, m, cx),
                _ => message(i, m, view),
            };
            let copy = Self::on(cx, move |d, cx| d.copy_message(i, cx));
            // Tinted when it matches the search, more so when it is the one on screen.
            // shortcut: the whole message is tinted, not the words that match.
            div()
                .mx(px(-8.))
                .px(px(8.))
                .py(px(4.))
                .my(px(-4.))
                .rounded_2xl()
                .when_some(found, |d, current| d.bg(iris(if current { 0x30 } else { 0x12 })))
                .child(ui::copyable(("message", i), body, self.copied == Some(i), copy, on_menu))
                .into_any_element()
        });
        let mut messages: Vec<AnyElement> = messages.collect();
        *self.markdown.borrow_mut() = parsed.into_inner();
        *self.diff_colors.borrow_mut() = colored.into_inner();
        // Until the first words of the answer arrive, unless it is waiting on the user.
        if chat.busy && !chat.waiting() && !matches!(chat.messages.last(), Some(Message::Agent(_) | Message::Thought(_))) {
            messages.push(ui::thinking().into_any_element());
        }
        // The list with its scrollbar over it; a scroll redraws the bar.
        div()
            .relative()
            .flex_1()
            .min_h_0()
            .flex()
            .flex_col()
            .on_scroll_wheel(cx.listener(|_, _, _, cx| cx.notify()))
            .child(ui::scroll_list(
                ("messages", chat.id),
                &chat.scroll,
                messages,
                ui::empty_state("Ask anything").into_any_element(),
            ))
            .children(ui::scrollbar("messages-scrollbar", &chat.scroll, Self::on(cx, |_, cx| cx.notify())))
    }

    fn history(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let mut chats: Vec<&Chat> = self.chats.iter().collect();
        chats.sort_by_key(|c| (!c.pinned, std::cmp::Reverse(c.updated)));
        let rows = chats.into_iter().map(|chat| {
            let id = chat.id;
            let detail = format!("{} · {}", count(chat.user_messages(), "message"), ago(chat.updated));
            ui::HistoryRow::new(("history", id), self.title(chat), detail)
                .current(id == self.active)
                .on_open(Self::on(cx, move |d, cx| d.open(id, cx)))
                .action("pin", "󰐃", chat.pinned, Self::on(cx, move |d, cx| d.toggle_pin(id, cx)))
                .action("fork", "󰘬", false, Self::on(cx, move |d, cx| d.fork(id, cx)))
                .action("rename", "󰏫", false, Self::on(cx, move |d, cx| d.start_rename(id, cx)))
                .action("export", "󰈔", false, Self::on(cx, move |d, cx| d.export(id, cx)))
                .action("delete", "󰆴", false, Self::on(cx, move |d, cx| d.delete(id, cx)))
                .into_any_element()
        });
        let mut rows: Vec<AnyElement> = rows.collect();
        // Sessions from a terminal's Claude Code, not yet chats here.
        let known: HashSet<&str> = self.chats.iter().filter_map(|c| c.session.as_deref()).collect();
        let home = std::env::var("HOME").unwrap_or_default();
        let stored: Vec<AnyElement> = self
            .stored
            .iter()
            .filter(|s| !known.contains(s.id.as_str()))
            .enumerate()
            .map(|(i, s)| {
                let title = if s.title.is_empty() { "Untitled".to_string() } else { s.title.clone() };
                let when = s.updated.get(..10).unwrap_or("");
                let detail = format!("{} · {when}", s.cwd.display().to_string().replacen(&home, "~", 1));
                let picked = s.clone();
                ui::HistoryRow::new(("stored", i), title, detail)
                    .on_open(Self::on(cx, move |d, cx| d.import(picked.clone(), cx)))
                    .into_any_element()
            })
            .collect();
        if !stored.is_empty() {
            rows.push(
                div().pt_4().pb_1().px_3().text_xs().text_color(rgb(MUTED)).child("Claude Code sessions").into_any_element(),
            );
            rows.extend(stored);
        }
        ui::scroll_list(
            "history-list",
            &self.history_scroll,
            rows,
            ui::empty_state("No chats yet").into_any_element(),
        )
    }

    fn composer(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let chat = self.active_chat();
        let files = chat.files.iter().enumerate().map(|(i, path)| {
            let remove = Some(Self::on(cx, move |d, cx| d.remove_file(i, cx)));
            let play = self.is_playing(path);
            let path_ = path.clone();
            attachment(("file", i), path, px(56.), remove, (play, Self::on(cx, move |d, cx| d.play(path_.clone(), cx))))
        });
        ui::Composer::new(
            text_field(&chat.prompt)
                .placeholder("Ask anything…")
                .scroll(&self.prompt_scroll, gpui::rems(PROMPT_HEIGHT)),
            !chat.prompt.text.trim().is_empty() || !chat.files.is_empty(),
        )
        .busy(chat.busy)
        .files(files.collect())
        .accent(mode_color(&chat.prompt.mode))
        .when(chat.settings.is_empty(), |c| c.tool(ui::chip("starting", "Claude", false)))
        .when_some(self.setting_chips(chat, cx), |composer, chips| {
            chips.into_iter().fold(composer, |composer, chip| composer.tool(chip))
        })
        // While it works, a written prompt is sent (it joins the turn); an empty one stops it.
        .on_send(Self::on(cx, |d, _| {
            let chat = d.active_chat();
            if chat.busy && chat.prompt.text.trim().is_empty() && chat.files.is_empty() { d.stop() } else { d.nvim.submit() }
        }))
    }
}

impl Drawer {
    /// The model, effort and mode, as chips that open their menus.
    fn setting_chips(&self, chat: &Chat, cx: &mut Context<Self>) -> Option<Vec<gpui::Stateful<gpui::Div>>> {
        let chips = ["model", "effort", "mode"].iter().filter_map(|id| {
            let setting = chat.settings.iter().find(|s| s.id == *id)?;
            let name = setting.options.iter().find(|(v, _)| *v == setting.current).map_or(&setting.current, |(_, n)| n);
            // The model actually answering, rather than "Default (recommended)".
            let label = match (*id, &chat.meta.model) {
                ("model", Some(model)) => model_name(model),
                _ => name.clone(),
            };
            let open = self.menu.as_deref() == Some(id);
            let toggle = setting.id.clone();
            let icon = match *id {
                "model" => "󰧑",
                "effort" => "󰓅",
                _ => "󰕥",
            };
            Some(
                ui::icon_chip(SharedString::from(format!("setting-{id}")), icon, label, open)
                    .when(!open, |c| c.bg(white(0x08)))
                    .hover(|c| c.bg(white(0x12)).text_color(rgb(TEXT)))
                    .on_click(cx.listener(move |d, _, _, cx| d.toggle_menu(toggle.clone(), cx))),
            )
        });
        // The folder Claude works in; chosen before the first message.
        let folder = chat.cwd.as_ref().map_or("~".to_string(), |p| {
            let home = std::env::var("HOME").unwrap_or_default();
            p.display().to_string().replacen(&home, "~", 1)
        });
        let id = chat.id;
        let fresh = chat.messages.is_empty();
        let folder = ui::icon_chip("setting-folder", "󰉋", folder, false)
            .bg(white(0x08))
            .when(fresh, |c| {
                c.hover(|c| c.bg(white(0x12)).text_color(rgb(TEXT)))
                    .on_click(cx.listener(move |d, _, _, cx| d.pick_folder(id, cx)))
            })
            .when(!fresh, |c| c.cursor_default());
        Some(std::iter::once(folder).chain(chips).collect())
    }

    /// Scrolls the conversation `by` pixels, down for positive.
    fn scroll_by(&mut self, by: f32, cx: &mut Context<Self>) {
        let scroll = &self.active_chat().scroll;
        let max = f32::from(scroll.max_offset().height);
        let y = (f32::from(scroll.offset().y) - by).clamp(-max, 0.);
        scroll.set_offset(gpui::point(scroll.offset().x, px(y)));
        cx.notify();
    }

    fn selected_text(&self) -> Option<String> {
        let s = self.selection.as_ref()?;
        s.text.get(s.range()).filter(|t| !t.is_empty()).map(String::from)
    }

    fn copy_selection(&mut self, cx: &mut Context<Self>) {
        if let Some(text) = self.selected_text() {
            cx.write_to_clipboard(ClipboardItem::new_string(text));
        }
        self.context = None;
        cx.notify();
    }

    /// Copies a whole message, and says so under it for a moment.
    fn copy_message(&mut self, index: usize, cx: &mut Context<Self>) {
        let Some(m) = self.active_chat().messages.get(index) else { return };
        cx.write_to_clipboard(ClipboardItem::new_string(copy_text(m)));
        self.copied = Some(index);
        self.context = None;
        cx.notify();
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_millis(1500)).await;
            this.update(cx, |d, cx| {
                if d.copied == Some(index) {
                    d.copied = None;
                    cx.notify();
                }
            })
            .ok();
        })
        .detach();
    }

    /// A right-click menu, over a backdrop that closes it.
    fn context_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let (position, target) = self.context?;
        // Every item closes the menu, then does its thing.
        let mut item = |label: &str, hint: &'static str, f: Rc<dyn Fn(&mut Self, &mut Context<Self>)>| {
            let run = Self::on(cx, move |d, cx| {
                d.context = None;
                f(d, cx);
                cx.notify();
            });
            (SharedString::from(label.to_string()), hint, run)
        };
        let mut items: Vec<(SharedString, &'static str, ui::OnClick)> = Vec::new();
        match target {
            MenuFor::Message(index) => {
                if self.selected_text().is_some() {
                    items.push(item("Copy", "Ctrl+C", Rc::new(|d, cx| d.copy_selection(cx))));
                }
                items.push(item("Copy message", "", Rc::new(move |d, cx| d.copy_message(index, cx))));
                if matches!(self.active_chat().messages.get(index), Some(Message::User { .. })) {
                    items.push(item("Retry", "", Rc::new(move |d, cx| d.redo(index, false, cx))));
                    items.push(item("Edit", "", Rc::new(move |d, cx| d.redo(index, true, cx))));
                }
                items.push(item("Search in chat", "Ctrl+F", Rc::new(|d, cx| d.start_search(cx))));
            }
            MenuFor::Tab(id) => {
                let Some(chat) = self.chat(id) else { return None };
                items.push(item("Rename", "Ctrl+R", Rc::new(move |d, cx| d.start_rename(id, cx))));
                items.push(item("Fork", "", Rc::new(move |d, cx| d.fork(id, cx))));
                items.push(item(if chat.pinned { "Unpin" } else { "Pin" }, "", Rc::new(move |d, cx| d.toggle_pin(id, cx))));
                items.push(item("Export as markdown…", "", Rc::new(move |d, cx| d.export(id, cx))));
                if self.tab_order().len() > 1 && !chat.pinned {
                    items.push(item("Close", "Ctrl+W", Rc::new(move |d, cx| d.close(id, cx))));
                }
            }
        }
        let close = |d: &mut Self, _: &gpui::MouseDownEvent, _: &mut Window, cx: &mut Context<Self>| {
            d.context = None;
            cx.notify();
        };
        Some(
            div()
                .absolute()
                .top_0()
                .left_0()
                .size_full()
                .occlude()
                .on_mouse_down(gpui::MouseButton::Left, cx.listener(close))
                .on_mouse_down(gpui::MouseButton::Right, cx.listener(close))
                .child(gpui::deferred(gpui::anchored().position(position).child(ui::context_menu(items))))
                .into_any_element(),
        )
    }

    /// Ctrl+F's field, over the conversation.
    fn search_bar(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let search = self.search.as_ref()?;
        let count = match (search.prompt.text.trim().is_empty(), search.matches.len()) {
            (true, _) => String::new(),
            (false, 0) => "No matches".into(),
            (false, n) => format!("{} of {n}", search.current + 1),
        };
        let step = |id: &'static str, glyph: &'static str, by: isize| {
            ui::icon_button(id, glyph).size(px(22.)).on_click(cx.listener(move |d, _, _, cx| d.search_step(by, cx)))
        };
        Some(
            div()
                .flex()
                .items_center()
                .gap_2()
                .mx_3()
                .mt_2()
                .pl_3()
                .pr_1()
                .py_1()
                .rounded_xl()
                .bg(white(0x0a))
                .border_1()
                .border_color(iris(0x55))
                .child(div().font_family(MONO).text_color(rgb(MUTED)).child("󰍉"))
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .font_family(MONO)
                        .text_sm()
                        .child(text_field(&search.prompt).placeholder("Search this chat")),
                )
                .child(div().flex_none().text_xs().text_color(rgb(MUTED)).child(count))
                .child(step("search-older", "󰅃", -1))
                .child(step("search-newer", "󰅀", 1))
                .child(ui::icon_button("search-close", "󰅖").size(px(22.)).on_click(cx.listener(|d, _, _, cx| d.finish_search(cx))))
                .into_any_element(),
        )
    }

    /// How full the context is, the tokens used, and the plan's limits, in
    /// a quiet line under the composer.
    fn usage_line(&self) -> Option<AnyElement> {
        let m = &self.active_chat().meta;
        if m.context_size == 0 {
            return None;
        }
        let fraction = m.context as f32 / m.context_size as f32;
        let dot = || div().text_color(white(0x24)).child("·");
        let stat = |icon: &'static str, value: String| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .gap_1()
                .child(div().font_family(MONO).text_color(rgb(MUTED)).child(icon))
                .child(div().text_color(rgb(SUBTLE)).child(value))
        };
        let context = div()
            .flex()
            .flex_none()
            .items_center()
            .gap_1p5()
            .child(ui::meter(fraction, format!("{:.0}%", fraction * 100.)))
            .child(div().text_color(rgb(MUTED)).child(format!("of {}", tokens(m.context_size))));
        let limits = m.limits.map(|l| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .gap_2()
                .child(ui::meter(l.five_hour as f32, format!("5h {:.0}%", l.five_hour * 100.)))
                .child(ui::meter(l.seven_day as f32, format!("7d {:.0}%", l.seven_day * 100.)))
        });
        Some(
            div()
                .flex()
                .flex_wrap()
                .items_center()
                .justify_between()
                .gap_x_3()
                .gap_y_1()
                .px_5()
                .pb_2()
                .text_xs()
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap_2()
                        .child(context)
                        .child(dot())
                        .child(stat("󰁝", tokens(m.input)))
                        .child(stat("󰁅", tokens(m.output))),
                )
                .children(limits)
                .into_any_element(),
        )
    }

    /// What runs besides the conversation, as Claude Code's status line
    /// shows it: the mode when it is not the default, shells and subagents
    /// at work, and the MCP servers.
    fn activity_line(&self) -> Option<AnyElement> {
        let chat = self.active_chat();
        let running = |status: &str| matches!(status, "pending" | "in_progress");
        let parents: HashSet<&str> = chat
            .messages
            .iter()
            .filter_map(|m| match m {
                Message::Tool { parent: Some(p), .. } => Some(p.as_str()),
                _ => None,
            })
            .collect();
        let mut subagents = Vec::new();
        let mut shells = 0;
        for m in &chat.messages {
            if let Message::Tool { id, title, kind, status, parent: None, .. } = m
                && running(status)
            {
                if kind == "think" || parents.contains(id.as_str()) {
                    subagents.push(title.to_string());
                } else if kind == "execute" {
                    shells += 1;
                }
            }
        }
        let mode = chat
            .settings
            .iter()
            .find(|s| s.id == "mode" && s.current != "default")
            .and_then(|s| s.options.iter().find(|(v, _)| *v == s.current).map(|(_, name)| name.clone()));
        let item = |icon: &'static str, color: u32, text: String| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .gap_1p5()
                .child(div().font_family(MONO).text_color(rgb(color)).child(icon))
                .child(div().text_color(rgb(SUBTLE)).child(text))
        };
        let mut items: Vec<gpui::Div> = Vec::new();
        if let Some(mode) = mode {
            items.push(item("󰕥", GOLD, format!("{mode} mode on")));
        }
        if shells > 0 {
            items.push(item("󰆍", GOLD, count(shells, "shell")));
        }
        if !subagents.is_empty() {
            items.push(item("󰚩", IRIS, format!("{}: {}", count(subagents.len(), "subagent"), subagents.join(", "))));
        }
        if !self.mcp.is_empty() {
            let connected: Vec<&str> =
                self.mcp.iter().filter(|(_, s)| s.contains("Connected")).map(|(n, _)| mcp_name(n)).collect();
            items.push(item("󰒍", FOAM, connected.join(", ")));
            for (name, status) in self.mcp.iter().filter(|(_, s)| !s.contains("Connected")) {
                let status = if status.contains("auth") { "sign in with /mcp in a terminal" } else { status.as_str() };
                items.push(item("󰒍", GOLD, format!("{}: {status}", mcp_name(name))));
            }
        }
        (!items.is_empty()).then(|| {
            div()
                .flex()
                .flex_wrap()
                .items_center()
                .gap_x_3()
                .gap_y_1()
                .px_5()
                .pb_2()
                .text_xs()
                .children(items)
                .into_any_element()
        })
    }

    /// The open setting's choices, above the composer.
    /// The completions for "/" or "@": a click, or Tab, writes one in.
    fn completion_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let completion = self.completion().filter(|_| self.menu.is_none())?;
        let picked = self.pick.min(completion.items.len() - 1);
        let items = completion
            .items
            .into_iter()
            .enumerate()
            .map(|(i, (label, _))| (SharedString::from(label), i == picked, Self::on(cx, move |d, cx| d.complete(i, cx))))
            .collect();
        Some(ui::menu(completion.title, items).into_any_element())
    }

    /// Question `index` of the chat on screen, with its options to pick.
    fn question(&self, index: usize, message: &Message, cx: &mut Context<Self>) -> AnyElement {
        let Message::Question { form, picked, answer, request } = message else { return div().into_any_element() };
        let id = self.active;
        let fields = form
            .fields
            .iter()
            .enumerate()
            .map(|(f, field)| {
                let picks = picked.get(f);
                let options = field
                    .options
                    .iter()
                    .map(|(value, about)| {
                        let on = picks.is_some_and(|p| p.contains(value));
                        let value_ = value.clone();
                        let pick = Self::on(cx, move |d, cx| {
                            if let Some(chat) = d.chat_mut(id) {
                                chat.pick(index, f, value_.clone());
                            }
                            cx.notify();
                        });
                        (SharedString::from(value.clone()), SharedString::from(about.clone()), on, pick)
                    })
                    .collect();
                // A single question's text is the card's message.
                let text = if form.fields.len() <= 2 { String::new() } else { field.description.clone() };
                ui::QuestionField { title: field.title.clone().into(), text: text.into(), options, multi: field.multi }
            })
            // The free-text field after a select one is its "Other": the prompt.
            .filter(|f| !f.options.is_empty() || form.fields.iter().all(|x| x.options.is_empty()))
            .collect();
        ui::QuestionCard::new(form.message.clone(), fields)
            .answered(answer.clone().map(SharedString::from))
            .when(request.is_some(), |card| {
                card.on_answer(
                    Self::on(cx, move |d, cx| d.reply_question(index, true, cx)),
                    Self::on(cx, move |d, cx| d.reply_question(index, false, cx)),
                )
            })
            .into_any_element()
    }

    fn settings_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let open = self.menu.as_ref()?;
        let setting = self.active_chat().settings.iter().find(|s| &s.id == open)?;
        let items = setting
            .options
            .iter()
            .map(|(value, name)| {
                let (id, value) = (setting.id.clone(), value.clone());
                let current = value == setting.current;
                (SharedString::from(name.clone()), current, Self::on(cx, move |d, cx| d.set(id.clone(), value.clone(), cx)))
            })
            .collect();
        Some(ui::menu(setting.name.clone(), items).into_any_element())
    }
}

/// Starts the prompt's Neovim, with its events going to the drawer.
fn start_nvim(cx: &mut Context<Drawer>) -> (Nvim, Task<()>) {
    let (nvim, events) = Nvim::spawn().expect("drawer: cannot start nvim");
    let task = cx.spawn(async move |this, cx| {
        while let Ok(event) = events.recv().await {
            if this.update(cx, |d, cx| d.on_nvim(event, cx)).is_err() {
                break;
            }
        }
    });
    (nvim, task)
}

/// The prompt's text, caret and selection as a text field.
fn text_field(prompt: &Prompt) -> ui::TextField {
    let caret = if prompt.inserting() { ui::Caret::Bar } else { ui::Caret::Block };
    ui::TextField::new(prompt.text.clone(), prompt.cursor, caret)
        .selection(prompt.selection.clone())
        .color(mode_color(&prompt.mode))
}

/// How often the MCP servers' state is checked again.
const MCP_CHECK: Duration = Duration::from_secs(300);

/// `claude mcp list`'s servers: "name: target - ✔ Connected" lines.
fn mcp_servers(listing: &str) -> Vec<(String, String)> {
    listing
        .lines()
        .filter_map(|line| {
            let (server, status) = line.rsplit_once(" - ")?;
            let (name, _) = server.split_once(": ")?;
            let status = status.trim_start_matches(|c: char| !c.is_alphanumeric()).to_string();
            Some((name.to_string(), status))
        })
        .collect()
}

/// A server's name as the footer shows it: "claude.ai Gmail" is "Gmail",
/// "plugin:figma:figma" is "figma".
fn mcp_name(name: &str) -> &str {
    let name = name.strip_prefix("claude.ai ").unwrap_or(name);
    name.rsplit(':').next().unwrap_or(name)
}

/// How many completions the menu over the composer lists.
const COMPLETIONS: usize = 8;
/// The most files listed for "@".
const MAX_FILES: usize = 50_000;

/// The files under `folder` for "@": git's list (tracked and untracked, not
/// ignored) in a repository, else a walk that skips hidden folders.
fn files_in(folder: &std::path::Path) -> Vec<String> {
    let git = std::process::Command::new("git")
        .args(["ls-files", "--cached", "--others", "--exclude-standard"])
        .current_dir(folder)
        .stderr(std::process::Stdio::null())
        .output();
    if let Ok(out) = git
        && out.status.success()
    {
        return String::from_utf8_lossy(&out.stdout).lines().take(MAX_FILES).map(String::from).collect();
    }
    let mut files = Vec::new();
    let mut dirs = vec![folder.to_path_buf()];
    while let Some(dir) = dirs.pop() {
        let Ok(entries) = std::fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            let path = entry.path();
            if entry.file_name().to_string_lossy().starts_with('.') {
                continue;
            }
            if entry.file_type().is_ok_and(|t| t.is_dir()) {
                dirs.push(path);
            } else if let Ok(relative) = path.strip_prefix(folder) {
                files.push(relative.display().to_string());
                if files.len() >= MAX_FILES {
                    return files;
                }
            }
        }
    }
    files
}

/// Where the bar reads the drawer's counts.
fn status_file() -> PathBuf {
    let dir = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into());
    PathBuf::from(dir).join("drawer-status.json")
}

/// A desktop notification; clicking it shows the chat that wants the user.
fn notify(title: &str, body: &str, urgent: bool) {
    let body: String = body.chars().take(200).collect();
    let mut command = std::process::Command::new("notify-send");
    command.args(["--app-name=Drawer", "--icon=dialog-question", "--action=default=Open", "--wait"]);
    command.arg(format!("--urgency={}", if urgent { "critical" } else { "normal" }));
    command.args([title, body.as_str()]);
    std::thread::spawn(move || {
        // shortcut: the click shows whichever chat most wants the user, not
        // necessarily this one; pass the chat's id if that ever matters.
        if let Ok(out) = command.output()
            && String::from_utf8_lossy(&out.stdout).trim() == "default"
        {
            crate::instance::send(crate::instance::Request::Attend);
        }
    });
}

/// A tool's kind, as an icon.
fn tool_glyph(kind: &str) -> &'static str {
    match kind {
        "execute" => "󰆍",
        "edit" | "delete" | "move" => "󰏫",
        "read" => "󰈙",
        "search" => "󰍉",
        "fetch" => "󰖟",
        "think" => "󰋗",
        _ => "󰒓",
    }
}

/// "claude-opus-5-5" as "Opus 5.5".
fn model_name(model: &str) -> String {
    let parts: Vec<&str> = model.trim_start_matches("claude-").split('-').collect();
    let (version, name): (Vec<&str>, Vec<&str>) = parts.iter().partition(|p| p.chars().all(|c| c.is_ascii_digit()));
    let mut name = name.join(" ");
    if let Some(first) = name.get(..1) {
        name = first.to_uppercase() + &name[1..];
    }
    if version.is_empty() { name } else { format!("{name} {}", version.join(".")) }
}

/// A token count, short: 950, 12.3k, 1M.
fn tokens(n: u64) -> String {
    match n {
        n if n >= 1_000_000 => format!("{}M", trim(n as f64 / 1e6)),
        n if n >= 1_000 => format!("{}k", trim(n as f64 / 1e3)),
        n => n.to_string(),
    }
}

/// One decimal, dropped when it is zero or the number is large.
fn trim(x: f64) -> String {
    if x >= 100. || (x.fract() * 10.).round() == 0. || (x.fract() * 10.).round() == 10. {
        format!("{}", x.round())
    } else {
        format!("{x:.1}")
    }
}

/// Neovim's mode as a color, for the caret and the composer's border:
/// iris inserting, gold selecting, love replacing, foam otherwise (normal).
fn mode_color(mode: &str) -> u32 {
    match mode.chars().next() {
        None | Some('i') => IRIS,
        Some('v' | 'V' | '\u{16}') => GOLD,
        Some('R') => LOVE,
        _ => FOAM,
    }
}

/// A message as drawn: the agent's as markdown (`rich`), the user's as
/// typed (`plain`).
/// What a message is drawn with, beyond the message itself.
struct MessageView<'a> {
    /// A tool's permission choices: label, primary, handler.
    choices: Vec<(String, bool, ui::OnClick)>,
    rich: &'a dyn Fn(&SharedString) -> AnyElement,
    plain: &'a dyn Fn(&SharedString) -> AnyElement,
    /// Selectable text as block `n` of the message.
    select: &'a dyn Fn(usize, &SharedString) -> AnyElement,
    /// A tool card or thought shown whole, and what toggles it.
    expanded: bool,
    toggle: ui::OnClick,
    /// A subagent's tool calls, for its Task card.
    steps: Vec<(&'static str, SharedString, bool)>,
    /// A diff's colours, line by line.
    colors: &'a dyn Fn(&agent::Diff, &[String]) -> Rc<Vec<Vec<(std::ops::Range<usize>, u32)>>>,
    /// Whether a sound is playing, and what plays or stops it.
    play: &'a dyn Fn(&std::path::Path) -> (bool, ui::OnClick),
}

fn message(index: usize, message: &Message, view: MessageView) -> AnyElement {
    let MessageView { choices, rich, plain, select, expanded, toggle, steps, colors, play } = view;
    match message {
        Message::User { text, files, .. } => {
            let files = files
                .iter()
                .enumerate()
                .map(|(i, f)| attachment(("sent", index * 1000 + i), f, px(120.), None, play(f)))
                .collect();
            ui::user_bubble((!text.is_empty()).then(|| plain(text)), files).into_any_element()
        }
        Message::Agent(text) => ui::agent_text(rich(text)).into_any_element(),
        Message::Tool { title, kind, input, output, status, diff, plan, .. } => {
            let diff = diff.as_ref().map_or_else(Vec::new, |diff| {
                let lines: Vec<(ui::Change, String)> = chat::diff_lines(diff)
                    .into_iter()
                    .map(|line| match line {
                        chat::DiffLine::Removed(l) => (ui::Change::Removed, l),
                        chat::DiffLine::Added(l) => (ui::Change::Added, l),
                        chat::DiffLine::Same(l) => (ui::Change::Same, l),
                    })
                    .collect();
                let text: Vec<String> = lines.iter().map(|(_, l)| l.clone()).collect();
                let colors = colors(diff, &text);
                lines.into_iter().zip(colors.iter()).map(|((change, line), c)| (change, line.into(), c.clone())).collect()
            });
            let title = if title.is_empty() { SharedString::from(kind.clone()) } else { title.clone() };
            let waiting = !choices.is_empty();
            // A plan shows as itself, not as its tool's input.
            let input = if plan.is_some() { SharedString::default() } else { input.clone() };
            let input_view = (waiting && !input.is_empty()).then(|| select(1, &input));
            let output_view = (expanded && !waiting && !output.is_empty()).then(|| select(2, output));
            let card = ui::ToolCard::new(tool_glyph(kind), title, input)
                .views(input_view, output_view)
                .when_some(plan.as_ref(), |card, plan| card.body(rich(&plan.clone().into())))
                .output(output.clone(), status == "failed")
                .running(matches!(status.as_str(), "pending" | "in_progress"))
                .diff(diff)
                .steps(steps)
                .expanded(expanded, toggle);
            choices.into_iter().fold(card, |card, (label, primary, handler)| card.choice(label, primary, handler)).into_any_element()
        }
        Message::Thought(text) => ui::thought(text.clone(), expanded, toggle).into_any_element(),
        // Drawn by Drawer::question, which can answer it.
        Message::Question { .. } => div().into_any_element(),
        Message::Plan(entries) => ui::plan(entries).into_any_element(),
        Message::Error(text) => ui::error_text(text.clone()).into_any_element(),
    }
}

/// Colours over lines joined by newlines, cut into each line's own.
fn split_colors(colors: &[(std::ops::Range<usize>, u32)], lines: &[String]) -> Vec<Vec<(std::ops::Range<usize>, u32)>> {
    let mut start = 0;
    lines
        .iter()
        .map(|line| {
            let end = start + line.len();
            let own = colors
                .iter()
                .filter(|(r, _)| r.start < end && r.end > start)
                .map(|(r, c)| (r.start.max(start) - start..r.end.min(end) - start, *c))
                .filter(|(r, _)| !r.is_empty())
                .collect();
            start = end + 1;
            own
        })
        .collect()
}

/// A file going with a message: a thumbnail `size` across for an image,
/// a chip with its name for anything else.
fn attachment(
    id: impl Into<gpui::ElementId>,
    path: &std::path::Path,
    size: gpui::Pixels,
    on_remove: Option<ui::OnClick>,
    (playing, on_play): (bool, ui::OnClick),
) -> AnyElement {
    if chat::is_audio(path) {
        ui::audio_chip(id, chat::file_name(path), playing, on_play, on_remove).into_any_element()
    } else if chat::is_image(path) {
        ui::thumbnail(id, path.to_path_buf(), size, on_remove).into_any_element()
    } else {
        ui::file_chip(id, chat::file_name(path), on_remove).into_any_element()
    }
}

/// What a message's copy button copies.
fn copy_text(message: &Message) -> String {
    match message {
        Message::User { text, files, .. } => {
            let files = files.iter().map(|f| f.display().to_string());
            std::iter::once(text.to_string()).filter(|t| !t.is_empty()).chain(files).collect::<Vec<_>>().join("\n")
        }
        Message::Agent(text) | Message::Thought(text) => text.to_string(),
        Message::Question { form, answer, .. } => {
            format!("{}{}", form.message, answer.as_ref().map(|a| format!("\n{a}")).unwrap_or_default())
        }
        Message::Plan(entries) => entries.iter().map(|e| format!("- {}", e.content)).collect::<Vec<_>>().join("\n"),
        Message::Tool { input, output, .. } => format!("{input}\n{output}"),
        Message::Error(text) => text.to_string(),
    }
}

/// "1 message", "3 messages".
fn count(n: usize, noun: &str) -> String {
    format!("{n} {noun}{}", if n == 1 { "" } else { "s" })
}

/// How long ago, roughly: "just now", "5m ago", "3h ago", "2d ago".
fn ago(when: SystemTime) -> String {
    match when.elapsed().map_or(0, |d| d.as_secs()) {
        s if s < 60 => "just now".into(),
        s if s < 3600 => format!("{}m ago", s / 60),
        s if s < 86400 => format!("{}h ago", s / 3600),
        s => format!("{}d ago", s / 86400),
    }
}

impl Render for Drawer {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        // Anything that re-renders may have changed what is saved.
        self.changed_at.get_or_insert_with(Instant::now);
        window.set_rem_size(px(self.text_size));
        let body = match self.view {
            View::Chat => div()
                .flex_1()
                .flex()
                .flex_col()
                .overflow_hidden()
                .children(self.search_bar(cx))
                .child(self.conversation(cx))
                .children(self.settings_menu(cx))
                .children(self.completion_menu(cx))
                .child(self.composer(cx))
                .children(self.usage_line())
                .children(self.activity_line()),
            View::History => div().flex_1().flex().flex_col().overflow_hidden().child(self.history(cx)),
        };
        let panel = div()
            .absolute()
            .top_0()
            .size_full()
            .flex()
            .flex_col()
            .bg(glass())
            .border_l_1()
            .border_color(white(0x14))
            .font_family(FONT)
            .text_color(rgb(TEXT))
            .child(self.tab_bar(cx))
            .child(body)
            .child(ui::ResizeHandle::new(cx.listener(
                |this, event: &DragMoveEvent<ui::Resizing>, window, cx| {
                    // The left edge follows the pointer; the right edge stays put.
                    let width = f32::from(window.viewport_size().width - event.event.position.x);
                    this.resize(width as i32, cx);
                },
            )));

        // The window covers the drawer's whole strip from the start, with a
        // transparent background, and the panel slides across it.
        div()
            .size_full()
            .relative()
            .overflow_hidden()
            .track_focus(&self.focus)
            .on_key_down(cx.listener(|this, event: &KeyDownEvent, _, cx| this.on_key(event, cx)))
            // Files dropped anywhere on it go with the next message.
            .on_drop(cx.listener(|d, paths: &gpui::ExternalPaths, _, cx| {
                let id = d.active;
                if let Some(chat) = d.chat_mut(id) {
                    chat.files.extend(paths.paths().iter().cloned());
                }
                cx.notify();
            }))
            .child(ui::slide_in_from_right(("slide-in", self.shown), panel))
            .children(self.context_menu(cx))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_and_ages_read_naturally() {
        assert_eq!(count(1, "message"), "1 message");
        assert_eq!(count(3, "message"), "3 messages");
        assert_eq!(ago(SystemTime::now()), "just now");
        let two_hours = SystemTime::now() - Duration::from_secs(7300);
        assert_eq!(ago(two_hours), "2h ago");
    }

    #[test]
    fn models_and_tokens_read_short() {
        assert_eq!(model_name("claude-opus-5-5"), "Opus 5.5");
        assert_eq!(model_name("claude-haiku-5-5"), "Haiku 5.5");
        assert_eq!(tokens(950), "950");
        assert_eq!(tokens(33_700), "33.7k");
        assert_eq!(tokens(1_000_000), "1M");
        assert_eq!(tokens(200_000), "200k");
    }

    #[test]
    fn diff_colors_are_cut_per_line() {
        let lines = vec!["let a".to_string(), "".to_string(), "fn b".to_string()];
        // "let a\n\nfn b": "let" 0..3, "a" 4..5, "fn" 7..9, and one span across the gap.
        let colors = vec![(0..3, 1), (4..8, 2), (7..9, 3)];
        let split = split_colors(&colors, &lines);
        assert_eq!(split, vec![vec![(0..3, 1), (4..5, 2)], vec![], vec![(0..1, 2), (0..2, 3)]]);
    }

    #[test]
    fn mcp_servers_are_read_from_claude() {
        let listing = "Checking MCP server health…\n\nclaude.ai Gmail: https://g/mcp - ✔ Connected\nplugin:figma:figma: https://f/mcp (HTTP) - ! Needs authentication\nchrome-devtools: npx -y chrome-devtools-mcp@latest - ✗ Failed to connect\n";
        let servers = mcp_servers(listing);
        assert_eq!(
            servers,
            [
                ("claude.ai Gmail".to_string(), "Connected".to_string()),
                ("plugin:figma:figma".into(), "Needs authentication".into()),
                ("chrome-devtools".into(), "Failed to connect".into()),
            ]
        );
        assert_eq!(servers.iter().map(|(n, _)| mcp_name(n)).collect::<Vec<_>>(), ["Gmail", "figma", "chrome-devtools"]);
    }

    #[test]
    fn modes_have_colors() {
        assert_eq!(mode_color(""), IRIS);
        assert_eq!(mode_color("i"), IRIS);
        assert_eq!(mode_color("no"), FOAM);
        assert_eq!(mode_color("\u{16}"), GOLD);
    }
}
