//! Panes, as tmux has them: chats of one tab side by side and one under the
//! other, each split dividing only the pane it is made in (layout.rs). The
//! chat on screen (`active`) is the focused pane, the one with the prompt;
//! the others show their conversation and draft, and a click focuses one.
//! Keys follow the user's tmux and Ghostty bindings: Ctrl+B then % or " to
//! split, x to close, z to zoom, h/j/k/l to move; bare Ctrl+h/j/k/l move too
//! while there is more than one pane.

use gpui::{AnyElement, Context, CursorStyle, DragMoveEvent, ElementId, EmptyView, MouseButton, SharedString, div, prelude::*, px};
use serde::{Deserialize, Serialize};

use super::layout::Layout;
use super::*;

/// Where a pane is moved to, from the focused one.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Direction {
    Left,
    Right,
    Up,
    Down,
}

/// A border between panes being dragged: after part `at` of the split at
/// `path` in the tab's layout.
#[derive(Clone)]
struct Border {
    path: Vec<usize>,
    at: usize,
}

/// The strip between panes, in px: the gap, and what is dragged.
const BORDER: f32 = 6.;

impl Drawer {
    /// The chats on screen, the focused one first when zoomed or alone.
    pub(super) fn panes(&self) -> Vec<usize> {
        let tab = self.tab();
        if tab.zoomed { vec![self.active] } else { tab.layout.chats() }
    }

    /// Chat `id`'s pane takes `width` and `height` of the splits it is in.
    pub(super) fn resize_pane(&mut self, id: usize, width: Option<f32>, height: Option<f32>, cx: &mut Context<Self>) -> Result<(), String> {
        if let Some(v) = [width, height].into_iter().flatten().find(|v| !(0.0..=1.0).contains(v)) {
            return Err(format!("{v} is not between 0 and 1"));
        }
        let layout = &mut self.tab_of(id).filter(|t| t.layout.chats().contains(&id)).ok_or(format!("chat {id} has no pane"))?.layout;
        for (to, down) in [(width, false), (height, true)] {
            let Some(to) = to else { continue };
            let beside = if down { "above or below" } else { "beside" };
            let (path, at) = layout.split_of(id, down).ok_or(format!("chat {id} has no pane {beside} it"))?;
            layout.resize(&path, at, to);
        }
        cx.notify();
        Ok(())
    }

    /// A border's drag: the part before it ends where the pointer is.
    fn drag_border(&mut self, down: bool, e: &DragMoveEvent<Border>, cx: &mut Context<Self>) {
        let Border { path, at } = e.drag(cx).clone();
        let layout = &mut self.tab_mut().layout;
        let shares = layout.shares(&path);
        let (along, start, length) = if down {
            (e.event.position.y, e.bounds.origin.y, e.bounds.size.height)
        } else {
            (e.event.position.x, e.bounds.origin.x, e.bounds.size.width)
        };
        let room = f32::from(length) - shares.len().saturating_sub(1) as f32 * BORDER;
        let to = (f32::from(along - start) - at as f32 * BORDER - BORDER / 2.) / room - shares.iter().take(at).sum::<f32>();
        layout.resize(&path, at, to.clamp(0., 1.));
        cx.notify();
    }

    /// Splits the focused pane: its right half, or lower (`down`), goes to
    /// chat `chat`, which joins this tab, or to a new one. That chat's id.
    pub(super) fn split(&mut self, down: bool, chat: Option<usize>, cx: &mut Context<Self>) -> Result<usize, String> {
        let at = self.active;
        if chat == Some(at) {
            return Err(format!("chat {at} is the pane being split"));
        }
        let tab = self.tab().id;
        let id = chat.unwrap_or_else(|| self.add_beside());
        // Next to the one being split in the strip too, as on screen.
        if let Some(from) = self.chats.iter().position(|c| c.id == id) {
            let mut chat = self.chats.remove(from);
            (chat.open, chat.tab) = (true, tab);
            let after = self.chats.iter().position(|c| c.id == at).map_or(self.chats.len(), |i| i + 1);
            self.chats.insert(after, chat);
        }
        self.sync_tabs();
        let tab = self.tab_mut();
        tab.zoomed = false;
        // One already on screen here moves.
        if let Some(mut layout) = tab.layout.clone().retain(&|c| c != id) {
            layout.split(at, id, down);
            tab.layout = layout;
        }
        self.open(id, cx);
        Ok(id)
    }

    /// Takes chat `id`'s pane away; the chat stays in its tab. The last pane stays.
    pub(super) fn close_pane(&mut self, id: usize, cx: &mut Context<Self>) -> Result<(), String> {
        let next = self.pane_after(id).ok_or("the last pane stays: close the chat instead")?;
        let tab = self.tab_of(id).ok_or(format!("chat {id} has no pane"))?;
        tab.zoomed = false;
        if let Some(layout) = tab.layout.clone().retain(&|c| c != id) {
            tab.layout = layout;
        }
        if tab.active == id {
            tab.active = next;
        }
        if id == self.active {
            self.open(next, cx);
        }
        cx.notify();
        Ok(())
    }

    /// What Ctrl+B x does to chat `id` once confirmed: its pane goes, or its
    /// whole tab where that has only the one pane.
    pub(super) fn closing(&self, id: usize) -> Action {
        match self.pane_after(id) {
            Some(_) => Action::ClosePane { chat: Some(id) },
            None => Action::Close { chat: Some(id), tab: true },
        }
    }

    /// The pane to focus when chat `id`'s goes: the one before it, else after.
    pub(super) fn pane_after(&self, id: usize) -> Option<usize> {
        let panes = self.tabs.iter().find(|t| t.layout.chats().contains(&id))?.layout.chats();
        let at = panes.iter().position(|c| *c == id)?;
        panes.get(at.checked_sub(1).unwrap_or(1)).copied()
    }

    /// Focuses the pane `to` of the focused one, if there is one; the zoomed
    /// pane gives way to it, as tmux's does.
    pub(super) fn focus_pane(&mut self, to: Direction, cx: &mut Context<Self>) {
        if let Some(id) = self.tab().layout.neighbour(self.active, to) {
            self.tab_mut().zoomed = false;
            self.open(id, cx);
        }
    }

    /// The panes, laid out: the focused one whole, as a single chat is
    /// drawn, the others as their conversation and draft.
    pub(super) fn panes_view(&mut self, focused: AnyElement, cx: &mut Context<Self>) -> AnyElement {
        if self.panes().len() < 2 {
            return focused;
        }
        let layout = self.tab().layout.clone();
        let grid = self.layout_view(&layout, Vec::new(), &mut Some(focused), cx);
        div().flex_1().min_h_0().flex().flex_col().p_1().child(grid).into_any_element()
    }

    /// A pane, or a split's parts with the borders between them.
    fn layout_view(&self, layout: &Layout, path: Vec<usize>, focused: &mut Option<AnyElement>, cx: &mut Context<Self>) -> AnyElement {
        let Layout::Split { down, parts } = layout else {
            let Layout::Chat(id) = layout else { unreachable!() };
            return self.pane(*id, focused, cx);
        };
        let (down, count) = (*down, parts.len());
        let mut cells = Vec::new();
        for (i, (share, part)) in parts.iter().enumerate() {
            let mut inner = path.clone();
            inner.push(i);
            let mut cell = div().min_w_0().min_h_0().flex().child(self.layout_view(part, inner, focused, cx));
            cell.style().flex_grow = Some(*share);
            cells.push(cell.flex_shrink().flex_basis(px(0.)).into_any_element());
            if i + 1 < count {
                // Its place in the layout names it: one split's borders, then the next's.
                let name = format!("border{path:?}{i}");
                cells.push(border(SharedString::from(name), down, Border { path: path.clone(), at: i }));
            }
        }
        div()
            .id(SharedString::from(format!("split{path:?}")))
            .size_full()
            .flex()
            .when(down, |d| d.flex_col())
            .children(cells)
            .on_drag_move(cx.listener(move |d, e: &DragMoveEvent<Border>, _, cx| {
                if e.drag(cx).path == path {
                    d.drag_border(down, e, cx);
                }
            }))
            .into_any_element()
    }

    /// Chat `id`'s pane: a slim title line over `focused`, if it is the
    /// focused one, else over its conversation and draft.
    fn pane(&self, id: usize, focused: &mut Option<AnyElement>, cx: &mut Context<Self>) -> AnyElement {
        let is_focused = id == self.active;
        let body = focused.take_if(|_| is_focused).unwrap_or_else(|| self.resting(id, cx));
        let title = self.chat(id).map(|c| c.title.clone()).unwrap_or_default();
        div()
            .id(("pane", id))
            .size_full()
            .min_w_0()
            .min_h_0()
            .flex()
            .flex_col()
            .overflow_hidden()
            .border_1()
            .rounded_lg()
            .border_color(if is_focused { iris(0x66) } else { white(0x10) })
            .child(
                div()
                    .flex_none()
                    .px_3()
                    .py_1()
                    .text_xs()
                    .truncate()
                    .text_color(rgb(if is_focused { IRIS } else { MUTED }))
                    .child(title),
            )
            .child(div().flex_1().min_h_0().flex().flex_col().child(body))
            // A click anywhere in one not focused focuses it.
            .when(!is_focused, |d| d.on_mouse_down(MouseButton::Left, cx.listener(move |d, _, _, cx| d.focus_chat(id, cx))))
            .into_any_element()
    }

    /// "Close this pane?", or this tab, while Ctrl+B x waits on y or n.
    pub(super) fn close_confirm(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let chat = self.confirm_close?;
        let (question, note) = match self.closing(chat) {
            Action::ClosePane { .. } => {
                let title = self.chat(chat).map(|c| c.title.clone()).unwrap_or_default();
                (format!("Close the pane of \"{title}\"?"), "The chat stays in its tab.")
            }
            _ if self.tab_chats(chat).len() > 1 => {
                (format!("Close the tab \"{}\"?", self.tab_title(chat)), "Its chats stay in the history; pinned ones stay open.")
            }
            _ => (format!("Close the tab \"{}\"?", self.tab_title(chat)), "The chat stays in the history."),
        };
        let answer = |close: bool| {
            cx.listener(move |d: &mut Self, _, _, cx| {
                d.confirm_close = None;
                if close {
                    d.dispatch(d.closing(chat), cx);
                }
                cx.notify();
            })
        };
        let no = ui::chip("close-pane-no", "No (n)", false).on_click(answer(false));
        let yes = ui::chip("close-pane-yes", "Close (y)", true).on_click(answer(true));
        Some(ask(question, None, note.into(), no, yes))
    }

    /// "Title of the new chat", as Ctrl+B n asks; Enter saves, Esc or a blank one leaves it untitled.
    pub(super) fn title_card(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let (chat, prompt) = self.asking_title()?;
        let field = div().w(px(320.)).px_3().py_2().rounded_lg().border_1().border_color(white(0x18)).child(text_field(prompt));
        let save = Action::Rename { chat: Some(chat), title: prompt.text.clone(), tab: false };
        let on = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let skip = ui::chip("title-skip", "Skip (Esc)", false).on_click(on(Action::CancelRename));
        let save = ui::chip("title-save", "Save (Enter)", true).on_click(on(save));
        let note = "Left blank, it is titled from your first message.".into();
        Some(ask("Title of the new chat".into(), Some(field.into_any_element()), note, skip, save))
    }

    /// A pane not focused: its conversation, todo list and draft.
    fn resting(&self, id: usize, cx: &mut Context<Self>) -> AnyElement {
        let draft = self.chat(id).map(|c| c.prompt.text.clone()).unwrap_or_default();
        let empty = draft.trim().is_empty();
        let main = div()
            .relative()
            .flex_1()
            .min_h_0()
            .min_w_0()
            .flex()
            .flex_col()
            .child(self.conversation(id, cx))
            .child(
                div()
                    .flex_none()
                    .mx_3()
                    .mb_2()
                    .px_3()
                    .py_2()
                    .max_h(px(72.))
                    .overflow_hidden()
                    .rounded_xl()
                    .border_1()
                    .border_color(white(0x14))
                    .text_sm()
                    .text_color(rgb(if empty { MUTED } else { SUBTLE }))
                    .child(if empty { "Ask anything…".into() } else { draft }),
            )
            .into_any_element();
        self.with_sidebar(id, main, cx)
    }
}

/// A question over the drawer: a field or not, a line under it, and its two answers.
pub(super) fn ask(question: String, field: Option<AnyElement>, note: SharedString, no: impl IntoElement, yes: impl IntoElement) -> AnyElement {
    let card = div()
        .flex()
        .flex_col()
        .gap_3()
        .p_4()
        .rounded_xl()
        .bg(rgb(OVERLAY))
        .border_1()
        .border_color(iris(0x66))
        .shadow_lg()
        .text_sm()
        .child(div().text_color(rgb(TEXT)).child(question))
        .children(field)
        .child(div().text_xs().text_color(rgb(MUTED)).child(note))
        .child(div().flex().justify_end().gap_2().child(no).child(yes));
    div().absolute().size_full().flex().items_center().justify_center().bg(gpui::black().opacity(0.3)).child(card).into_any_element()
}

/// The strip between two panes, side by side or one under the other (`down`),
/// dragged to resize them.
fn border(id: impl Into<ElementId>, down: bool, b: Border) -> AnyElement {
    div()
        .id(id)
        .flex_none()
        .rounded_full()
        .when(down, |d| d.h(px(BORDER)).w_full().cursor(CursorStyle::ResizeUpDown))
        .when(!down, |d| d.w(px(BORDER)).h_full().cursor(CursorStyle::ResizeLeftRight))
        .hover(|s| s.bg(iris(0x44)))
        .on_drag(b, |_, _, _, cx| cx.new(|_| EmptyView))
        .into_any_element()
}
