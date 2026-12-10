use gpui::{AnyElement, ScrollHandle, SharedString, div, prelude::*, relative, rgb};

use crate::theme::*;

/// A scrolling column of messages, or `empty` when there are none.
pub fn message_list(
    id: &'static str,
    scroll: &ScrollHandle,
    messages: Vec<AnyElement>,
    empty: AnyElement,
) -> impl IntoElement {
    let list = div()
        .id(id)
        .flex_1()
        .overflow_y_scroll()
        .track_scroll(scroll)
        .flex()
        .flex_col()
        .gap_4()
        .p_5();
    if messages.is_empty() { list.child(empty) } else { list.children(messages) }
}

/// Centred, quiet text for a list with nothing in it.
pub fn empty_state(text: impl Into<SharedString>) -> impl IntoElement {
    div()
        .flex_1()
        .flex()
        .items_center()
        .justify_center()
        .text_sm()
        .text_color(rgb(MUTED))
        .child(text.into())
}

/// The person's message: a bubble on the right.
pub fn user_bubble(text: impl Into<SharedString>) -> impl IntoElement {
    div().flex().justify_end().child(
        div()
            .max_w(relative(0.85))
            .px_3()
            .py_2()
            .rounded_lg()
            .bg(rgb(HIGHLIGHT))
            .text_sm()
            .child(text.into()),
    )
}

/// The agent's reply: plain text on the left, no bubble.
pub fn agent_text(text: impl Into<SharedString>) -> impl IntoElement {
    div().text_sm().line_height(relative(1.5)).child(text.into())
}

/// A tool the agent ran: its name, its input on one line, and a summary.
pub fn tool_call(
    name: impl Into<SharedString>,
    input: impl Into<SharedString>,
    result: impl Into<SharedString>,
) -> impl IntoElement {
    div()
        .flex()
        .flex_col()
        .gap_1()
        .px_3()
        .py_2()
        .rounded_md()
        .border_1()
        .border_color(rgb(HIGHLIGHT))
        .bg(rgb(BASE))
        .text_xs()
        .child(
            div()
                .flex()
                .gap_2()
                .text_color(rgb(FOAM))
                .child("󰆍")
                .child(name.into())
                .child(div().flex_1().text_color(rgb(SUBTLE)).truncate().child(input.into())),
        )
        .child(div().text_color(rgb(MUTED)).child(format!("└ {}", result.into())))
}
