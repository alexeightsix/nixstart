use gpui::{SharedString, div, prelude::*, rgb};

use super::OnClick;
use crate::theme::*;

/// A list of choices with the current one marked, each calling its handler.
pub fn menu(title: impl Into<SharedString>, items: Vec<(SharedString, bool, OnClick)>) -> impl IntoElement {
    let items = items.into_iter().enumerate().map(|(i, (label, current, handler))| {
        div()
            .id(("menu-item", i))
            .flex()
            .items_center()
            .gap_2()
            .px_3()
            .py_1()
            .rounded_lg()
            .text_sm()
            .cursor_pointer()
            .when(current, |d| d.bg(white(0x12)))
            .hover(|d| d.bg(white(0x0c)))
            .on_click(move |_, window, cx| handler(window, cx))
            .child(div().w_4().font_family(MONO).text_color(rgb(IRIS)).child(if current { "󰄬" } else { "" }))
            .child(label)
    });
    div()
        .id("menu")
        .mx_3()
        .mb_1()
        .p_1()
        .max_h_64()
        .overflow_y_scroll()
        .flex()
        .flex_col()
        .rounded_xl()
        .border_1()
        .border_color(white(0x14))
        .bg(glass())
        .child(div().px_3().pt_1().pb_0p5().text_xs().text_color(rgb(MUTED)).child(title.into()))
        .children(items)
}
