use gpui::{Div, ElementId, SharedString, Stateful, div, prelude::*, px, rgb};

use crate::theme::*;

/// A round icon button that only shows its fill on hover. The caller adds
/// `.on_click`.
pub fn icon_button(id: impl Into<ElementId>, glyph: &'static str) -> Stateful<Div> {
    div()
        .id(id)
        .size(px(26.))
        .flex_none()
        .rounded_full()
        .flex()
        .items_center()
        .justify_center()
        .font_family(MONO)
        .text_sm()
        .text_color(rgb(SUBTLE))
        .cursor_pointer()
        .hover(|s| s.bg(white(0x14)).text_color(rgb(TEXT)))
        .child(glyph)
}

/// One choice in a row of them, lit while current. The caller adds
/// `.on_click`.
pub fn chip(id: impl Into<ElementId>, label: impl Into<SharedString>, selected: bool) -> Stateful<Div> {
    div()
        .id(id)
        .flex_none()
        .px_2()
        .py_0p5()
        .rounded_full()
        .when(selected, |s| s.bg(white(0x1c)))
        .text_xs()
        .text_color(rgb(if selected { TEXT } else { MUTED }))
        .cursor_pointer()
        .hover(|s| s.text_color(rgb(TEXT)))
        .child(label.into())
}

/// Chips side by side in one rounded track, like a segmented control.
pub fn segmented(chips: impl IntoIterator<Item = Stateful<Div>>) -> Div {
    div().flex().flex_none().p_0p5().gap_0p5().rounded_full().bg(white(0x0a)).children(chips)
}

/// A file's name in a small pill, with a remove button when `on_remove`.
pub fn file_chip(
    id: impl Into<ElementId>,
    name: impl Into<SharedString>,
    on_remove: Option<super::OnClick>,
) -> Stateful<Div> {
    div()
        .id(id)
        .flex()
        .flex_none()
        .max_w(px(220.))
        .items_center()
        .gap_1p5()
        .pl_2()
        .pr(px(if on_remove.is_some() { 2. } else { 8. }))
        .py_0p5()
        .rounded_full()
        .bg(white(0x12))
        .text_xs()
        .child(div().font_family(MONO).text_color(rgb(FOAM)).child("󰈙"))
        .child(div().truncate().child(name.into()))
        .when_some(on_remove, |chip, on_remove| {
            chip.child(
                icon_button("remove", "󰅖")
                    .size(px(18.))
                    .text_xs()
                    .on_click(move |_, window, cx| on_remove(window, cx)),
            )
        })
}
