//! The drawer view: tabs of open chats, the open chat or the history of all
//! of them, and the composer. The one place app state meets the ui
//! components, which only take plain values.

use std::{
    collections::HashSet,
    rc::Rc,
    time::{Duration, Instant, SystemTime},
};

use gpui::{
    AnyElement, App, ClipboardItem, Context, DragMoveEvent, FocusHandle, KeyDownEvent, ScrollHandle, Subscription,
    Task, Window, div, prelude::*, px, rgb,
};

use crate::{
    chat::{self, Chat, Message, Prompt},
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
const MAX_PERCENT: i32 = 50;
/// The quick-size buttons.
const PRESETS: [i32; 3] = [25, 33, 50];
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

/// Where the drawer opens on `area`.
pub fn opening_rect(area: Rect) -> Rect {
    area.right_strip(percent_of(area, MIN_PERCENT))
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
    _moves: Subscription,
    _nvim_events: Task<()>,
}

impl Drawer {
    pub fn new(area: Rect, push: bool, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let moves = cx.observe_window_bounds(window, |this, _, _| {
            this.moved_at.get_or_insert_with(Instant::now);
        });
        let (nvim, events) = Nvim::spawn().expect("drawer: cannot start nvim");
        let nvim_events = cx.spawn(async move |this, cx| {
            while let Ok(event) = events.recv().await {
                if this.update(cx, |d, cx| d.on_nvim(event, cx)).is_err() {
                    break;
                }
            }
        });
        let saved = store::load();
        let width = saved.as_ref().map_or(0, |s| (s.width * area.w as f32) as i32);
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
            _moves: moves,
            _nvim_events: nvim_events,
        };
        drawer.show_buffer(active);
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
        self.chats.push(Chat::new(id));
        self.open(id, cx);
    }

    /// Shows a chat, giving it a tab again if it had none.
    fn open(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.open = true;
        self.active = id;
        self.view = View::Chat;
        self.renaming = None;
        self.show_buffer(id);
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
        if let Some(chat) = self.chat_mut(id) {
            chat.open = false;
        }
        self.after_removing(id, cx);
    }

    /// Deletes a chat outright.
    fn delete(&mut self, id: usize, cx: &mut Context<Self>) {
        self.chats.retain(|c| c.id != id);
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

    fn toggle_history(&mut self, cx: &mut Context<Self>) {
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

    // --- neovim ------------------------------------------------------------

    fn on_nvim(&mut self, event: Event, cx: &mut Context<Self>) {
        match event {
            Event::State { name, text, cursor, mode, selection } => {
                self.inserting = mode.starts_with('i');
                let prompt = if name == RENAME {
                    self.renaming.as_mut().map(|(_, p)| p)
                } else {
                    chat_of_buffer(&name).and_then(|id| self.chat_mut(id)).map(|c| &mut c.prompt)
                };
                if let Some(prompt) = prompt {
                    *prompt = Prompt { text, cursor, mode, selection };
                }
            }
            Event::Submit { name, text } if name == RENAME => self.finish_rename(Some(text)),
            Event::Cancel { name } if name == RENAME => self.finish_rename(None),
            Event::Submit { name, text } => {
                if let Some(chat) = chat_of_buffer(&name).and_then(|id| self.chat_mut(id)) {
                    chat.send(text);
                }
            }
            Event::Cancel { .. } => {}
        }
        cx.notify();
    }

    // --- keys --------------------------------------------------------------

    fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let key = &event.keystroke;
        let m = &key.modifiers;
        if m.control && !m.alt && !m.platform {
            let step = percent_of(self.area, STEP_PERCENT);
            match key.key.as_str() {
                "q" => return self.hide(cx),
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
        // Pinned tabs first.
        let open = self.chats.iter().filter(|c| c.open);
        let order: Vec<&Chat> = open.clone().filter(|c| c.pinned).chain(open.filter(|c| !c.pinned)).collect();
        // Brings a newly shown chat's tab into view, once: the strip
        // otherwise scrolls freely with the wheel.
        if self.scrolled_to != Some(self.active) {
            if let Some(index) = order.iter().position(|c| c.id == self.active) {
                self.tab_scroll.scroll_to_item(index);
            }
            self.scrolled_to = Some(self.active);
        }
        let tabs = order.into_iter().map(|chat| {
            let id = chat.id;
            let current = self.view == View::Chat && id == self.active;
            ui::Tab::new(("tab", id), self.title(chat), current)
                .pinned(chat.pinned)
                .on_select(Self::on(cx, move |d, cx| d.open(id, cx)))
                .on_rename(Self::on(cx, move |d, cx| d.start_rename(id, cx)))
                .on_close(Self::on(cx, move |d, cx| d.close(id, cx)))
                .on_pin(Self::on(cx, move |d, cx| d.toggle_pin(id, cx)))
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
                ui::icon_button("new-chat", "󰐕")
                    .on_click(cx.listener(|this, _, _, cx| this.new_chat(cx))),
            )
            .child(
                ui::icon_button("history", "󰋚")
                    .when(self.view == View::History, |b| b.bg(white(0x16)).text_color(rgb(TEXT)))
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_history(cx))),
            )
            .child(ui::segmented(presets))
    }

    fn conversation(&self) -> impl IntoElement {
        let chat = self.active_chat();
        let messages = chat.messages.iter().enumerate().map(|(i, m)| {
            let text = copy_text(m);
            let copy: ui::OnClick = Rc::new(move |_, cx: &mut App| {
                cx.write_to_clipboard(ClipboardItem::new_string(text.clone()))
            });
            ui::copyable(("message", i), message(i, m), copy).into_any_element()
        });
        ui::scroll_list(
            ("messages", chat.id),
            &chat.scroll,
            messages.collect(),
            ui::empty_state("Ask anything").into_any_element(),
        )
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
                .action("rename", "󰏫", false, Self::on(cx, move |d, cx| d.start_rename(id, cx)))
                .action("delete", "󰆴", false, Self::on(cx, move |d, cx| d.delete(id, cx)))
                .into_any_element()
        });
        ui::scroll_list(
            "history-list",
            &self.history_scroll,
            rows.collect(),
            ui::empty_state("No chats yet").into_any_element(),
        )
    }

    fn composer(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let chat = self.active_chat();
        let files = chat.files.iter().enumerate().map(|(i, path)| {
            let remove = Self::on(cx, move |d, cx| d.remove_file(i, cx));
            ui::file_chip(("file", i), chat::file_name(path), Some(remove)).into_any_element()
        });
        ui::Composer::new(
            text_field(&chat.prompt).placeholder("Ask anything…"),
            !chat.prompt.text.trim().is_empty() || !chat.files.is_empty(),
        )
        .files(files.collect())
        .status(mode_label(&chat.prompt.mode))
        .tool(ui::chip("model", "Opus 5.5", false))
        .on_send(Self::on(cx, |d, _| d.nvim.submit()))
    }
}

/// The prompt's text, caret and selection as a text field.
fn text_field(prompt: &Prompt) -> ui::TextField {
    let caret = if prompt.inserting() { ui::Caret::Bar } else { ui::Caret::Block };
    ui::TextField::new(prompt.text.clone(), prompt.cursor, caret).selection(prompt.selection.clone())
}

/// Neovim's mode, as vim shows it.
fn mode_label(mode: &str) -> &'static str {
    match mode.chars().next() {
        None | Some('i') => "INSERT",
        Some('v') => "VISUAL",
        Some('V') => "V-LINE",
        Some('\u{16}') => "V-BLOCK",
        Some('R') => "REPLACE",
        Some('c') => "COMMAND",
        _ => "NORMAL",
    }
}

fn message(index: usize, message: &Message) -> AnyElement {
    match message {
        Message::User { text, files } => {
            let files = files
                .iter()
                .enumerate()
                .map(|(i, f)| {
                    ui::file_chip(("sent", index * 1000 + i), chat::file_name(f), None).into_any_element()
                })
                .collect();
            ui::user_bubble(text.clone(), files).into_any_element()
        }
        Message::Agent(text) => ui::agent_text(text.clone()).into_any_element(),
        Message::Tool { name, input, result } => {
            ui::tool_call(name.clone(), input.clone(), result.clone()).into_any_element()
        }
    }
}

/// What a message's copy button copies.
fn copy_text(message: &Message) -> String {
    match message {
        Message::User { text, files } => {
            let files = files.iter().map(|f| f.display().to_string());
            std::iter::once(text.to_string()).filter(|t| !t.is_empty()).chain(files).collect::<Vec<_>>().join("\n")
        }
        Message::Agent(text) => text.to_string(),
        Message::Tool { input, result, .. } => format!("{input}\n{result}"),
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
                .child(self.conversation())
                .child(self.composer(cx)),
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
            .child(ui::slide_in_from_right(("slide-in", self.shown), panel))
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
    fn modes_read_as_vim_shows_them() {
        assert_eq!(mode_label(""), "INSERT");
        assert_eq!(mode_label("no"), "NORMAL");
        assert_eq!(mode_label("\u{16}"), "V-BLOCK");
    }
}
