use std::{ops::Range, rc::Rc};

use gpui::{
    App, CursorStyle, ElementId, HighlightStyle, InteractiveText, MouseButton, SharedString, StyledText, UnderlineStyle, Window,
    div, prelude::*, px, rgb,
};

use crate::theme::*;

/// A handler given a byte offset into the text.
pub type OnIndex = Rc<dyn Fn(usize, &mut Window, &mut App)>;

/// A handler given a clicked link's address.
pub type OnLink = Rc<dyn Fn(String, &mut Window, &mut App)>;

/// Text the mouse can select, with its links underlined and clickable:
/// those given, and any bare web address. The selection is the caller's:
/// a press reports where it started, a drag where it has got to.
#[derive(IntoElement)]
pub struct SelectableText {
    id: ElementId,
    text: SharedString,
    /// Styles over stretches of the text; they may overlap, later ones on top.
    styles: Vec<(Range<usize>, HighlightStyle)>,
    links: Vec<(Range<usize>, String)>,
    selected: Option<Range<usize>>,
    on_press: OnIndex,
    on_drag: OnIndex,
    /// Opens a clicked link; without one, the system opens it.
    on_link: Option<OnLink>,
}

impl SelectableText {
    pub fn new(id: impl Into<ElementId>, text: SharedString, on_press: OnIndex, on_drag: OnIndex) -> Self {
        Self { id: id.into(), text, styles: Vec::new(), links: Vec::new(), selected: None, on_press, on_drag, on_link: None }
    }

    pub fn styles(mut self, styles: Vec<(Range<usize>, HighlightStyle)>) -> Self {
        self.styles = styles;
        self
    }

    pub fn links(mut self, links: Vec<(Range<usize>, String)>) -> Self {
        self.links = links;
        self
    }

    pub fn on_link(mut self, on_link: OnLink) -> Self {
        self.on_link = Some(on_link);
        self
    }

    pub fn selected(mut self, range: Option<Range<usize>>) -> Self {
        self.selected = range.filter(|r| !r.is_empty());
        self
    }
}

impl RenderOnce for SelectableText {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let mut links = self.links;
        for bare in web_links(&self.text) {
            if !links.iter().any(|(r, _)| r.start < bare.end && bare.start < r.end) {
                links.push((bare.clone(), self.text[bare].to_string()));
            }
        }
        let link = HighlightStyle {
            color: Some(rgb(FOAM).into()),
            underline: Some(UnderlineStyle { thickness: px(1.), color: Some(rgb(FOAM).into()), wavy: false }),
            ..Default::default()
        };
        let mut layers = self.styles;
        layers.extend(links.iter().map(|(r, _)| (r.clone(), link)));
        let link_ranges: Vec<Range<usize>> = links.iter().map(|(r, _)| r.clone()).collect();
        if let Some(r) = &self.selected {
            layers.push((r.clone(), HighlightStyle { background_color: Some(iris(0x55).into()), ..Default::default() }));
        }
        let styled = StyledText::new(self.text.clone()).with_highlights(flatten(&self.text, &layers));
        let layout = styled.layout().clone();
        let index = move |position| match layout.index_for_position(position) {
            Ok(i) | Err(i) => i,
        };
        let (press_at, drag_at, click_at) = (index.clone(), index.clone(), index);
        let (on_press, on_drag) = (self.on_press, self.on_drag);
        let select_all = on_drag.clone();
        let nothing_selected = self.selected.is_none();
        let len = self.text.len();
        let on_link = self.on_link;
        div()
            .id(self.id)
            .cursor(CursorStyle::IBeam)
            .on_mouse_down(MouseButton::Left, move |e, window, cx| {
                // A double-click selects the whole block.
                if e.click_count >= 2 {
                    on_press(0, window, cx);
                    select_all(len, window, cx);
                } else {
                    on_press(press_at(e.position), window, cx);
                }
            })
            // shortcut: the drag only follows the pointer while it is over this
            // text; select across blocks by tracking it at the window if needed.
            .on_mouse_move(move |e, window, cx| {
                if e.pressed_button == Some(MouseButton::Left) {
                    on_drag(drag_at(e.position), window, cx);
                }
            })
            // A click that selected nothing opens the link under it.
            .on_mouse_up(MouseButton::Left, move |e, window, cx| {
                let at = click_at(e.position);
                if nothing_selected && let Some((_, url)) = links.iter().find(|(r, _)| r.contains(&at)) {
                    match &on_link {
                        Some(on_link) => on_link(url.clone(), window, cx),
                        None => cx.open_url(url),
                    }
                }
            })
            // Only for the pointing hand over links: opening one is the
            // mouse-up handler's, which knows whether a selection was made.
            .child(InteractiveText::new("links", styled).on_click(link_ranges, |_, _, _| {}))
    }
}

/// The bare web addresses in `text`: http(s) up to whitespace, less the
/// punctuation that usually ends a sentence or wraps the link.
pub fn web_links(text: &str) -> Vec<Range<usize>> {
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

/// Overlapping styles as StyledText needs them: sorted, not overlapping,
/// each stretch with every style over it merged, later ones on top.
fn flatten(text: &str, layers: &[(Range<usize>, HighlightStyle)]) -> Vec<(Range<usize>, HighlightStyle)> {
    let mut cuts: Vec<usize> = layers.iter().flat_map(|(r, _)| [r.start, r.end]).collect();
    cuts.extend([0, text.len()]);
    cuts.retain(|i| *i <= text.len() && text.is_char_boundary(*i));
    cuts.sort();
    cuts.dedup();
    cuts.windows(2)
        .filter_map(|w| {
            let over = layers.iter().filter(|(r, _)| r.start <= w[0] && w[1] <= r.end);
            let style = over.fold(None, |acc: Option<HighlightStyle>, (_, s)| Some(acc.map_or(*s, |a| a.highlight(*s))));
            style.map(|s| (w[0]..w[1], s))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn links_stop_where_the_sentence_does() {
        let text = "See https://nhl.com/canadiens. Or (https://a.io/x_(y)) and [docs](http://b.org/p).";
        let found: Vec<&str> = web_links(text).into_iter().map(|r| &text[r]).collect();
        assert_eq!(found, ["https://nhl.com/canadiens", "https://a.io/x_(y)", "http://b.org/p"]);
        assert!(web_links("just https:// alone").is_empty());
    }

    #[test]
    fn overlapping_styles_are_cut_and_merged() {
        let bold = HighlightStyle { font_weight: Some(gpui::FontWeight::BOLD), ..Default::default() };
        let blue = HighlightStyle { color: Some(rgb(FOAM).into()), ..Default::default() };
        let flat = flatten("go https://a.io now", &[(0..8, bold), (3..15, blue)]);
        let ranges: Vec<_> = flat.iter().map(|(r, _)| r.clone()).collect();
        assert_eq!(ranges, [0..3, 3..8, 8..15]);
        assert_eq!((flat[1].1.font_weight, flat[1].1.color), (bold.font_weight, blue.color));
    }
}
