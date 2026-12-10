use gpui::{App, HighlightStyle, SharedString, StyledText, Window, prelude::*, rgb};

use crate::theme::*;

/// How the caret is drawn: a bar between characters, or a block on one.
#[derive(Clone, Copy, PartialEq)]
pub enum Caret {
    Bar,
    Block,
}

/// Text being edited, with its caret drawn in. Input is the caller's: this
/// only shows the text, the caret and, while empty, the placeholder.
#[derive(IntoElement)]
pub struct TextField {
    text: String,
    /// A byte offset into `text`.
    caret_at: usize,
    caret: Caret,
    placeholder: SharedString,
}

impl TextField {
    pub fn new(text: String, caret_at: usize, caret: Caret) -> Self {
        Self { text, caret_at, caret, placeholder: SharedString::default() }
    }

    pub fn placeholder(mut self, text: impl Into<SharedString>) -> Self {
        self.placeholder = text.into();
        self
    }
}

fn colored(color: u32) -> HighlightStyle {
    HighlightStyle { color: Some(rgb(color).into()), ..Default::default() }
}

impl RenderOnce for TextField {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let (before, after) = self.text.split_at(self.caret_at);
        match self.caret {
            Caret::Bar => {
                let bar = "▏";
                let rest = if self.text.is_empty() { self.placeholder.as_ref() } else { after };
                let text = format!("{before}{bar}{rest}");
                let caret_end = before.len() + bar.len();
                let mut highlights = vec![(before.len()..caret_end, colored(IRIS))];
                if self.text.is_empty() {
                    highlights.push((caret_end..text.len(), colored(MUTED)));
                }
                StyledText::new(text).with_highlights(highlights)
            }
            Caret::Block => {
                // On the char under the caret, or a space past the end.
                let under = after.chars().next().map_or(0, char::len_utf8);
                let text = if under == 0 { format!("{} ", self.text) } else { self.text.clone() };
                let block = HighlightStyle {
                    color: Some(rgb(BASE).into()),
                    background_color: Some(rgb(TEXT).into()),
                    ..Default::default()
                };
                StyledText::new(text).with_highlights([(before.len()..before.len() + under.max(1), block)])
            }
        }
    }
}
