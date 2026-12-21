//! The drawer view: tabs of open chats, the open chat or the history of all
//! of them, and the composer. The one place app state meets the ui
//! components, which only take plain values. Its `impl Drawer` is spread
//! over the files below, by concern.

mod action;
mod answers;
pub mod api;
mod chats;
mod composer;
mod conversation;
mod files;
mod finder;
pub use finder::{FinderSettings, Source};
mod folders;
mod footer;
mod format;
mod history;
mod keys;
mod layout;
mod linear;
mod memo;
mod notice;
mod prefs;
mod menus;
mod panes;
mod prompt;
mod query;
mod quest;
mod scheduled;
mod schedules;
mod schedules_chart;
mod search;
mod session;
mod tab_bar;
pub use tab_bar::TabSide;
pub use layout::Tab;
pub use notice::{BannerPosition, Notification};
mod todo;
mod usage;
mod voice;
mod widgets;
mod window;

use std::{
    cell::RefCell,
    collections::{BTreeMap, HashMap, HashSet},
    path::PathBuf,
    rc::Rc,
    time::{Duration, Instant},
};

use gpui::{
    App, Context, DragMoveEvent, FocusHandle, KeyDownEvent, ScrollHandle, SharedString, Subscription, Task, WeakEntity,
    Window, div, prelude::*, px, rgb,
};
use ui::{Tip, markdown, theme::*};

use crate::{
    agent,
    chat::{self, Chat, Message, Prompt},
    i3::{self, Rect},
    nvim::{Editing, Nvim},
    store,
};
use composer::{mode_color, text_field};
use files::attachment;
use format::{age, ago, count, model_name, tilde, tokens};
use memo::Memo;
use prompt::start_nvim;

use action::{Action, Side};
use panes::Direction;
pub use action::{Reply, Request, respond};
pub use query::Query;
pub use session::default_skills;

/// The width it opens at and the widths it can be dragged between, as
/// percentages of the workspace.
const MIN_PERCENT: f32 = 25.;
const MAX_PERCENT: f32 = 100.;
/// The quick-size buttons.
const PRESETS: [i32; 5] = [25, 33, 50, 75, 100];
/// The background's opacity, in percent: its range, and the start (the glass look).
const OPACITIES: std::ops::RangeInclusive<f32> = 25.0..=95.0;
pub fn default_opacity() -> f32 {
    85.
}
pub fn default_transparent() -> bool {
    true
}
/// The todo sidebar's width in px: where it starts, and how far its edge drags.
const TODO_WIDTH: f32 = 240.;
const TODO_WIDTHS: std::ops::RangeInclusive<f32> = 180.0..=480.0;
/// The key that starts a reference to another chat, unless set otherwise;
/// and those it may be: not one with a meaning of its own (/, @, !).
const AGENT_KEY: char = '>';
pub const AGENT_KEYS: [char; 6] = ['>', '#', '%', '&', '^', '+'];
/// The todo steps' statuses, as the filter names them.
pub const TODO_STATUSES: [&str; 3] = ["pending", "in_progress", "completed"];
/// What Ctrl+Shift+Left and Ctrl+Shift+Right change the width by.
const STEP_PERCENT: f32 = 5.;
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
/// The buffer the todo list is edited in.
const TODO: &str = "todo";
/// The finder's query (Ctrl+P).
const FIND: &str = "find";
/// How tall the prompt is; longer text scrolls inside it.
const PROMPT_HEIGHT: f32 = 6.;

/// The width it opens at until it is resized, which is remembered.
const OPEN_PERCENT: f32 = 50.;

/// Where the drawer opens on `area`.
pub fn opening_rect(area: Rect) -> Rect {
    area.right_strip(percent_of(area, OPEN_PERCENT))
}

/// Rounded, so a width in px survives the trip through a percentage.
fn percent_of(area: Rect, percent: f32) -> i32 {
    ui::edge::percent_of(area, percent)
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

/// What the one-line field (the `RENAME` buffer) edits, besides titles and tags.
#[derive(Clone, Debug, PartialEq)]
enum Field {
    /// A folder's name, by its name before.
    Folder(String),
    /// When chat N's message is sent: a cron line, in the schedule card.
    Cron(usize),
    /// Chat N's answer card, row R's answer.
    Answer(usize, usize),
}

/// What a right-click menu is for.
#[derive(Clone, Copy)]
enum MenuFor {
    /// A message of the chat on screen, by index.
    Message(usize),
    /// A chat's entry, in the tab bar or in its tab's strip, by chat id.
    Tab(usize),
    /// A tab of several chats, by one of them.
    Group(usize),
    /// A page of a chat's menu: the tabs it can move to.
    MoveTo(usize),
    /// A step of the todo list of the chat on screen, by index.
    Todo(usize),
    /// An item of a widget: its chat, the widget's place there, the item's.
    Item(usize, usize, usize),
    /// A widget: its chat and its place there.
    Widget(usize, usize),
    /// Pages of a message's menu: the ready-made questions, and the chat's tags.
    Ask(usize),
    Tags(usize),
    /// A page of a tab's menu: closing the tabs around it.
    CloseTabs(usize),
    /// A page of a chat's menu: the folders it can go in.
    FileTo(usize),
    /// A folder of the chat list, by its place among them (`folders`).
    Folder(usize),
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
    /// The drawer's settings page (prefs.rs).
    Settings,
    /// What the agents have used (usage.rs).
    Usage,
    /// Every chat's plan and todo lists (widgets.rs).
    Todos,
    /// Scheduled chats and their runs (schedules.rs).
    Schedules,
    /// The closed chats, by folder and project (history.rs).
    History,
}

pub struct Drawer {
    /// Every chat, open in a tab or not: the history.
    chats: Vec<Chat>,
    /// The id of the chat on screen.
    active: usize,
    next_id: usize,
    view: View,
    settings_scroll: ScrollHandle,
    tab_scroll: ScrollHandle,
    /// The chat the tab strip last scrolled to.
    scrolled_to: Option<usize>,
    /// The chat whose title is being edited, and the edit; with `tagging`,
    /// the tags of that message of it instead, in the same one-line field.
    renaming: Option<(usize, Prompt)>,
    /// Means something only while `renaming` is set.
    tagging: Option<usize>,
    /// What is renamed is that chat's tab, not the chat. Likewise.
    naming_tab: bool,
    /// Ctrl+F: the search over the chat on screen.
    search: Option<Search>,
    /// Ctrl+P: the finder over everything (finder.rs), its query's Neovim
    /// mode, and its look from the settings file.
    finder: Option<finder::Finder>,
    find_mode: String,
    finder_settings: FinderSettings,
    /// Text selected with the mouse: a message of the chat on screen, and
    /// where the drag started and has got to, as byte offsets.
    selection: Option<Selection>,
    /// The message just copied, marked "Copied" for a moment.
    copied: Option<usize>,
    /// A short note over the composer, such as "Copied", gone after a moment.
    toast: Option<SharedString>,
    /// The footer's list that is open, if any.
    footer_menu: Option<FooterMenu>,
    /// The message picked with j and k, when the keys move between messages
    /// instead of in the prompt.
    focused: Option<usize>,
    /// "y" was pressed on a picked message: another copies it.
    yank: bool,
    /// The action being run came over the control socket, not from the user.
    from_api: bool,
    /// A right-click menu: where, and what it is for.
    context: Option<(gpui::Point<gpui::Pixels>, MenuFor)>,
    /// The files of each folder chats work in, for "@" mentions.
    file_lists: HashMap<PathBuf, Rc<Vec<String>>>,
    /// `!` commands started, to name their cards.
    shells: usize,
    /// Claude Code's MCP servers and how each is: (name, status).
    mcp: Vec<(String, String)>,
    /// Agent replies' markdown as last parsed, by the text.
    markdown: Memo<Vec<markdown::Block>>,
    /// The prompt's scroll, kept on its caret's line.
    prompt_scroll: ScrollHandle,
    nvim: Nvim,
    /// Chats with a Neovim buffer, made the first time each is shown.
    buffered: HashSet<usize>,
    /// Neovim was last in insert mode: switching chats keeps it there.
    inserting: bool,
    text_size: f32,
    /// The background's opacity, in percent, while `transparent`; off, it is opaque.
    opacity: f32,
    transparent: bool,
    /// Ctrl+Up's place in a chat's sent messages: the chat, how far back, the
    /// draft from before, and the text it put in the prompt (prompt.rs).
    recalled: Option<(usize, usize, String, String)>,
    /// The key that starts a reference to another chat in the prompt (">").
    agent_key: char,
    /// The filter chips' order, by message kind (dragged; conversation.rs).
    filter_order: Vec<String>,
    /// The skills loaded into each new chat's base prompt, by name.
    skills: Vec<String>,
    /// Each agent's models (value, name), as its last session listed them.
    models: BTreeMap<agent::Agent, Vec<(String, String)>>,
    /// Claude's plan limits as a turn last told them, and when (Unix seconds).
    claude_limits: Option<(u64, agent::Limits)>,
    /// The models left out of the model menu, by value.
    hidden_models: Vec<String>,
    /// Folders folded in the chat list, by name.
    folded_folders: Vec<String>,
    /// What the field in `renaming` names, when not a chat or its tab or tags.
    field: Option<Field>,
    /// A schedule is sending: a read-only chat takes it.
    scheduled_send: bool,
    /// The minute schedules were last looked at (Unix minutes).
    scheduled_at: u64,
    /// Due runs held for lack of tokens, by chat: how many tries, and when the last was.
    held: HashMap<usize, (u32, u64)>,
    /// When the running runs' processes were last sampled (Unix seconds).
    sampled_at: u64,
    /// Local time's offset from UTC (seconds), as of then.
    utc_offset: i64,
    /// What the agents have used, once the usage page has read it.
    usage: Option<crate::usage::Usage>,
    /// The tabs, each with its chats' split (layout.rs). The tab on screen is
    /// the active chat's.
    tabs: Vec<Tab>,
    /// The chat that was on screen in the tab before this one (Ctrl+B Tab).
    last: Option<usize>,
    /// Ctrl+B was pressed: the next key is a pane command.
    prefix: bool,
    /// The todo sidebar is on the left of the conversation, not the right.
    todo_left: bool,
    /// The todo sidebar is a strip showing only how far along it is.
    todo_collapsed: bool,
    /// The todo sidebar's width, in px, within `TODO_WIDTHS`.
    todo_width: f32,
    /// The prompt's height in px as dragged; 0 until it has been.
    prompt_height: f32,
    /// Hooks are running: what they change runs none.
    hooking: bool,
    /// The todo statuses shown (`TODO_STATUSES`); all of them when empty.
    todo_filter: Vec<String>,
    /// The todo list being edited: its chat, and the editor's text and caret.
    todo_edit: Option<(usize, Prompt)>,
    /// The edge the tab bar is on.
    tab_side: TabSide,
    /// Where notification banners show on the screen.
    banner_position: BannerPosition,
    /// The tab bar shows only each tab's mark.
    tabs_collapsed: bool,
    /// Diffs show side by side, not unified.
    diff_split: bool,
    /// The todos page is a board of status columns, not a list by chat.
    todos_board: bool,
    /// The widgets several chats show (`widget --shared true`): each kept once, here; a chat
    /// that uses one has a `shared` entry of that id among its widgets.
    shared_widgets: Vec<crate::widget::Widget>,
    /// The schedules page shows its runs as a graph, not a table.
    schedules_graph: bool,
    /// Every notification, oldest first (notice.rs), and the banners on screen.
    notifications: Vec<notice::Notification>,
    banners: Vec<gpui::AnyWindowHandle>,
    /// The full title of the tab under the pointer, and where the pointer came onto it.
    hovered_tab: Option<(String, gpui::Point<gpui::Pixels>)>,
    /// The image shown whole over the drawer.
    viewing: Option<PathBuf>,
    /// Ctrl+B x asked to close this chat's pane, or its tab: waiting on y or n.
    confirm_close: Option<usize>,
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
    /// Diffs' colours as last worked out, line by line, by the diff.
    diff_colors: Memo<Vec<Vec<(std::ops::Range<usize>, u32)>>>,
    /// The sound playing, and its player.
    playing: Rc<RefCell<Option<(PathBuf, std::process::Child)>>>,
    voice: voice::Voice,
    /// Claude Code's own sessions (a terminal's), listed in the history.
    stored: Vec<agent::StoredSession>,
    /// The completion picked in the menu over the composer.
    pick: usize,
    /// `wait` requests from the control socket, answered by `check_waiters`.
    waiters: Vec<query::Waiter>,
    /// The sidebars' scrolls and their lists', by name (widgets.rs).
    list_scrolls: RefCell<HashMap<String, ScrollHandle>>,
    /// When the "5m ago"s were last drawn afresh (widgets.rs).
    aged: Instant,
    /// Where those processes' events go, tagged with their chat and process.
    agent_events: smol::channel::Sender<(usize, u32, agent::Event)>,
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
            while let Ok((id, process, event)) = agent_rx.recv().await {
                if this.update(cx, |d, cx| d.on_agent(id, process, event, cx)).is_err() {
                    break;
                }
            }
        });
        let mut saved = store::load();
        let width = saved.as_ref().map_or(percent_of(area, OPEN_PERCENT), |s| (s.width * area.w as f32) as i32);
        let text_size = saved.as_ref().map_or(TEXT_SIZE, |s| s.text_size);
        let saved_opacity = saved.as_ref().map_or_else(default_opacity, |s| s.opacity);
        let transparent = saved.as_ref().is_none_or(|s| s.transparent);
        let filter_order = saved.as_ref().map(|s| s.filter_order.clone()).unwrap_or_default();
        let agent_key = saved.as_ref().and_then(|s| s.agent_key).unwrap_or(AGENT_KEY);
        let todo_width = saved.as_ref().and_then(|s| s.todo_width).unwrap_or(TODO_WIDTH).clamp(*TODO_WIDTHS.start(), *TODO_WIDTHS.end());
        let prompt_height = saved.as_ref().map_or(0., |s| s.prompt_height);
        let todo_filter = saved.as_ref().map(|s| s.todo_filter.clone()).unwrap_or_default();
        let skills = saved.as_ref().map_or_else(session::default_skills, |s| s.skills.clone());
        let (models, hidden_models) = saved.as_ref().map(|s| (s.models.clone(), s.hidden_models.clone())).unwrap_or_default();
        let folded_folders = saved.as_ref().map_or_else(Vec::new, |s| s.folded_folders.clone());
        let claude_limits = saved.as_ref().and_then(|s| s.claude_limits);
        let (todo_left, todo_collapsed) = saved.as_ref().map_or((false, false), |s| (s.todo_left, s.todo_collapsed));
        let tab_side = saved.as_ref().map(|s| s.tab_side).unwrap_or_default();
        let banner_position = saved.as_ref().map(|s| s.banner_position).unwrap_or_default();
        let tabs_collapsed = saved.as_ref().is_some_and(|s| s.tabs_collapsed);
        let (diff_split, todos_board) = saved.as_ref().map_or((false, false), |s| (s.diff_split, s.todos_board));
        let schedules_graph = saved.as_ref().is_some_and(|s| s.schedules_graph);
        let notifications = saved.as_ref().map(|s| s.notifications.clone()).unwrap_or_default();
        let saved_shared = saved.as_mut().map(|s| std::mem::take(&mut s.shared_widgets)).unwrap_or_default();
        let mut voice = voice::Voice::default();
        voice.off = saved.as_ref().map(|s| s.hooks_off.clone()).unwrap_or_default();
        voice.name = saved.as_ref().and_then(|s| crate::voice::VOICES.into_iter().find(|v| Some(*v) == s.voice.as_deref())).unwrap_or("alba");
        // Clips read aloud more than a week ago.
        std::thread::spawn(|| crate::voice::clean(&crate::voice::cache(), crate::voice::KEEP));
        let (mut chats, active, mut tabs, panes) =
            saved.map_or_else(Default::default, |s| (s.chats, s.active, s.tabs, s.panes));
        let active = layout::starting_chat(&mut chats, active);
        let mut shared_widgets = saved_shared;
        // Those no chat uses any more (their chats deleted).
        shared_widgets.retain(|w| !widgets::users(&chats, &w.id).is_empty());
        layout::from_rows(&mut tabs, &mut chats, &panes, active);
        layout::sync(&mut tabs, &mut chats);
        let mut drawer = Self {
            next_id: chats.iter().map(|c| c.id).max().unwrap_or(0) + 1,
            chats,
            active,
            view: View::Chat,
            settings_scroll: ScrollHandle::new(),
            tab_scroll: ScrollHandle::new(),
            scrolled_to: None,
            renaming: None,
            tagging: None,
            naming_tab: false,
            search: None,
            finder: None,
            find_mode: String::new(),
            finder_settings: FinderSettings::default(),
            selection: None,
            copied: None,
            toast: None,
            footer_menu: None,
            focused: None,
            yank: false,
            from_api: false,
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
            opacity: saved_opacity.clamp(*OPACITIES.start(), *OPACITIES.end()),
            transparent,
            filter_order,
            recalled: None,
            agent_key,
            skills,
            models,
            claude_limits,
            hidden_models,
            folded_folders,
            field: None,
            scheduled_send: false,
            scheduled_at: 0,
            held: HashMap::new(),
            sampled_at: 0,
            utc_offset: crate::schedule::offset(),
            usage: None,
            tabs,
            last: None,
            prefix: false,
            todo_left,
            todo_collapsed,
            todo_width,
            prompt_height,
            hooking: false,
            todo_filter,
            todo_edit: None,
            tab_side,
            banner_position,
            tabs_collapsed,
            diff_split,
            todos_board,
            shared_widgets,
            schedules_graph,
            notifications,
            banners: Vec::new(),
            confirm_close: None,
            viewing: None,
            hovered_tab: None,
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
            voice,
            stored: Vec::new(),
            pick: 0,
            waiters: Vec::new(),
            list_scrolls: Default::default(),
            aged: Instant::now(),
            agent_events,
            _moves: moves,
            _nvim_events: nvim_events,
            _agent_events: agent_task,
        };
        drawer.apply_settings(cx);
        drawer.show_buffer(active);
        drawer.ensure_session(active);
        drawer.reattach_hosts();
        drawer.watch_mcp(cx);
        drawer.redraw_at_hook_ends(cx);
        drawer
    }

    /// The settings file's values over the saved ones (settings.rs). A file
    /// that cannot be read changes nothing and says why in a toast.
    fn apply_settings(&mut self, cx: &mut Context<Self>) {
        let s = match crate::settings::load() {
            Ok(s) => s,
            Err(e) => {
                eprintln!("drawer: settings: {e}");
                return self.show_toast(&format!("Settings not applied: {e}"), cx);
            }
        };
        if let Some(percent) = s.width {
            self.width = percent_of(self.area, percent).clamp(percent_of(self.area, MIN_PERCENT), percent_of(self.area, MAX_PERCENT));
        }
        if let Some(size) = s.text_size {
            self.text_size = size.clamp(*TEXT_SIZES.start(), *TEXT_SIZES.end());
        }
        if let Some(opacity) = s.opacity {
            self.opacity = opacity.clamp(*OPACITIES.start(), *OPACITIES.end());
        }
        self.transparent = s.transparent.unwrap_or(self.transparent);
        self.tab_side = s.tab_side.unwrap_or(self.tab_side);
        self.banner_position = s.banner_position.unwrap_or(self.banner_position);
        self.tabs_collapsed = s.tabs_collapsed.unwrap_or(self.tabs_collapsed);
        self.diff_split = s.diff_split.unwrap_or(self.diff_split);
        self.todos_board = s.todos_board.unwrap_or(self.todos_board);
        self.todo_left = s.todo_left.unwrap_or(self.todo_left);
        self.todo_collapsed = s.todo_collapsed.unwrap_or(self.todo_collapsed);
        if let Some(key) = s.agent_key {
            match key.chars().next().filter(|c| key.chars().count() == 1 && AGENT_KEYS.contains(c)) {
                Some(c) => self.agent_key = c,
                None => self.show_toast(&format!("Settings: agent_key must be one of {AGENT_KEYS:?}"), cx),
            }
        }
        if let Some(width) = s.todo_width {
            self.todo_width = width.clamp(*TODO_WIDTHS.start(), *TODO_WIDTHS.end());
        }
        if let Some(skills) = s.skills {
            let known = session::skills();
            let (ok, unknown): (Vec<String>, Vec<String>) = skills.into_iter().partition(|name| known.iter().any(|k| &k.name == name));
            if !unknown.is_empty() {
                self.show_toast(&format!("Settings: no skill {}", unknown.join(", ")), cx);
            }
            self.skills = ok;
        }
        self.hidden_models = s.hidden_models.unwrap_or(std::mem::take(&mut self.hidden_models));
        self.filter_order = s.filter_order.unwrap_or(std::mem::take(&mut self.filter_order));
        self.finder_settings = s.finder.unwrap_or_default();
        self.voice.hooks = s.voice_hooks.unwrap_or_default();
        self.voice.language = s.language.unwrap_or_default();
    }

    pub fn focus(&self) -> &FocusHandle {
        &self.focus
    }

    /// A click handler calling `f` on the drawer.
    fn on(cx: &Context<Self>, f: impl Fn(&mut Self, &mut Context<Self>) + 'static) -> ui::OnClick {
        let this = cx.weak_entity();
        Rc::new(move |_, cx: &mut App| {
            this.update(cx, |d, cx| f(d, cx)).ok();
        })
    }

    /// A handler given a value by its component (an offset into text, a
    /// point, a tab's key), calling `f` on the drawer with it.
    fn on_value<A: 'static>(
        this: &WeakEntity<Self>,
        f: impl Fn(&mut Self, A, &mut Context<Self>) + 'static,
    ) -> Rc<dyn Fn(A, &mut Window, &mut App)> {
        let this = this.clone();
        Rc::new(move |value, _, cx: &mut App| {
            this.update(cx, |d, cx| f(d, value, cx)).ok();
        })
    }
}

/// The lists the footer opens.
#[derive(Clone, Copy, Debug, PartialEq, serde::Serialize, serde::Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum FooterMenu {
    Mcp,
    Notes,
    /// The skills there are, ticked if loaded into new chats' prompts.
    Skills,
}

impl Render for Drawer {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        // Anything that re-renders may have changed what is saved.
        self.changed_at.get_or_insert_with(Instant::now);
        window.set_rem_size(px(self.text_size));
        let body = match self.view {
            View::Chat => {
                // The focused pane: the chat on screen, with the prompt.
                // The todo sidebar runs beside all of it, prompt included.
                let main = div()
                    .flex_1()
                    .min_h_0()
                    .min_w_0()
                    .flex()
                    .flex_col()
                    .overflow_hidden()
                    .relative()
                    .child(self.breadcrumb_bar(cx))
                    .children(self.search_bar(cx))
                    .children(self.filter_bar(cx))
                    .child(self.conversation(self.active, cx))
                    .children(self.settings_menu(cx))
                    .children(self.completion_menu(cx))
                    .children(self.footer_menu(cx))
                    .children(self.voice_line(cx))
                    .map(|d| if self.active_chat().read_only { d.child(self.read_only_bar(cx)) } else { d.child(self.composer(cx)) })
                    .child(self.usage_line(cx))
                    .children(self.activity_line(cx))
                    .into_any_element();
                let focused = div().flex_1().min_h_0().flex().overflow_hidden().child(self.with_sidebar(self.active, main, cx)).into_any_element();
                let panes = self.panes_view(focused, cx);
                div().flex_1().min_h_0().min_w_0().flex().flex_col().overflow_hidden().children(self.chat_strip(cx)).child(panes)
            }
            View::Settings => div().flex_1().min_w_0().flex().flex_col().overflow_hidden().child(self.prefs(cx)),
            View::Usage => div().flex_1().min_w_0().flex().flex_col().overflow_hidden().child(self.usage_page(cx)).child(self.usage_line(cx)),
            View::Todos => div().flex_1().min_w_0().flex().flex_col().overflow_hidden().child(self.todos_page(cx)),
            View::Schedules => div().flex_1().min_w_0().flex().flex_col().overflow_hidden().child(self.schedules_page(cx)),
            View::History => div().flex_1().min_w_0().flex().flex_col().overflow_hidden().child(self.history_page(cx)),
        };
        // Once a frame, after every pane: each keeps what any pane drew.
        self.markdown.sweep();
        self.diff_colors.sweep();
        let panel = div()
            .absolute()
            .top_0()
            .size_full()
            .flex()
            .flex_col()
            .bg(gpui::rgba(BASE << 8 | if self.transparent { (self.opacity * 2.55).round() as u32 } else { 0xff }))
            .border_l_1()
            .border_color(ui::theme::hairline())
            .font_family(FONT)
            .text_color(rgb(TEXT))
            .map(|d| {
                let bar = self.tab_bar(cx).into_any_element();
                let body = body.into_any_element();
                match self.tab_side {
                    TabSide::Top => d.child(bar).child(body),
                    TabSide::Bottom => d.child(body).child(bar),
                    // Side by side, in a row of their own.
                    TabSide::Left | TabSide::Right => {
                        let (first, second) = if self.tab_side == TabSide::Left { (bar, body) } else { (body, bar) };
                        d.child(div().flex_1().min_h_0().flex().child(first).child(second))
                    }
                }
            })
            .children(self.finder_view(cx))
            .children(self.close_confirm(cx))
            .children(self.title_card(cx))
            .children(self.schedule_card(cx))
            .children(self.image_viewer(cx))
            .children(self.tab_popup())
            .children(self.toast.clone().map(|text| {
                div().absolute().bottom_32().w_full().flex().justify_center().child(ui::toast(text))
            }))
            .child(ui::ResizeHandle::new(cx.listener(
                |this, event: &DragMoveEvent<ui::Resizing>, window, cx| {
                    // The left edge follows the pointer; the right edge stays put.
                    let width = f32::from(window.viewport_size().width - event.event.position.x);
                    this.dispatch(Action::Resize { percent: width * 100. / this.area.w as f32 }, cx);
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
                d.dispatch(Action::Attach { chat: None, files: paths.paths().to_vec() }, cx)
            }))
            .child(ui::slide_in_from_right(("slide-in", self.shown), panel))
            .children(self.context_menu(cx))
    }
}
