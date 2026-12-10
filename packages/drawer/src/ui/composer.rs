use gpui::{AnyElement, App, Window, div, prelude::*, px, rgb};

use super::{OnClick, TextField};
use crate::theme::*;

/// The message box: attached files, a text field, tool buttons on the left
/// and a send button on the right, lit while `ready`. Its border takes the
/// `accent` color (the editor's mode, say).
#[derive(IntoElement)]
pub struct Composer {
    field: TextField,
    ready: bool,
    busy: bool,
    files: Vec<AnyElement>,
    accent: Option<u32>,
    tools: Vec<AnyElement>,
    on_send: Option<OnClick>,
}

impl Composer {
    pub fn new(field: TextField, ready: bool) -> Self {
        Self {
            field,
            ready,
            busy: false,
            files: Vec::new(),
            accent: None,
            tools: Vec::new(),
            on_send: None,
        }
    }

    /// The agent is answering: the send button becomes a stop button and
    /// `on_send` is the stop.
    pub fn busy(mut self, busy: bool) -> Self {
        self.busy = busy;
        self
    }

    pub fn files(mut self, files: Vec<AnyElement>) -> Self {
        self.files = files;
        self
    }

    pub fn accent(mut self, color: u32) -> Self {
        self.accent = Some(color);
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
        // While the agent works, a written prompt is sent (it joins the turn); an empty one stops it.
        let stops = self.busy && !self.ready;
        let lit = self.ready || self.busy;
        let send = div()
            .id("send")
            .size(px(26.))
            .rounded_full()
            .flex()
            .items_center()
            .justify_center()
            .font_family(MONO)
            .bg(if lit { rgb(IRIS).into() } else { white(0x12) })
            .text_color(rgb(if lit { BASE } else { MUTED }))
            .when(lit, |s| s.cursor_pointer())
            .when_some(self.on_send, |s, on_send| s.on_click(move |_, window, cx| on_send(window, cx)))
            .child(if stops { "󰓛" } else { "󰁝" });

        div().px_3().pb_3().pt_1().child(
            div()
                .flex()
                .flex_col()
                .gap_2()
                .p_3()
                .rounded_2xl()
                .border_1()
                .border_color(match self.accent {
                    Some(color) => gpui::rgba(color << 8 | 0x99),
                    None => white(0x14),
                })
                .bg(white(0x0a))
                .when(!self.files.is_empty(), |d| d.child(div().flex().flex_wrap().gap_1().children(self.files)))
                .child(div().font_family(MONO).text_sm().child(self.field))
                .child(
                    div()
                        .flex()
                        .items_end()
                        .gap_1()
                        // A narrow drawer wraps the tools onto more lines rather than overflowing.
                        .child(div().flex_1().min_w_0().flex().flex_wrap().items_center().gap_1().children(self.tools))
                        .child(div().flex_none().child(send)),
                ),
        )
    }
}
