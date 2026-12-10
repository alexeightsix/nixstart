use gpui::{Div, ElementId, SharedString, Stateful, div, prelude::*, px, rgb};

use crate::theme::*;

/// A square icon button. The caller adds `.on_click`.
pub fn icon_button(id: impl Into<ElementId>, glyph: &'static str) -> Stateful<Div> {
    div()
        .id(id)
        .size(px(28.))
        .flex_none()
        .rounded_md()
        .flex()
        .items_center()
        .justify_center()
        .text_color(rgb(SUBTLE))
        .cursor_pointer()
        .hover(|s| s.bg(rgb(OVERLAY)).text_color(rgb(TEXT)))
        .child(glyph)
}

/// A small text button, highlighted while it is the current choice. The
/// caller adds `.on_click`.
pub fn chip(id: impl Into<ElementId>, label: impl Into<SharedString>, selected: bool) -> Stateful<Div> {
    let (bg, fg) = if selected { (HIGHLIGHT, TEXT) } else { (OVERLAY, SUBTLE) };
    div()
        .id(id)
        .flex_none()
        .px_2()
        .py_0p5()
        .rounded_md()
        .bg(rgb(bg))
        .text_xs()
        .text_color(rgb(fg))
        .cursor_pointer()
        .hover(|s| s.text_color(rgb(TEXT)))
        .child(label.into())
}
