use std::ops::Range;

use gpui::{App, HighlightStyle, Rems, ScrollHandle, SharedString, StyledText, Window, div, prelude::*, rgb};

use crate::theme::*;

/// How the caret is drawn: a bar between characters, or a block on one.
#[derive(Clone, Copy, PartialEq)]
pub enum Caret {
    Bar,
    Block,
}

/// Text being edited, with its caret and selection drawn in. Input is the
/// caller's: this only shows the text, the caret, the selection and, while
/// empty, the placeholder.
#[derive(IntoElement)]
pub struct TextField {
    text: String,
    /// Byte offsets into `text`.
    caret_at: usize,
    selection: Option<Range<usize>>,
    caret: Caret,
    /// The caret's color, and the selection's.
    color: u32,
    placeholder: SharedString,
    /// A fixed height to scroll within, one item per line.
    scroll: Option<(ScrollHandle, Rems)>,
}

impl TextField {
    pub fn new(text: String, caret_at: usize, caret: Caret) -> Self {
        let caret_at = floor_char_boundary(&text, caret_at);
        Self { text, caret_at, selection: None, caret, color: IRIS, placeholder: SharedString::default(), scroll: None }
    }

    pub fn color(mut self, color: u32) -> Self {
        self.color = color;
        self
    }

    pub fn selection(mut self, selection: Option<Range<usize>>) -> Self {
        self.selection = selection.map(|r| {
            floor_char_boundary(&self.text, r.start)..floor_char_boundary(&self.text, r.end)
        });
        self
    }

    /// Keeps to `height`, scrolling with `handle`: scroll to item N to
    /// show line N.
    pub fn scroll(mut self, handle: &ScrollHandle, height: Rems) -> Self {
        self.scroll = Some((handle.clone(), height));
        self
    }

    pub fn placeholder(mut self, text: impl Into<SharedString>) -> Self {
        self.placeholder = text.into();
        self
    }

    /// The text to draw and its highlights, in order and not overlapping.
    fn layout(self) -> (String, Vec<(Range<usize>, HighlightStyle)>) {
        let style = |color: Option<u32>, background: Option<gpui::Rgba>| HighlightStyle {
            color: color.map(|c| rgb(c).into()),
            background_color: background.map(Into::into),
            ..Default::default()
        };
        let mut text = self.text;
        let mut selection = self.selection.filter(|r| !r.is_empty());
        let at = self.caret_at;
        let (caret, mut highlights) = match self.caret {
            Caret::Bar => {
                let empty = text.is_empty();
                text.insert_str(at, "▏");
                let caret = at..at + "▏".len();
                let mut highlights = vec![];
                if empty {
                    text.push_str(&self.placeholder);
                    highlights.push((caret.end..text.len(), style(Some(MUTED), None)));
                }
                (caret, highlights)
            }
            Caret::Block => {
                // On the char under the caret, or on a space where there is none.
                let under = text[at..].chars().next().filter(|c| *c != '\n');
                let len = match under {
                    Some(c) => c.len_utf8(),
                    None => {
                        text.insert(at, ' ');
                        if let Some(r) = &mut selection {
                            *r = shift(r.start, at)..shift(r.end, at);
                        }
                        1
                    }
                };
                (at..at + len, vec![])
            }
        };
        let caret_style = match self.caret {
            Caret::Bar => style(Some(self.color), None),
            Caret::Block => HighlightStyle {
                color: Some(rgb(BASE).into()),
                background_color: Some(rgb(self.color).into()),
                ..Default::default()
            },
        };
        if let Some(r) = selection {
            let selected = style(None, Some(gpui::rgba(self.color << 8 | 0x55)));
            for part in [r.start..r.end.min(caret.start), r.start.max(caret.end)..r.end] {
                if !part.is_empty() {
                    highlights.push((part, selected));
                }
            }
        }
        highlights.push((caret, caret_style));
        highlights.sort_by_key(|(r, _)| r.start);
        (text, highlights)
    }
}

/// An offset after a one-byte insert at `at`.
fn shift(offset: usize, at: usize) -> usize {
    if offset > at { offset + 1 } else { offset }
}

fn floor_char_boundary(text: &str, mut at: usize) -> usize {
    at = at.min(text.len());
    while !text.is_char_boundary(at) {
        at -= 1;
    }
    at
}

/// The laid-out text cut into lines, each with its own highlights.
pub(crate) fn lines(text: &str, highlights: &[(Range<usize>, HighlightStyle)]) -> Vec<(String, Vec<(Range<usize>, HighlightStyle)>)> {
    let mut start = 0;
    text.split('\n')
        .map(|line| {
            let end = start + line.len();
            let clipped = highlights
                .iter()
                .filter(|(r, _)| r.start < end && r.end > start)
                .map(|(r, style)| (r.start.max(start) - start..r.end.min(end) - start, *style))
                .collect();
            start = end + 1;
            (line.to_string(), clipped)
        })
        .collect()
}

impl RenderOnce for TextField {
    fn render(mut self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let scroll = self.scroll.take();
        let (text, highlights) = self.layout();
        let Some((handle, height)) = scroll else {
            return StyledText::new(text).with_highlights(highlights).into_any_element();
        };
        let lines = lines(&text, &highlights).into_iter().map(|(line, highlights)| {
            // An empty line still takes a line's height.
            let line = if line.is_empty() { " ".to_string() } else { line };
            div().child(StyledText::new(line).with_highlights(highlights))
        });
        div()
            .id("text-field")
            .h(height)
            .overflow_y_scroll()
            .track_scroll(&handle)
            .children(lines)
            .into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lines_keep_their_own_highlights() {
        let style = HighlightStyle::default();
        let split = lines("ab\ncd\n", &[(1..4, style)]);
        let shape: Vec<_> = split.iter().map(|(l, h)| (l.as_str(), h.iter().map(|(r, _)| r.clone()).collect::<Vec<_>>())).collect();
        assert_eq!(shape, [("ab", vec![1..2]), ("cd", vec![0..1]), ("", vec![])]);
    }

    fn spans(field: TextField) -> (String, Vec<Range<usize>>) {
        let (text, highlights) = field.layout();
        (text, highlights.into_iter().map(|(r, _)| r).collect())
    }

    #[test]
    fn block_caret_on_an_empty_line_gets_a_space() {
        let (text, spans) = spans(TextField::new("ab\n\ncd".into(), 3, Caret::Block));
        assert_eq!(text, "ab\n \ncd");
        assert_eq!(spans, vec![3..4]);
    }

    #[test]
    fn selection_is_split_around_the_caret() {
        let field = TextField::new("hello".into(), 4, Caret::Block).selection(Some(0..5));
        assert_eq!(spans(field).1, vec![0..4, 4..5]);
    }

    #[test]
    fn bar_caret_shows_the_placeholder_when_empty() {
        let (text, spans) = spans(TextField::new(String::new(), 0, Caret::Bar).placeholder("Ask"));
        assert_eq!(text, "▏Ask");
        assert_eq!(spans, vec![3..6, 0..3].into_iter().rev().collect::<Vec<_>>());
    }
}
