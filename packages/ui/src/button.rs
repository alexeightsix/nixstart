use std::path::PathBuf;

use gpui::{Div, ElementId, ObjectFit, Pixels, SharedString, Stateful, StyledImage, div, img, prelude::*, px, rems, rgb};

use crate::{OnClick, theme::*};

/// A tooltip on hover, for every part that shows only a glyph: what it
/// does, and its key if it has one (`.tip("History")`, `.tip("Search  Ctrl+F")`).
pub trait Tip: StatefulInteractiveElement + Sized {
    fn tip(self, text: impl Into<SharedString>) -> Self {
        let text = text.into();
        self.tooltip(move |_, cx| cx.new(|_| crate::Tooltip(text.clone())).into())
    }
}

impl<E: StatefulInteractiveElement> Tip for E {}

/// A round icon button that only shows its fill on hover. The caller adds
/// `.on_click`, and a `.tip`.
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

/// An icon button that stays lit while `on`, such as one showing a panel.
pub fn icon_toggle(id: impl Into<ElementId>, glyph: &'static str, on: bool) -> Stateful<Div> {
    icon_button(id, glyph).when(on, |b| b.bg(white(0x16)).text_color(rgb(TEXT)))
}

/// A small icon button, such as one removing a file or closing a tab.
pub(crate) fn small_icon_button(id: impl Into<ElementId>, glyph: &'static str) -> Stateful<Div> {
    icon_button(id, glyph).size(px(18.)).text_xs()
}

/// What chips share: rounded, lit while `selected`, brighter on hover.
fn chip_base(id: impl Into<ElementId>, selected: bool) -> Stateful<Div> {
    div()
        .id(id)
        .flex_none()
        .rounded_full()
        .when(selected, |s| s.bg(white(0x1c)))
        .text_xs()
        .text_color(rgb(if selected { TEXT } else { MUTED }))
        .cursor_pointer()
        .hover(|s| s.text_color(rgb(TEXT)))
}

/// One choice in a row of them, lit while current. The caller adds
/// `.on_click`.
pub fn chip(id: impl Into<ElementId>, label: impl Into<SharedString>, selected: bool) -> Stateful<Div> {
    chip_base(id, selected).px_2().py_0p5().child(label.into())
}

/// A Nerd Font icon at chip size. Its glyphs draw up to half again wider than
/// they advance, so the box is as wide as they draw, or the label runs into them.
pub fn chip_glyph(icon: &'static str) -> Div {
    div().flex_none().w(rems(0.75)).font_family(MONO).child(icon)
}

/// A chip with an icon (`chip_glyph`) in front of its label.
pub fn icon_chip(id: impl Into<ElementId>, icon: impl IntoElement, label: impl Into<SharedString>, selected: bool) -> Stateful<Div> {
    chip_base(id, selected)
        .flex()
        .items_center()
        .gap_1p5()
        .px_2p5()
        .py_1()
        .child(icon)
        .child(label.into())
}

/// An icon chip that opens a menu or a picker: faintly filled, lit while
/// `open`, and brighter on hover while `enabled`. The caller adds
/// `.on_click`.
pub fn menu_chip(
    id: impl Into<ElementId>,
    icon: &'static str,
    label: impl Into<SharedString>,
    open: bool,
    enabled: bool,
) -> Stateful<Div> {
    icon_chip(id, chip_glyph(icon), label, open)
        .when(!open, |c| c.bg(white(0x08)))
        .when(enabled, |c| c.hover(|c| c.bg(white(0x12)).text_color(rgb(TEXT))))
        .when(!enabled, |c| c.cursor_default())
}

/// A rounded text button, filled iris when `primary`.
pub fn pill(id: impl Into<ElementId>, label: impl Into<SharedString>, primary: bool, handler: OnClick) -> Stateful<Div> {
    div()
        .id(id)
        .px_3()
        .py_1()
        .rounded_full()
        .font_family(FONT)
        .text_xs()
        .cursor_pointer()
        .when(primary, |b| b.bg(rgb(IRIS)).text_color(rgb(BASE)))
        .when(!primary, |b| b.bg(white(0x14)).text_color(rgb(TEXT)).hover(|s| s.bg(white(0x1e))))
        .on_click(move |_, window, cx| handler(window, cx))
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
    on_remove: Option<OnClick>,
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
                small_icon_button("remove", "󰅖").tip("Remove").on_click(move |_, window, cx| on_remove(window, cx)),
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
    on_remove: Option<OnClick>,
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
                    small_icon_button("remove", "󰅖")
                        .tip("Remove")
                        .bg(glass())
                        .text_color(rgb(TEXT))
                        .on_click(move |_, window, cx| on_remove(window, cx)),
                ),
            )
        })
}
