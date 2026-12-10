use gpui::{
    AnyElement, App, HighlightStyle, SharedString, StyledText, Window, div, prelude::*, px, rgb,
};

use super::OnClick;
use crate::theme::*;

/// How the caret is drawn: a bar between characters, or a block on one.
#[derive(Clone, Copy, PartialEq)]
pub enum Caret {
    Bar,
    Block,
}

/// The message box: the text with its caret, a status label, tool buttons on
/// the left and a send button on the right.
#[derive(IntoElement)]
pub struct Composer {
    text: String,
    /// A byte offset into `text`.
    caret_at: usize,
    caret: Caret,
    placeholder: SharedString,
    status: SharedString,
    tools: Vec<AnyElement>,
    on_send: Option<OnClick>,
}

impl Composer {
    pub fn new(text: String, caret_at: usize, caret: Caret) -> Self {
        Self {
            text,
            caret_at,
            caret,
            placeholder: SharedString::default(),
            status: SharedString::default(),
            tools: Vec::new(),
            on_send: None,
        }
    }

    pub fn placeholder(mut self, text: impl Into<SharedString>) -> Self {
        self.placeholder = text.into();
        self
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

    /// The text with the caret drawn into it; the placeholder after a bar
    /// caret while there is no text.
    fn styled_text(&self) -> StyledText {
        let color = |c: u32| HighlightStyle { color: Some(rgb(c).into()), ..Default::default() };
        let (before, after) = self.text.split_at(self.caret_at);
        match self.caret {
            Caret::Bar => {
                let bar = "▏";
                let rest = if self.text.is_empty() { self.placeholder.as_ref() } else { after };
                let text = format!("{before}{bar}{rest}");
                let caret_end = before.len() + bar.len();
                let mut highlights = vec![(before.len()..caret_end, color(IRIS))];
                if self.text.is_empty() {
                    highlights.push((caret_end..text.len(), color(MUTED)));
                }
                StyledText::new(text).with_highlights(highlights)
            }
            Caret::Block => {
                // On the char under the caret, or a space past the end.
                let under = after.chars().next().map_or(0, char::len_utf8);
                let text = if under == 0 { format!("{} ", self.text) } else { self.text.clone() };
                let end = before.len() + under.max(1);
                let block = HighlightStyle {
                    color: Some(rgb(BASE).into()),
                    background_color: Some(rgb(TEXT).into()),
                    ..Default::default()
                };
                StyledText::new(text).with_highlights([(before.len()..end, block)])
            }
        }
    }
}

impl RenderOnce for Composer {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let ready = !self.text.trim().is_empty();
        let text = self.styled_text();
        let send = div()
            .id("send")
            .size(px(28.))
            .rounded_full()
            .flex()
            .items_center()
            .justify_center()
            .bg(rgb(if ready { IRIS } else { OVERLAY }))
            .text_color(rgb(if ready { BASE } else { MUTED }))
            .when(ready, |s| s.cursor_pointer())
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
                .child(div().min_h(px(40.)).text_sm().child(text))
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
