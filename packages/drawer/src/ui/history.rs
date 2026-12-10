use gpui::{AnyElement, App, ElementId, SharedString, Window, div, prelude::*, rgb};

use super::{OnClick, icon_button};
use crate::theme::*;

/// One past conversation: its title (or anything standing in for it, such
/// as a text field while renaming), a detail line, and actions.
#[derive(IntoElement)]
pub struct HistoryRow {
    id: ElementId,
    title: AnyElement,
    detail: SharedString,
    current: bool,
    on_open: Option<OnClick>,
    on_rename: Option<OnClick>,
    on_delete: Option<OnClick>,
}

impl HistoryRow {
    pub fn new(id: impl Into<ElementId>, title: impl IntoElement, detail: impl Into<SharedString>) -> Self {
        Self {
            id: id.into(),
            title: title.into_any_element(),
            detail: detail.into(),
            current: false,
            on_open: None,
            on_rename: None,
            on_delete: None,
        }
    }

    pub fn current(mut self, current: bool) -> Self {
        self.current = current;
        self
    }

    pub fn on_open(mut self, handler: OnClick) -> Self {
        self.on_open = Some(handler);
        self
    }

    pub fn on_rename(mut self, handler: OnClick) -> Self {
        self.on_rename = Some(handler);
        self
    }

    pub fn on_delete(mut self, handler: OnClick) -> Self {
        self.on_delete = Some(handler);
        self
    }
}

/// An action button that does not also open the row under it.
fn action(id: &'static str, glyph: &'static str, handler: OnClick) -> impl IntoElement {
    icon_button(id, glyph).on_click(move |e, window, cx| {
        cx.stop_propagation();
        handler(e, window, cx);
    })
}

impl RenderOnce for HistoryRow {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        div()
            .id(self.id)
            .flex()
            .items_center()
            .gap_2()
            .px_3()
            .py_2()
            .rounded_md()
            .bg(rgb(if self.current { OVERLAY } else { SURFACE }))
            .cursor_pointer()
            .hover(|s| s.bg(rgb(OVERLAY)))
            .when_some(self.on_open, |row, on_open| row.on_click(on_open))
            .child(
                div()
                    .flex_1()
                    .flex()
                    .flex_col()
                    .overflow_hidden()
                    .child(div().text_sm().truncate().child(self.title))
                    .child(div().text_xs().text_color(rgb(MUTED)).child(self.detail)),
            )
            .children(self.on_rename.map(|h| action("rename", "󰏫", h)))
            .children(self.on_delete.map(|h| action("delete", "󰆴", h)))
    }
}
