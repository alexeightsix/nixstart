use std::{ops::Range, rc::Rc};

use gpui::{
    App, CursorStyle, ElementId, HighlightStyle, MouseButton, SharedString, StyledText, UnderlineStyle, Window,
    div, prelude::*, px, rgb,
};

use crate::theme::*;

/// A handler given a byte offset into the text.
pub type OnIndex = Rc<dyn Fn(usize, &mut Window, &mut App)>;

/// Text the mouse can select, with its web links underlined and clickable.
/// The selection is the caller's: a press reports where it started, a drag
/// where it has got to.
#[derive(IntoElement)]
pub struct SelectableText {
    id: ElementId,
    text: SharedString,
    selected: Option<Range<usize>>,
    on_press: OnIndex,
    on_drag: OnIndex,
}

impl SelectableText {
    pub fn new(id: impl Into<ElementId>, text: SharedString, on_press: OnIndex, on_drag: OnIndex) -> Self {
        Self { id: id.into(), text, selected: None, on_press, on_drag }
    }

    pub fn selected(mut self, range: Option<Range<usize>>) -> Self {
        self.selected = range.filter(|r| !r.is_empty());
        self
    }
}

impl RenderOnce for SelectableText {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let links = links(&self.text);
        let styled = StyledText::new(self.text.clone()).with_highlights(spans(&self.text, &links, self.selected.clone()));
        let layout = styled.layout().clone();
        let index = move |position| match layout.index_for_position(position) {
            Ok(i) | Err(i) => i,
        };
        let (press_at, drag_at, click_at) = (index.clone(), index.clone(), index);
        let (on_press, on_drag) = (self.on_press, self.on_drag);
        let nothing_selected = self.selected.is_none();
        div()
            .id(self.id)
            .cursor(CursorStyle::IBeam)
            .on_mouse_down(MouseButton::Left, move |e, window, cx| on_press(press_at(e.position), window, cx))
            // shortcut: the drag only follows the pointer while it is over this
            // text; select across messages by tracking it at the window if needed.
            .on_mouse_move(move |e, window, cx| {
                if e.pressed_button == Some(MouseButton::Left) {
                    on_drag(drag_at(e.position), window, cx);
                }
            })
            // A click that selected nothing opens the link under it.
            .on_mouse_up(MouseButton::Left, move |e, _, cx| {
                let at = click_at(e.position);
                if nothing_selected && let Some(link) = links.iter().find(|r| r.contains(&at)) {
                    cx.open_url(&self.text[link.clone()]);
                }
            })
            .child(styled)
    }
}

/// The web links in `text`: http(s) up to whitespace, less the punctuation
/// that usually ends a sentence or wraps the link.
pub fn links(text: &str) -> Vec<Range<usize>> {
    let mut found = Vec::new();
    let mut from = 0;
    while let Some(at) = ["https://", "http://"].iter().filter_map(|p| text[from..].find(p)).min() {
        let start = from + at;
        let rest = &text[start..];
        let mut end = start + rest.find(|c: char| c.is_whitespace() || "<>\"'`".contains(c)).unwrap_or(rest.len());
        loop {
            let link = &text[start..end];
            let unbalanced = link.ends_with(')') && link.matches('(').count() < link.matches(')').count();
            match link.chars().last() {
                Some(c) if ".,;:!?]}*".contains(c) || unbalanced => end -= c.len_utf8(),
                _ => break,
            }
        }
        if end > start + "https://".len() {
            found.push(start..end);
        }
        from = end.max(start + 1);
    }
    found
}

/// The highlights for links and a selection: sorted and not overlapping,
/// as StyledText needs them.
fn spans(text: &str, links: &[Range<usize>], selected: Option<Range<usize>>) -> Vec<(Range<usize>, HighlightStyle)> {
    let mut cuts: Vec<usize> = links.iter().flat_map(|r| [r.start, r.end]).collect();
    if let Some(r) = &selected {
        cuts.extend([r.start, r.end]);
    }
    cuts.extend([0, text.len()]);
    cuts.retain(|i| text.is_char_boundary(*i));
    cuts.sort();
    cuts.dedup();
    cuts.windows(2)
        .filter_map(|w| {
            let range = w[0]..w[1];
            let link = links.iter().any(|l| l.start <= range.start && range.end <= l.end);
            let chosen = selected.as_ref().is_some_and(|s| s.start <= range.start && range.end <= s.end);
            (link || chosen).then(|| {
                let style = HighlightStyle {
                    color: link.then(|| rgb(FOAM).into()),
                    underline: link.then(|| UnderlineStyle { thickness: px(1.), color: Some(rgb(FOAM).into()), wavy: false }),
                    background_color: chosen.then(|| iris(0x55).into()),
                    ..Default::default()
                };
                (range, style)
            })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn links_stop_where_the_sentence_does() {
        let text = "See https://nhl.com/canadiens. Or (https://a.io/x_(y)) and [docs](http://b.org/p).";
        let found: Vec<&str> = links(text).into_iter().map(|r| &text[r]).collect();
        assert_eq!(found, ["https://nhl.com/canadiens", "https://a.io/x_(y)", "http://b.org/p"]);
        assert!(links("just https:// alone").is_empty());
    }

    #[test]
    fn spans_split_where_links_and_selection_overlap() {
        let text = "go https://a.io now";
        let ranges: Vec<_> = spans(text, &links(text), Some(0..8)).into_iter().map(|(r, _)| r).collect();
        assert_eq!(ranges, [0..3, 3..8, 8..15]);
    }
}
