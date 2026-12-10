use gpui::{AnyElement, App, ElementId, SharedString, Window, div, prelude::*, rgb, transparent_black};

use super::{OnClick, icon_button};
use crate::theme::*;

/// One past conversation: its title (or anything standing in for it, such
/// as a text field while renaming), a detail line, and action buttons.
#[derive(IntoElement)]
pub struct HistoryRow {
    id: ElementId,
    title: AnyElement,
    detail: SharedString,
    current: bool,
    on_open: Option<OnClick>,
    actions: Vec<(&'static str, &'static str, bool, OnClick)>,
}

impl HistoryRow {
    pub fn new(id: impl Into<ElementId>, title: impl IntoElement, detail: impl Into<SharedString>) -> Self {
        Self {
            id: id.into(),
            title: title.into_any_element(),
            detail: detail.into(),
            current: false,
            on_open: None,
            actions: Vec::new(),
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

    /// A button at the end of the row; a `lit` one stays visible and tinted.
    pub fn action(mut self, id: &'static str, glyph: &'static str, lit: bool, handler: OnClick) -> Self {
        self.actions.push((id, glyph, lit, handler));
        self
    }
}

impl RenderOnce for HistoryRow {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let group = SharedString::from(format!("{:?}", self.id));
        let actions = self.actions.into_iter().map(|(id, glyph, lit, handler)| {
            icon_button(id, glyph)
                .when(lit, |b| b.text_color(rgb(IRIS)))
                // Shown on hover, like Finder's sidebar, unless lit.
                .when(!lit, |b| {
                    b.text_color(transparent_black()).group_hover(group.clone(), |s| s.text_color(rgb(SUBTLE)))
                })
                .on_click(move |_, window, cx| {
                    // Not also an open of the row under it.
                    cx.stop_propagation();
                    handler(window, cx);
                })
        });
        div()
            .id(self.id)
            .group(group.clone())
            .flex()
            .items_center()
            .gap_1()
            .px_3()
            .py_2()
            .rounded_xl()
            .when(self.current, |r| r.bg(white(0x12)))
            .cursor_pointer()
            .hover(|s| s.bg(white(0x0c)))
            .when_some(self.on_open, |row, on_open| row.on_click(move |_, window, cx| on_open(window, cx)))
            .child(
                div()
                    .flex_1()
                    .flex()
                    .flex_col()
                    .gap_0p5()
                    .overflow_hidden()
                    .child(div().text_sm().truncate().child(self.title))
                    .child(div().text_xs().text_color(rgb(MUTED)).child(self.detail)),
            )
            .children(actions)
    }
}
