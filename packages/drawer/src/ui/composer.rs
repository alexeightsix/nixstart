use gpui::{AnyElement, App, SharedString, Window, div, prelude::*, px, rgb};

use super::{OnClick, TextField};
use crate::theme::*;

/// The message box: a text field, a status label, tool buttons on the left
/// and a send button on the right, lit while `ready`.
#[derive(IntoElement)]
pub struct Composer {
    field: TextField,
    ready: bool,
    status: SharedString,
    tools: Vec<AnyElement>,
    on_send: Option<OnClick>,
}

impl Composer {
    pub fn new(field: TextField, ready: bool) -> Self {
        Self { field, ready, status: SharedString::default(), tools: Vec::new(), on_send: None }
    }

    pub fn status(mut self, text: impl Into<SharedString>) -> Self {
        self.status = text.into();
        self
    }

    pub fn tool(mut self, element: impl IntoElement) -> Self {
        self.tools.push(element.into_any_element());
        self
    }

    pub fn on_send(mut self, handler: OnClick) -> Self {
        self.on_send = Some(handler);
        self
    }
}

impl RenderOnce for Composer {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let send = div()
            .id("send")
            .size(px(28.))
            .rounded_full()
            .flex()
            .items_center()
            .justify_center()
            .bg(rgb(if self.ready { IRIS } else { OVERLAY }))
            .text_color(rgb(if self.ready { BASE } else { MUTED }))
            .when(self.ready, |s| s.cursor_pointer())
            .when_some(self.on_send, |s, on_send| s.on_click(on_send))
            .child("󰁝");

        div().px_4().pb_4().pt_2().child(
            div()
                .flex()
                .flex_col()
                .gap_2()
                .p_3()
                .rounded_lg()
                .border_1()
                .border_color(rgb(HIGHLIGHT))
                .bg(rgb(BASE))
                .child(div().min_h(px(40.)).text_sm().child(self.field))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap_2()
                        .children(self.tools)
                        .child(div().flex_1())
                        .child(div().text_xs().text_color(rgb(MUTED)).child(self.status))
                        .child(send),
                ),
        )
    }
}
