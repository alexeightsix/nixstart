//! Panes, as tmux has them: chats side by side and in rows, a grid when
//! both. The chat on screen (`active`) is the focused pane, the one with
//! the prompt; the others show their conversation and draft, and a click
//! focuses one. Keys follow the user's tmux and Ghostty bindings: Ctrl+B
//! then % or " to split, x to close, z to zoom, h/j/k/l to move; bare
//! Ctrl+h/j/k/l move too while there is more than one pane.

use gpui::{AnyElement, Context, CursorStyle, DragMoveEvent, ElementId, EmptyView, MouseButton, SharedString, div, prelude::*, px};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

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

/// A border between panes being dragged: in row `row` after column `col`,
/// or (`down`) under row `row`.
#[derive(Clone, Copy)]
struct Border {
    row: usize,
    col: usize,
    down: bool,
}

/// The strip between panes, in px: the gap, and what is dragged.
const BORDER: f32 = 6.;
/// The smallest share of its row (or of the height) a pane is dragged down to.
const MIN_SHARE: f32 = 0.08;

impl Drawer {
    /// Each pane's share of `row`'s width, summing to 1.
    fn widths(&self, row: &[usize]) -> Vec<f32> {
        shares(row.iter().map(|id| self.pane_widths.get(id).copied().unwrap_or(1.)))
    }

    /// Each row's share of the height, summing to 1.
    // shortcut: a row's height is keyed by its first chat, so closing that pane resets it; key rows by id if that bites.
    fn heights(&self, rows: &[Vec<usize>]) -> Vec<f32> {
        shares(rows.iter().map(|row| self.row_heights.get(&row[0]).copied().unwrap_or(1.)))
    }

    /// The panes' sizes for the state query: each row's height and its panes' widths.
    pub(super) fn pane_sizes(&self) -> Value {
        let rows = self.pane_rows();
        let rows: Vec<Value> =
            rows.iter().zip(self.heights(&rows)).map(|(row, h)| json!({ "height": h, "widths": self.widths(row) })).collect();
        json!(rows)
    }

    /// Chat `id`'s pane takes `width` of its row and its row `height` of the panes.
    pub(super) fn resize_pane(&mut self, id: usize, width: Option<f32>, height: Option<f32>, cx: &mut Context<Self>) -> Result<(), String> {
        let rows = self.pane_rows();
        let (r, c) = position(&rows, id).ok_or(format!("chat {id} has no pane"))?;
        if let Some(v) = [width, height].into_iter().flatten().find(|v| !(0.0..=1.0).contains(v)) {
            return Err(format!("{v} is not between 0 and 1"));
        }
        if let Some(width) = width {
            let mut s = self.widths(&rows[r]);
            reshare(&mut s, c, width);
            self.pane_widths.extend(rows[r].iter().copied().zip(s));
        }
        if let Some(height) = height {
            let mut s = self.heights(&rows);
            reshare(&mut s, r, height);
            self.row_heights.extend(rows.iter().map(|row| row[0]).zip(s));
        }
        cx.notify();
        Ok(())
    }

    /// A border's drag: the pane before it ends where the pointer is.
    fn drag_border(&mut self, e: &DragMoveEvent<Border>, cx: &mut Context<Self>) {
        let b = *e.drag(cx);
        let rows = self.pane_rows();
        let (shares, along, start, length) = if b.down {
            (self.heights(&rows), e.event.position.y, e.bounds.origin.y, e.bounds.size.height)
        } else {
            let Some(row) = rows.get(b.row) else { return };
            (self.widths(row), e.event.position.x, e.bounds.origin.x, e.bounds.size.width)
        };
        let at = if b.down { b.row } else { b.col };
        let room = f32::from(length) - (shares.len() - 1) as f32 * BORDER;
        let to = (f32::from(along - start) - at as f32 * BORDER - BORDER / 2.) / room - shares[..at].iter().sum::<f32>();
        let to = to.clamp(0., 1.);
        let action = match rows.get(b.row) {
            Some(row) if b.down => Action::ResizePane { chat: Some(row[0]), width: None, height: Some(to) },
            Some(row) => Action::ResizePane { chat: row.get(b.col).copied(), width: Some(to), height: None },
            None => return,
        };
        self.dispatch(action, cx);
    }

    /// The panes on screen, row by row: open chats only, and always the
    /// chat on screen. Zoomed, that one alone.
    pub(super) fn pane_rows(&self) -> Vec<Vec<usize>> {
        let rows: Vec<Vec<usize>> = self
            .panes
            .iter()
            .map(|row| row.iter().copied().filter(|&id| self.chat(id).is_some_and(|c| c.open)).collect::<Vec<_>>())
            .filter(|row| !row.is_empty())
            .collect();
        if self.zoomed || !rows.iter().flatten().any(|&id| id == self.active) {
            return vec![vec![self.active]];
        }
        rows
    }

    /// Before chat `id` comes on screen: it takes the focused pane's place,
    /// unless it has a pane already.
    pub(super) fn place(&mut self, id: usize) {
        if self.panes.iter().flatten().any(|&c| c == id) {
            return;
        }
        let focused = self.active;
        match self.panes.iter_mut().flatten().find(|c| **c == focused) {
            Some(cell) => *cell = id,
            None => self.panes = vec![vec![id]],
        }
    }

    /// A new chat in a pane right of the focused one, or in a row under it.
    pub(super) fn split(&mut self, down: bool, cx: &mut Context<Self>) -> usize {
        self.zoomed = false;
        let rows = self.pane_rows();
        let focused = self.active;
        let id = self.new_chat(cx);
        let (r, c) = position(&rows, focused).unwrap_or((0, 0));
        self.panes = rows;
        if down {
            self.panes.insert(r + 1, vec![id]);
        } else {
            self.panes[r].insert(c + 1, id);
        }
        cx.notify();
        id
    }

    /// Takes chat `id`'s pane away; the chat keeps its tab. The last pane stays.
    pub(super) fn close_pane(&mut self, id: usize, cx: &mut Context<Self>) -> Result<(), String> {
        let mut rows = self.pane_rows();
        if rows.iter().flatten().count() < 2 {
            return Err("the last pane stays: close the tab instead".into());
        }
        let (r, c) = position(&rows, id).ok_or(format!("chat {id} has no pane"))?;
        rows[r].remove(c);
        let next = rows[r].get(c.saturating_sub(1)).or_else(|| rows[r].first()).copied();
        rows.retain(|row| !row.is_empty());
        let next = next.unwrap_or(rows[r.min(rows.len() - 1)][0]);
        self.panes = rows;
        if id == self.active {
            self.open(next, cx);
        }
        cx.notify();
        Ok(())
    }

    /// Focuses the pane `to` of the focused one, if there is one.
    pub(super) fn focus_pane(&mut self, to: Direction, cx: &mut Context<Self>) {
        if let Some(id) = neighbour(&self.pane_rows(), self.active, to) {
            self.open(id, cx);
        }
    }

    /// The panes, laid out: the focused one whole, as a single chat is
    /// drawn, the others as their conversation and draft.
    pub(super) fn panes_view(&mut self, focused: AnyElement, cx: &mut Context<Self>) -> AnyElement {
        let rows = self.pane_rows();
        if rows.iter().flatten().count() < 2 {
            return focused;
        }
        let mut focused = Some(focused);
        let heights = self.heights(&rows);
        let count = rows.len();
        let rows = rows.into_iter().zip(heights).enumerate().flat_map(|(r, (row, height))| {
            let widths = self.widths(&row);
            let n = row.len();
            let cells = row
                .into_iter()
                .zip(widths)
                .enumerate()
                .flat_map(|(c, (id, width))| {
                    let is_focused = id == self.active;
                    let body = if is_focused { focused.take().unwrap_or_else(|| div().into_any_element()) } else { self.pane(id, cx) };
                    let title = self.chat(id).map(|c| c.title.clone()).unwrap_or_default();
                    let pane = share(div().id(("pane", id)), width)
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
                                .child(SharedString::from(title)),
                        )
                        .child(div().flex_1().min_h_0().flex().flex_col().child(body))
                        .when(!is_focused, |d| {
                            // A click anywhere in it focuses it.
                            d.on_mouse_down(
                                MouseButton::Left,
                                cx.listener(move |d, _, _, cx| d.focus_chat(id, cx)),
                            )
                        })
                        .into_any_element();
                    let after = (c + 1 < n).then(|| border(("pane-border", id), Border { row: r, col: c, down: false }));
                    std::iter::once(pane).chain(after)
                })
                .collect::<Vec<_>>();
            let row = share(div().id(("pane-row", r)), height)
                .min_h_0()
                .flex()
                .children(cells)
                .on_drag_move(cx.listener(move |d, e: &DragMoveEvent<Border>, _, cx| {
                    if !e.drag(cx).down && e.drag(cx).row == r {
                        d.drag_border(e, cx);
                    }
                }))
                .into_any_element();
            let under = (r + 1 < count).then(|| border(("row-border", r), Border { row: r, col: 0, down: true }));
            std::iter::once(row).chain(under)
        });
        let grid = div()
            .id("panes")
            .size_full()
            .flex()
            .flex_col()
            .children(rows)
            .on_drag_move(cx.listener(|d, e: &DragMoveEvent<Border>, _, cx| {
                if e.drag(cx).down {
                    d.drag_border(e, cx);
                }
            }));
        div().flex_1().min_h_0().flex().flex_col().p_1().child(grid).into_any_element()
    }

    /// "Close this pane?", while Ctrl+B x waits on y or n.
    pub(super) fn close_confirm(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let chat = self.confirm_close?;
        let title = self.chat(chat).map(|c| c.title.clone()).unwrap_or_default();
        let answer = |close: bool| {
            cx.listener(move |d: &mut Self, _, _, cx| {
                d.confirm_close = None;
                if close {
                    d.dispatch(Action::ClosePane { chat: Some(chat) }, cx);
                }
                cx.notify();
            })
        };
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
            .child(div().text_color(rgb(TEXT)).child(format!("Close the pane of \"{title}\"?")))
            .child(div().text_xs().text_color(rgb(MUTED)).child("The chat keeps its tab."))
            .child(
                div()
                    .flex()
                    .justify_end()
                    .gap_2()
                    .child(ui::chip("close-pane-no", "No (n)", false).on_click(answer(false)))
                    .child(ui::chip("close-pane-yes", "Close (y)", true).on_click(answer(true))),
            );
        Some(div().absolute().size_full().flex().items_center().justify_center().bg(gpui::black().opacity(0.3)).child(card).into_any_element())
    }

    /// A pane not focused: its conversation, todo list and draft.
    fn pane(&self, id: usize, cx: &mut Context<Self>) -> AnyElement {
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
        self.with_todo(id, main, cx)
    }
}

/// Weights as shares that sum to 1.
fn shares(weights: impl Iterator<Item = f32>) -> Vec<f32> {
    let weights: Vec<f32> = weights.collect();
    let sum: f32 = weights.iter().sum();
    weights.iter().map(|w| w / sum).collect()
}

/// Sets share `i` to `to`; the share after it, or before it when last,
/// gives or takes the difference, so the rest stay where they are.
fn reshare(shares: &mut [f32], i: usize, to: f32) {
    let Some(n) = (if i + 1 < shares.len() { Some(i + 1) } else { i.checked_sub(1) }) else { return };
    let pair = shares[i] + shares[n];
    let min = MIN_SHARE.min(pair / 2.);
    shares[i] = to.clamp(min, pair - min);
    shares[n] = pair - shares[i];
}

/// `d` takes `share` of its row or column's room.
fn share(mut d: gpui::Stateful<gpui::Div>, share: f32) -> gpui::Stateful<gpui::Div> {
    d.style().flex_grow = Some(share);
    d.flex_shrink().flex_basis(px(0.))
}

/// The strip between two panes, or two rows (`down`), dragged to resize them.
fn border(id: impl Into<ElementId>, b: Border) -> AnyElement {
    div()
        .id(id)
        .flex_none()
        .rounded_full()
        .when(b.down, |d| d.h(px(BORDER)).w_full().cursor(CursorStyle::ResizeUpDown))
        .when(!b.down, |d| d.w(px(BORDER)).h_full().cursor(CursorStyle::ResizeLeftRight))
        .hover(|s| s.bg(iris(0x44)))
        .on_drag(b, |_, _, _, cx| cx.new(|_| EmptyView))
        .into_any_element()
}

/// Where chat `id` is: its row and column.
fn position(rows: &[Vec<usize>], id: usize) -> Option<(usize, usize)> {
    rows.iter().enumerate().find_map(|(r, row)| row.iter().position(|&c| c == id).map(|c| (r, c)))
}

/// The pane `to` of chat `id`'s: along its row, or in the row above or
/// below at the nearest column.
fn neighbour(rows: &[Vec<usize>], id: usize, to: Direction) -> Option<usize> {
    let (r, c) = position(rows, id)?;
    let at = |r: usize| rows.get(r).map(|row| row[c.min(row.len() - 1)]);
    match to {
        Direction::Left => c.checked_sub(1).map(|c| rows[r][c]),
        Direction::Right => rows[r].get(c + 1).copied(),
        Direction::Up => r.checked_sub(1).and_then(at),
        Direction::Down => at(r + 1),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn panes_move_along_rows_and_between_them() {
        // 1 2
        // 3
        let rows = vec![vec![1, 2], vec![3]];
        assert_eq!(neighbour(&rows, 1, Direction::Right), Some(2));
        assert_eq!(neighbour(&rows, 2, Direction::Right), None);
        assert_eq!(neighbour(&rows, 2, Direction::Down), Some(3));
        assert_eq!(neighbour(&rows, 3, Direction::Up), Some(1));
        assert_eq!(neighbour(&rows, 1, Direction::Left), None);
        assert_eq!(position(&rows, 3), Some((1, 0)));
    }

    #[test]
    fn a_share_moves_against_its_neighbour_only() {
        let mut s = shares([1., 1., 2.].into_iter());
        assert_eq!(s, vec![0.25, 0.25, 0.5]);
        reshare(&mut s, 0, 0.4);
        assert!((s[0] - 0.4).abs() < 1e-6 && (s[1] - 0.1).abs() < 1e-6 && s[2] == 0.5);
        // Dragged past the neighbour: it keeps its minimum.
        reshare(&mut s, 0, 0.9);
        assert!((s[1] - MIN_SHARE).abs() < 1e-6 && s[2] == 0.5);
        // The last one trades with the one before it.
        reshare(&mut s, 2, 0.3);
        assert!((s[2] - 0.3).abs() < 1e-6 && (s.iter().sum::<f32>() - 1.).abs() < 1e-6);
    }
}
