//! The drawer view: tabs of chats, the open chat and its composer. The one
//! place app state meets the ui components, which only take plain values.

use std::time::{Duration, Instant};

use gpui::{
    AnyElement, Context, DragMoveEvent, FocusHandle, KeyDownEvent, Subscription, Window, div,
    prelude::*, rgb,
};

use crate::{
    chat::{Chat, Message},
    i3::{self, Rect},
    theme::*,
    ui,
    vim::{Mode, Outcome},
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

pub struct Drawer {
    chats: Vec<Chat>,
    active: usize,
    /// Chats made so far, for their titles.
    made: usize,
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
        Self {
            chats: vec![Chat::sample(1)],
            active: 0,
            made: 1,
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

    fn new_chat(&mut self, cx: &mut Context<Self>) {
        self.made += 1;
        self.chats.push(Chat::new(self.made));
        self.active = self.chats.len() - 1;
        cx.notify();
    }

    fn select(&mut self, index: usize, cx: &mut Context<Self>) {
        self.active = index;
        cx.notify();
    }

    fn close_chat(&mut self, index: usize, cx: &mut Context<Self>) {
        self.chats.remove(index);
        if index < self.active || self.active == self.chats.len() {
            self.active = self.active.saturating_sub(1);
        }
        cx.notify();
    }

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

    fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let keys = &event.keystroke;
        if keys.modifiers.control && keys.key == "q" {
            return self.hide(cx);
        }
        // Other chords belong to i3 and the desktop, not the prompt.
        if keys.modifiers.control || keys.modifiers.alt || keys.modifiers.platform {
            return;
        }
        let outcome = self.chats[self.active].editor.key(&keys.key, keys.key_char.as_deref());
        self.apply(outcome, cx);
    }

    fn send(&mut self, cx: &mut Context<Self>) {
        let outcome = self.chats[self.active].editor.key("enter", None);
        self.apply(outcome, cx);
    }

    fn apply(&mut self, outcome: Outcome, cx: &mut Context<Self>) {
        match outcome {
            Outcome::Submit(text) => self.chats[self.active].send(text),
            Outcome::Changed => {}
            Outcome::Ignored => return,
        }
        cx.notify();
    }

    fn tab_bar(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let closable = self.chats.len() > 1;
        let tabs = self.chats.iter().enumerate().map(|(i, chat)| {
            let tab = ui::Tab::new(("tab", i), chat.title.clone(), i == self.active)
                .on_select(Box::new(cx.listener(move |this, _, _, cx| this.select(i, cx))));
            if closable {
                tab.on_close(Box::new(cx.listener(move |this, _, _, cx| this.close_chat(i, cx))))
            } else {
                tab
            }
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
            .children(presets)
    }

    fn conversation(&self) -> impl IntoElement {
        let chat = &self.chats[self.active];
        ui::message_list(
            "messages",
            &chat.scroll,
            chat.messages.iter().map(message).collect(),
            ui::empty_state("Ask anything to start").into_any_element(),
        )
    }

    fn composer(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let editor = &self.chats[self.active].editor;
        let text = editor.text();
        let caret_at = text.char_indices().nth(editor.cursor()).map_or(text.len(), |(at, _)| at);
        let (caret, status) = match editor.mode() {
            Mode::Insert => (ui::Caret::Bar, "INSERT"),
            Mode::Normal => (ui::Caret::Block, "NORMAL"),
        };
        ui::Composer::new(text, caret_at, caret)
            .placeholder("Ask anything…")
            .status(status)
            .tool(ui::icon_button("attach", "󰏢"))
            .tool(ui::chip("model", "opus 5.5 󰅀", false))
            .on_send(Box::new(cx.listener(|this, _, _, cx| this.send(cx))))
    }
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

impl Render for Drawer {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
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
            .child(self.conversation())
            .child(self.composer(cx))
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
