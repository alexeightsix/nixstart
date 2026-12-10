use std::path::PathBuf;

use gpui::{Div, ElementId, ObjectFit, Pixels, SharedString, Stateful, StyledImage, div, img, prelude::*, px, rgb};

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

/// A chip with an icon in front of its label.
pub fn icon_chip(id: impl Into<ElementId>, icon: &'static str, label: impl Into<SharedString>, selected: bool) -> Stateful<Div> {
    div()
        .id(id)
        .flex()
        .flex_none()
        .items_center()
        .gap_1p5()
        .px_2p5()
        .py_1()
        .rounded_full()
        .when(selected, |s| s.bg(white(0x1c)))
        .text_xs()
        .text_color(rgb(if selected { TEXT } else { MUTED }))
        .cursor_pointer()
        .hover(|s| s.text_color(rgb(TEXT)))
        .child(div().font_family(MONO).child(icon))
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

/// How full something is: a short bar, iris, then gold past 70% and love
/// past 90%, with `label` beside it.
pub fn meter(fraction: f32, label: impl Into<SharedString>) -> Div {
    let fraction = fraction.clamp(0., 1.);
    let color = if fraction > 0.9 { LOVE } else if fraction > 0.7 { GOLD } else { IRIS };
    div()
        .flex()
        .flex_none()
        .items_center()
        .gap_1p5()
        .child(
            div()
                .w(px(36.))
                .h(px(4.))
                .rounded_full()
                .bg(white(0x18))
                .child(div().h_full().w(px(36. * fraction)).rounded_full().bg(rgb(color))),
        )
        .child(div().text_xs().text_color(rgb(MUTED)).child(label.into()))
}

/// An image file as a rounded square `size` across, cropped to fill it,
/// with a remove button in its corner when `on_remove`.
pub fn thumbnail(
    id: impl Into<ElementId>,
    path: PathBuf,
    size: Pixels,
    on_remove: Option<super::OnClick>,
) -> Stateful<Div> {
    div()
        .id(id)
        .relative()
        .flex_none()
        .size(size)
        .rounded_lg()
        .overflow_hidden()
        .border_1()
        .border_color(white(0x18))
        .bg(white(0x0a))
        .child(
            img(path)
                .size_full()
                .object_fit(ObjectFit::Cover)
                // A file that cannot be read shows the file glyph instead.
                .with_fallback(|| {
                    div()
                        .size_full()
                        .flex()
                        .items_center()
                        .justify_center()
                        .font_family(MONO)
                        .text_color(rgb(MUTED))
                        .child("󰋩")
                        .into_any_element()
                }),
        )
        .when_some(on_remove, |thumb, on_remove| {
            thumb.child(
                div().absolute().top(px(3.)).right(px(3.)).child(
                    icon_button("remove", "󰅖")
                        .size(px(18.))
                        .text_xs()
                        .bg(glass())
                        .text_color(rgb(TEXT))
                        .on_click(move |_, window, cx| on_remove(window, cx)),
                ),
            )
        })
}
