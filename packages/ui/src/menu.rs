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

/// A row of a context menu: an icon in its colour, a label, a quiet hint at
/// the right (a key, or the chevron of a row that opens a page).
pub struct MenuItem {
    pub icon: &'static str,
    pub color: u32,
    pub label: SharedString,
    pub hint: &'static str,
    pub on_click: OnClick,
}

/// A right-click menu: its rows in groups, a line between them. Empty groups
/// leave no line.
pub fn context_menu(groups: Vec<Vec<MenuItem>>) -> impl IntoElement {
    let groups = groups.into_iter().filter(|g| !g.is_empty()).enumerate().map(|(g, items)| {
        let rows = items.into_iter().enumerate().map(move |(i, MenuItem { icon, color, label, hint, on_click })| {
            div()
                .id(("context-item", g * 100 + i))
                .flex()
                .items_center()
                .gap_2p5()
                .px_2()
                .py_1()
                .rounded_md()
                .text_sm()
                .cursor_pointer()
                .hover(|d| d.bg(iris(0x33)))
                .on_click(move |_, window, cx| on_click(window, cx))
                .child(crate::chip_glyph(icon).w(gpui::rems(1.)).text_color(rgb(color)))
                .child(div().flex_1().child(label))
                .child(div().pl_4().font_family(MONO).text_xs().text_color(rgb(MUTED)).child(hint))
        });
        div().flex().flex_col().when(g > 0, |d| d.mt_1().pt_1().border_t_1().border_color(white(0x12))).children(rows)
    });
    div()
        .id("context-menu")
        .min_w(gpui::px(200.))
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
        .children(groups)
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
