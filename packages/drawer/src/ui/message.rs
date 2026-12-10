use gpui::{AnyElement, ElementId, SharedString, div, prelude::*, px, relative, rgb, rgba, transparent_black};

use super::{OnClick, icon_button};
use crate::theme::*;

/// The person's message: a tinted bubble on the right, with any attached
/// files above the text.
pub fn user_bubble(text: impl Into<SharedString>, files: Vec<AnyElement>) -> impl IntoElement {
    let text = text.into();
    div().flex().justify_end().child(
        div()
            .max_w(relative(0.85))
            .flex()
            .flex_col()
            .items_end()
            .gap_1p5()
            .when(!files.is_empty(), |d| d.child(div().flex().flex_wrap().justify_end().gap_1().children(files)))
            .when(!text.is_empty(), |d| {
                d.child(
                    div()
                        .px_3p5()
                        .py_2()
                        .rounded_2xl()
                        .bg(iris(0x2e))
                        .text_sm()
                        .line_height(relative(1.45))
                        .child(text),
                )
            }),
    )
}

/// The agent's reply: plain text on the left, no bubble.
pub fn agent_text(text: impl Into<SharedString>) -> impl IntoElement {
    div().text_sm().line_height(relative(1.55)).child(text.into())
}

/// Something that went wrong, in the conversation's flow.
pub fn error_text(text: impl Into<SharedString>) -> impl IntoElement {
    div()
        .flex()
        .gap_2()
        .px_3()
        .py_2()
        .rounded_xl()
        .bg(rgba(LOVE << 8 | 0x1a))
        .text_sm()
        .text_color(rgb(LOVE))
        .child(div().font_family(MONO).child("󰀦"))
        .child(div().flex_1().child(text.into()))
}

/// Shown while the agent works and nothing has come back yet.
pub fn thinking() -> impl IntoElement {
    div().text_sm().text_color(rgb(MUTED)).child("Thinking…")
}

/// A tool the agent ran: its name, its input on one line, and a summary.
/// With `approval` (allow, deny) it is waiting on the user: it shows the
/// whole input and the two buttons.
pub fn tool_call(
    name: impl Into<SharedString>,
    input: impl Into<SharedString>,
    result: impl Into<SharedString>,
    approval: Option<(OnClick, OnClick)>,
) -> impl IntoElement {
    let waiting = approval.is_some();
    let button = |id: &'static str, label: &'static str, primary: bool, handler: OnClick| {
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
            .child(label)
    };
    div()
        .flex()
        .flex_col()
        .gap_1()
        .px_3()
        .py_2()
        .rounded_xl()
        .bg(white(0x08))
        .when(waiting, |card| card.border_1().border_color(iris(0x66)))
        .font_family(MONO)
        .text_xs()
        .child({
            let input = input.into();
            let header = div().flex().gap_2().text_color(rgb(FOAM)).child("󰆍").child(name.into());
            if waiting {
                // All of it, wrapped on lines of its own, so the user sees what they allow.
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .child(header)
                    .child(div().w_full().text_color(rgb(TEXT)).child(input))
            } else {
                // min_w_0 lets the input shrink, and so truncate, inside the row.
                div().child(header.child(div().flex_1().min_w_0().text_color(rgb(SUBTLE)).truncate().child(input)))
            }
        })
        .child(match approval {
            Some((allow, deny)) => div()
                .flex()
                .items_center()
                .gap_2()
                .pt_1()
                .child(div().flex_1().font_family(FONT).text_color(rgb(IRIS)).child("Allow this?"))
                .child(button("deny", "Deny", false, deny))
                .child(button("allow", "Allow", true, allow)),
            None => {
                let result = result.into();
                let result = if result.is_empty() { "running…".into() } else { result };
                div().text_color(rgb(MUTED)).truncate().child(format!("└ {result}"))
            }
        })
}

/// `child` with a copy button over its top-right corner, shown on hover.
pub fn copyable(id: impl Into<ElementId>, child: impl IntoElement, on_copy: OnClick) -> impl IntoElement {
    let id = id.into();
    let group = SharedString::from(format!("{id:?}"));
    div().id(id).group(group.clone()).relative().child(child).child(
        div().absolute().top(px(-12.)).right(px(-4.)).child(
            icon_button("copy", "󰆏")
                .size(px(22.))
                .text_xs()
                .text_color(transparent_black())
                .group_hover(group, |s| s.bg(glass()).text_color(rgb(SUBTLE)))
                .on_click(move |_, window, cx| on_copy(window, cx)),
        ),
    )
}
