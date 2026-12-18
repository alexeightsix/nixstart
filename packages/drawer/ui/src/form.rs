//! Settings and controls: cards of rows, each with a badge or an icon, a
//! name, a line or two under it and a control on the right; switches,
//! buttons, section headings and tooltips. The control panel is made of
//! them, and the drawer's own settings page uses [`setting_row`].
//!
//! Icons are SVG paths, served by the app's own `AssetSource`.

use gpui::{Context, Div, ElementId, FontWeight, SharedString, Stateful, Svg, Window, div, prelude::*, px, rgb, svg};

use crate::theme::{BASE, FOAM, HIGHLIGHT, MUTED, OVERLAY, SUBTLE, SURFACE, TEXT, white};

/// An iOS-proportioned switch.
pub fn switch(id: impl Into<ElementId>, on: bool, enabled: bool) -> Stateful<Div> {
    div()
        .id(id)
        .flex()
        .flex_none()
        .items_center()
        .w(px(42.))
        .h(px(26.))
        .p(px(2.))
        .rounded_full()
        .bg(rgb(if on { FOAM } else { HIGHLIGHT }))
        .when(on, |d| d.justify_end())
        .when(enabled, |d| d.cursor_pointer())
        .when(!enabled, |d| d.opacity(0.4))
        .child(div().size(px(22.)).rounded_full().bg(rgb(TEXT)).shadow_sm())
}

/// A tinted capsule button.
pub fn button(id: impl Into<ElementId>, label: impl Into<SharedString>, enabled: bool) -> Stateful<Div> {
    div()
        .id(id)
        .flex_none()
        .px(px(14.))
        .py(px(5.))
        .rounded_full()
        .text_sm()
        .font_weight(FontWeight::SEMIBOLD)
        .bg(rgb(OVERLAY))
        .text_color(rgb(if enabled { FOAM } else { MUTED }))
        .when(enabled, |d| d.cursor_pointer().hover(|d| d.bg(rgb(HIGHLIGHT))))
        .when(!enabled, |d| d.opacity(0.6))
        .child(label.into())
}

/// An SVG icon from the app's assets, `size` px square, in `color`.
pub fn icon(path: &'static str, size: f32, color: u32) -> Svg {
    svg().path(path).size(px(size)).flex_none().text_color(rgb(color))
}

/// The round icon at the start of a row: filled with `tint` while the thing
/// it stands for is on, quiet grey otherwise.
pub fn badge(path: &'static str, on: bool, tint: u32) -> Div {
    div()
        .flex()
        .flex_none()
        .items_center()
        .justify_center()
        .size(px(34.))
        .rounded_full()
        .bg(rgb(if on { tint } else { OVERLAY }))
        .child(icon(path, 18., if on { BASE } else { SUBTLE }))
}

/// A section's heading: small, muted capitals.
pub fn heading(text: &str) -> Div {
    div()
        .px_1()
        .text_xs()
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(MUTED))
        .child(text.to_uppercase())
}

/// A rounded card that rows stack in.
pub fn card() -> Div {
    div()
        .flex()
        .flex_col()
        .rounded_xl()
        .bg(rgb(SURFACE))
        .border_1()
        .border_color(rgb(OVERLAY))
        .overflow_hidden()
}

/// Badge, name, up to two lines under it (each in its own colour), and a
/// control on the right.
pub fn row(badge: Div, name: impl Into<SharedString>, lines: Vec<(String, u32)>, control: impl IntoElement) -> Div {
    div()
        .flex()
        .items_center()
        .gap_3()
        .px_4()
        .py(px(10.))
        .child(badge)
        .child(
            div()
                .flex()
                .flex_col()
                .flex_1()
                .gap(px(1.))
                .child(div().font_weight(FontWeight::MEDIUM).text_color(rgb(TEXT)).child(name.into()))
                .children(lines.into_iter().map(|(text, color)| div().text_xs().text_color(rgb(color)).child(text))),
        )
        .child(control)
}

/// A setting inside a card, under its main row: smaller, with a hairline
/// above, and indented to line up with the row's text. `dim` greys it out.
pub fn sub_row(
    path: &'static str,
    title: impl Into<SharedString>,
    detail: impl Into<SharedString>,
    detail_color: u32,
    dim: bool,
    control: impl IntoElement,
) -> Div {
    div()
        .flex()
        .items_center()
        .gap_3()
        .ml(px(62.))
        .mr_4()
        .py(px(6.))
        .border_t_1()
        .border_color(rgb(OVERLAY))
        .when(dim, |d| d.opacity(0.45))
        .child(icon(path, 15., SUBTLE))
        .child(
            div()
                .flex()
                .flex_col()
                .flex_1()
                .line_height(px(18.))
                .child(div().text_sm().text_color(rgb(TEXT)).child(title.into()))
                .child(div().text_xs().line_height(px(15.)).text_color(rgb(detail_color)).child(detail.into())),
        )
        .child(control)
}

/// A label and its control on one line, with a hairline under it: a plain
/// settings list on the glass, as the drawer's settings page is.
pub fn setting_row(label: impl Into<SharedString>, control: impl IntoElement) -> Div {
    div()
        .flex()
        .items_center()
        .justify_between()
        .gap_4()
        .py_3()
        .border_b_1()
        .border_color(white(0x0a))
        .child(div().text_sm().text_color(rgb(TEXT)).child(label.into()))
        .child(control)
}

/// A tooltip: one or more lines of text. `.tooltip(|_, cx| cx.new(|_|
/// Tooltip(text)).into())` on any element.
pub struct Tooltip(pub SharedString);

impl Render for Tooltip {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .px_2()
            .py_1()
            .rounded_md()
            .bg(rgb(OVERLAY))
            .border_1()
            .border_color(rgb(HIGHLIGHT))
            .text_xs()
            .text_color(rgb(TEXT))
            .child(self.0.clone())
    }
}
