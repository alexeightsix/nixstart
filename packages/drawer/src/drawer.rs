//! The drawer view: tabs of open chats, the open chat or the history of all
//! of them, and the composer. The one place app state meets the ui
//! components, which only take plain values.

use std::time::{Duration, Instant};

use gpui::{
    AnyElement, Context, DragMoveEvent, FocusHandle, KeyDownEvent, ScrollHandle, Subscription,
    Window, div, prelude::*, rgb,
};

use crate::{
    chat::{self, Chat, Message},
    i3::{self, Rect},
    theme::*,
    ui,
    vim::{Editor, Mode, Outcome},
};

/// The width it opens at and the widths it can be dragged between, as
/// percentages of the workspace.
const MIN_PERCENT: i32 = 25;
const MAX_PERCENT: i32 = 50;
/// The quick-size buttons.
const PRESETS: [i32; 3] = [25, 33, 50];
/// How long the window must sit still before its position is checked.
const SETTLE: Duration = Duration::from_millis(150);

/// Where the drawer opens on `area`.
pub fn opening_rect(area: Rect) -> Rect {
    area.right_strip(percent_of(area, MIN_PERCENT))
}

fn percent_of(area: Rect, percent: i32) -> i32 {
    area.w * percent / 100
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
    /// The chat whose title is being edited, and the edit.
    renaming: Option<(usize, Editor)>,
    focus: FocusHandle,
    area: Rect,
    width: i32,
    push: bool,
    visible: bool,
    /// Times shown, so the slide-in plays again on each.
    shown: usize,
    /// When the window last moved or resized, until checked against i3.
    moved_at: Option<Instant>,
    _moves: Subscription,
}

impl Drawer {
    pub fn new(area: Rect, push: bool, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let moves = cx.observe_window_bounds(window, |this, _, _| {
            this.moved_at.get_or_insert_with(Instant::now);
        });
        let chats = chat::samples();
        Self {
            active: chats[0].id,
            next_id: chats.iter().map(|c| c.id).max().unwrap_or(0) + 1,
            chats,
            view: View::Chat,
            history_scroll: ScrollHandle::new(),
            renaming: None,
            focus: cx.focus_handle(),
            area,
            width: opening_rect(area).w,
            push,
            visible: true,
            shown: 0,
            // Checked once mapped, which places it exactly.
            moved_at: Some(Instant::now()),
            _moves: moves,
        }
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

    // --- chats -------------------------------------------------------------

    fn chat(&self, id: usize) -> Option<&Chat> {
        self.chats.iter().find(|c| c.id == id)
    }

    fn chat_mut(&mut self, id: usize) -> Option<&mut Chat> {
        self.chats.iter_mut().find(|c| c.id == id)
    }

    fn active_chat(&mut self) -> &mut Chat {
        let active = self.active;
        self.chat_mut(active).expect("the active chat exists")
    }

    fn new_chat(&mut self, cx: &mut Context<Self>) {
        let id = self.next_id;
        self.next_id += 1;
        self.chats.push(Chat::new(id));
        self.open(id, cx);
    }

    /// Shows a chat, giving it a tab again if it had none.
    fn open(&mut self, id: usize, cx: &mut Context<Self>) {
        if let Some(chat) = self.chat_mut(id) {
            chat.open = true;
            self.active = id;
            self.view = View::Chat;
            cx.notify();
        }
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
        self.after_removing(id, cx);
    }

    /// When the chat on screen lost its tab: the last open one takes over,
    /// or a new chat if none is open.
    fn after_removing(&mut self, id: usize, cx: &mut Context<Self>) {
        if self.renaming.as_ref().is_some_and(|(renaming, _)| *renaming == id) {
            self.renaming = None;
        }
        if self.active == id {
            match self.chats.iter().rev().find(|c| c.open).map(|c| c.id) {
                Some(next) => self.active = next,
                None => return self.new_chat(cx),
            }
        }
        cx.notify();
    }

    fn start_rename(&mut self, id: usize, cx: &mut Context<Self>) {
        if let Some(chat) = self.chat(id) {
            self.renaming = Some((id, Editor::with_text(&chat.title)));
            cx.notify();
        }
    }

    fn toggle_history(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::History { View::Chat } else { View::History };
        cx.notify();
    }

    // --- keys --------------------------------------------------------------

    fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let keys = &event.keystroke;
        if keys.modifiers.control && keys.key == "q" {
            return self.hide(cx);
        }
        // Other chords belong to i3 and the desktop, not the text fields.
        if keys.modifiers.control || keys.modifiers.alt || keys.modifiers.platform {
            return;
        }
        let typed = keys.key_char.as_deref();
        if let Some((id, editor)) = &mut self.renaming {
            // Escape in normal mode, the second Escape, gives up the rename.
            let outcome = if keys.key == "escape" && editor.mode() == Mode::Normal {
                Outcome::Submit(String::new())
            } else {
                editor.key(&keys.key, typed)
            };
            match outcome {
                Outcome::Submit(title) => {
                    let id = *id;
                    self.renaming = None;
                    if let Some(chat) = self.chat_mut(id).filter(|_| !title.is_empty()) {
                        chat.rename(title);
                    }
                }
                Outcome::Changed => {}
                Outcome::Ignored => return,
            }
            return cx.notify();
        }
        let outcome = self.active_chat().editor.key(&keys.key, typed);
        self.apply(outcome, cx);
    }

    fn send(&mut self, cx: &mut Context<Self>) {
        let outcome = self.active_chat().editor.key("enter", None);
        self.apply(outcome, cx);
    }

    fn apply(&mut self, outcome: Outcome, cx: &mut Context<Self>) {
        match outcome {
            Outcome::Submit(text) => self.active_chat().send(text),
            Outcome::Changed => {}
            Outcome::Ignored => return,
        }
        cx.notify();
    }

    // --- rendering ---------------------------------------------------------

    /// A chat's title, or the field editing it.
    fn title(&self, chat: &Chat) -> AnyElement {
        match &self.renaming {
            Some((id, editor)) if *id == chat.id => text_field(editor).into_any_element(),
            _ => chat.title.clone().into_any_element(),
        }
    }

    fn tab_bar(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let tabs = self.chats.iter().filter(|c| c.open).map(|chat| {
            let id = chat.id;
            let current = self.view == View::Chat && id == self.active;
            ui::Tab::new(("tab", id), self.title(chat), current)
                .on_select(Box::new(cx.listener(move |this, _, _, cx| this.open(id, cx))))
                .on_rename(Box::new(cx.listener(move |this, _, _, cx| this.start_rename(id, cx))))
                .on_close(Box::new(cx.listener(move |this, _, _, cx| this.close(id, cx))))
        });
        let presets = PRESETS.map(|percent| {
            let width = percent_of(self.area, percent);
            ui::chip(("size", percent as usize), format!("{percent}%"), self.width == width)
                .on_click(cx.listener(move |this, _, _, cx| this.resize(width, cx)))
        });
        div()
            .flex()
            .items_center()
            .gap_1()
            .px_3()
            .py_2()
            .border_b_1()
            .border_color(rgb(HIGHLIGHT))
            .child(div().flex().flex_1().gap_1().overflow_hidden().children(tabs))
            .child(
                ui::icon_button("new-chat", "󰐕")
                    .on_click(cx.listener(|this, _, _, cx| this.new_chat(cx))),
            )
            .child(
                ui::icon_button("history", "󰋚")
                    .when(self.view == View::History, |b| b.text_color(rgb(IRIS)))
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_history(cx))),
            )
            .children(presets)
    }

    fn conversation(&self) -> impl IntoElement {
        let chat = self.chat(self.active).expect("the active chat exists");
        ui::scroll_list(
            ("messages", chat.id),
            &chat.scroll,
            chat.messages.iter().map(message).collect(),
            ui::empty_state("Ask anything to start").into_any_element(),
        )
    }

    fn history(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let mut chats: Vec<&Chat> = self.chats.iter().collect();
        chats.sort_by_key(|c| std::cmp::Reverse(c.updated));
        let rows = chats.into_iter().map(|chat| {
            let id = chat.id;
            let detail = format!("{} · {}", count(chat.user_messages(), "message"), ago(chat.updated));
            ui::HistoryRow::new(("history", id), self.title(chat), detail)
                .current(id == self.active)
                .on_open(Box::new(cx.listener(move |this, _, _, cx| this.open(id, cx))))
                .on_rename(Box::new(cx.listener(move |this, _, _, cx| this.start_rename(id, cx))))
                .on_delete(Box::new(cx.listener(move |this, _, _, cx| this.delete(id, cx))))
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
        let editor = &self.chat(self.active).expect("the active chat exists").editor;
        let status = match editor.mode() {
            Mode::Insert => "INSERT",
            Mode::Normal => "NORMAL",
        };
        ui::Composer::new(
            text_field(editor).placeholder("Ask anything…"),
            !editor.text().trim().is_empty(),
        )
        .status(status)
        .tool(ui::icon_button("attach", "󰏢"))
        .tool(ui::chip("model", "opus 5.5 󰅀", false))
        .on_send(Box::new(cx.listener(|this, _, _, cx| this.send(cx))))
    }
}

/// The editor's text and caret as a text field.
fn text_field(editor: &Editor) -> ui::TextField {
    let text = editor.text();
    let caret_at = text.char_indices().nth(editor.cursor()).map_or(text.len(), |(at, _)| at);
    let caret = match editor.mode() {
        Mode::Insert => ui::Caret::Bar,
        Mode::Normal => ui::Caret::Block,
    };
    ui::TextField::new(text, caret_at, caret)
}

fn message(message: &Message) -> AnyElement {
    match message {
        Message::User(text) => ui::user_bubble(text.clone()).into_any_element(),
        Message::Agent(text) => ui::agent_text(text.clone()).into_any_element(),
        Message::Tool { name, input, result } => {
            ui::tool_call(name.clone(), input.clone(), result.clone()).into_any_element()
        }
    }
}

/// "1 message", "3 messages".
fn count(n: usize, noun: &str) -> String {
    format!("{n} {noun}{}", if n == 1 { "" } else { "s" })
}

/// How long ago, roughly: "just now", "5m ago", "3h ago", "2d ago".
fn ago(when: Instant) -> String {
    match when.elapsed().as_secs() {
        s if s < 60 => "just now".into(),
        s if s < 3600 => format!("{}m ago", s / 60),
        s if s < 86400 => format!("{}h ago", s / 3600),
        s => format!("{}d ago", s / 86400),
    }
}

impl Render for Drawer {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let body = match self.view {
            View::Chat => div()
                .flex_1()
                .flex()
                .flex_col()
                .child(self.conversation())
                .child(self.composer(cx)),
            View::History => div().flex_1().flex().flex_col().child(self.history(cx)),
        };
        let panel = div()
            .absolute()
            .top_0()
            .size_full()
            .flex()
            .flex_col()
            .bg(rgb(SURFACE))
            .border_l_1()
            .border_color(rgb(HIGHLIGHT))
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
        assert_eq!(ago(Instant::now()), "just now");
        let two_hours = Instant::now().checked_sub(Duration::from_secs(7300)).unwrap();
        assert_eq!(ago(two_hours), "2h ago");
    }
}
