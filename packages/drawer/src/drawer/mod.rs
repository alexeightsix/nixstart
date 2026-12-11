//! The drawer view: tabs of open chats, the open chat or the history of all
//! of them, and the composer. The one place app state meets the ui
//! components, which only take plain values. Its `impl Drawer` is spread
//! over the files below, by concern.

mod action;
mod chats;
mod composer;
mod conversation;
mod files;
mod footer;
mod format;
mod history;
mod keys;
mod memo;
mod menus;
mod prompt;
mod query;
mod search;
mod session;
mod tab_bar;
mod window;

use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    path::PathBuf,
    rc::Rc,
    time::{Duration, Instant},
};

use gpui::{
    App, Context, DragMoveEvent, FocusHandle, KeyDownEvent, ScrollHandle, SharedString, Subscription, Task, WeakEntity,
    Window, div, prelude::*, px, rgb,
};
use ui::{markdown, theme::*};

use crate::{
    agent,
    chat::{self, Chat, Message, Prompt},
    i3::{self, Rect},
    nvim::Nvim,
    store,
};
use composer::{mode_color, text_field};
use files::attachment;
use format::{ago, count, model_name, tilde, tokens};
use memo::Memo;
use prompt::start_nvim;
use window::notify;

use action::{Action, Side};
pub use action::{Reply, Request, respond};
pub use query::Query;

/// The width it opens at and the widths it can be dragged between, as
/// percentages of the workspace.
const MIN_PERCENT: f32 = 25.;
const MAX_PERCENT: f32 = 75.;
/// The quick-size buttons.
const PRESETS: [i32; 4] = [25, 33, 50, 75];
/// What Ctrl+Left and Ctrl+Right change the width by.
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
    (area.w as f32 * percent / 100.).round() as i32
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
    /// Claude Code's own sessions (a terminal's), listed in the history.
    stored: Vec<agent::StoredSession>,
    /// The completion picked in the menu over the composer.
    pick: usize,
    /// `wait` requests from the control socket, answered by `check_waiters`.
    waiters: Vec<query::Waiter>,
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
            waiters: Vec::new(),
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
#[derive(Clone, Copy, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FooterMenu {
    Mcp,
    Notes,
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
                .children(self.footer_menu(cx))
                .child(self.composer(cx))
                .children(self.usage_line())
                .children(self.activity_line(cx)),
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
