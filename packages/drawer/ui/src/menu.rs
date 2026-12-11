use gpui::{SharedString, div, prelude::*, rgb};

use crate::{OnClick, theme::*};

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

/// A right-click menu: actions with an optional key hint, each closing it.
pub fn context_menu(items: Vec<(SharedString, &'static str, OnClick)>) -> impl IntoElement {
    let items = items.into_iter().enumerate().map(|(i, (label, hint, handler))| {
        div()
            .id(("context-item", i))
            .flex()
            .items_center()
            .justify_between()
            .gap_6()
            .px_3()
            .py_1()
            .rounded_md()
            .text_sm()
            .cursor_pointer()
            .hover(|d| d.bg(iris(0x33)))
            .on_click(move |_, window, cx| handler(window, cx))
            .child(label)
            .child(div().text_xs().text_color(rgb(MUTED)).child(hint))
    });
    div()
        .id("context-menu")
        .min_w(gpui::px(180.))
        .p_1()
        .flex()
        .flex_col()
        .rounded_lg()
        .border_1()
        .border_color(white(0x18))
        .bg(rgb(OVERLAY))
        .shadow_lg()
        .font_family(FONT)
        .text_color(rgb(TEXT))
        // Clicks on the menu are its own, not the backdrop's that closes it.
        .on_mouse_down(gpui::MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .children(items)
}

/// A short note floating over the window, such as "Copied".
pub fn toast(text: impl Into<SharedString>) -> impl IntoElement {
    div()
        .flex()
        .items_center()
        .gap_2()
        .px_3()
        .py_1p5()
        .rounded_xl()
        .border_1()
        .border_color(white(0x14))
        .bg(glass())
        .text_sm()
        .child(div().font_family(MONO).text_color(rgb(FOAM)).child("󰄬"))
        .child(text.into())
}
