//! What a picker's preview pane shows for the selected item: ready-made
//! kinds (text and code, markdown, an image, a diff, a list with marks, a
//! key-value table, a conversation) or any element, each with its own
//! options. The caller maps its own things onto these; this knows none of
//! them. A `Preview` is also an element of its own, to use outside a picker.

use std::{ops::Range, path::PathBuf};

use gpui::{AnyElement, App, HighlightStyle, ObjectFit, ScrollHandle, SharedString, StyledText, Window, div, img, prelude::*, rems, rgb, rgba};

use crate::{Change, ListItem, ToolCard, theme::*};

/// A line of a diff: its change, its text and its syntax colours (byte
/// ranges), as [`ToolCard::diff`] takes them.
pub type DiffLine = (Change, SharedString, Vec<(Range<usize>, u32)>);

/// Who wrote a message of a [`Preview::transcript`].
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Speaker {
    User,
    Agent,
    Error,
}

/// The longest text a preview draws, in lines.
const MAX_LINES: usize = 5000;

enum Body {
    Text { text: SharedString, lang: Option<SharedString>, colors: Vec<(Range<usize>, u32)>, line_numbers: bool, highlight: Option<usize>, color: u32, wrap: bool },
    Markdown(SharedString),
    Image(PathBuf),
    Diff { title: SharedString, lines: Vec<DiffLine>, split: bool },
    List(Vec<ListItem>),
    Table(Vec<(SharedString, SharedString)>),
    Transcript(Vec<(Speaker, SharedString)>),
    Stack(Vec<Preview>),
    Element(AnyElement),
    Empty(SharedString),
}

/// What the preview pane shows, and its title (else the picker's).
#[derive(IntoElement)]
pub struct Preview {
    title: Option<SharedString>,
    body: Body,
}

impl Preview {
    fn of(body: Body) -> Self {
        Self { title: None, body }
    }

    /// Plain text, a line per row, wrapped.
    pub fn text(text: impl Into<SharedString>) -> Self {
        Self::of(Body::Text { text: text.into(), lang: None, colors: Vec::new(), line_numbers: false, highlight: None, color: IRIS, wrap: true })
    }

    /// Code: monospace, with line numbers, unwrapped, coloured by its
    /// language (with the `markdown` feature; else plain).
    pub fn code(text: impl Into<SharedString>, lang: impl Into<SharedString>) -> Self {
        Self::text(text).lang(lang).line_numbers(true).wrap(false)
    }

    /// Markdown, drawn as the chat draws it (with the `markdown` feature;
    /// else as plain text).
    pub fn markdown(text: impl Into<SharedString>) -> Self {
        Self::of(Body::Markdown(text.into()))
    }

    /// An image file, fit inside the pane.
    pub fn image(path: impl Into<PathBuf>) -> Self {
        Self::of(Body::Image(path.into()))
    }

    /// A diff in the tool card's look: unified, or `split` side by side.
    pub fn diff(title: impl Into<SharedString>, lines: Vec<DiffLine>) -> Self {
        Self::of(Body::Diff { title: title.into(), lines, split: false })
    }

    /// A list with marks, as the sidebar's plan and widgets draw theirs.
    pub fn list(items: Vec<ListItem>) -> Self {
        Self::of(Body::List(items))
    }

    /// Rows of a key and its value: a summary.
    pub fn table(rows: Vec<(SharedString, SharedString)>) -> Self {
        Self::of(Body::Table(rows))
    }

    /// A conversation: the user's bubbles on the right, the agent's replies
    /// (markdown, with the feature) on the left, errors in red.
    pub fn transcript(messages: Vec<(Speaker, SharedString)>) -> Self {
        Self::of(Body::Transcript(messages))
    }

    /// Several previews one under the other (a table over a transcript).
    pub fn stack(parts: Vec<Preview>) -> Self {
        Self::of(Body::Stack(parts))
    }

    /// Anything else.
    pub fn element(element: impl IntoElement) -> Self {
        Self::of(Body::Element(element.into_any_element()))
    }

    /// Quiet centred text, such as "Nothing to preview".
    pub fn empty(text: impl Into<SharedString>) -> Self {
        Self::of(Body::Empty(text.into()))
    }

    /// The pane's title for this preview, in place of the picker's.
    pub fn title(mut self, title: impl Into<SharedString>) -> Self {
        self.title = Some(title.into());
        self
    }

    fn text_option(mut self, set: impl FnOnce(&mut Option<SharedString>, &mut Vec<(Range<usize>, u32)>, &mut bool, &mut Option<usize>, &mut u32, &mut bool)) -> Self {
        if let Body::Text { lang, colors, line_numbers, highlight, color, wrap, .. } = &mut self.body {
            set(lang, colors, line_numbers, highlight, color, wrap);
        }
        self
    }

    /// Text: colours it as code in `lang` (`rust`, `nix`, `md`…).
    pub fn lang(self, to: impl Into<SharedString>) -> Self {
        let to = to.into();
        self.text_option(|lang, _, _, _, _, _| *lang = Some(to))
    }

    /// Text: its own colours, byte ranges, in place of the language's.
    pub fn colors(self, to: Vec<(Range<usize>, u32)>) -> Self {
        self.text_option(|_, colors, _, _, _, _| *colors = to)
    }

    /// Text: numbers in a gutter on the left.
    pub fn line_numbers(self, on: bool) -> Self {
        self.text_option(|_, _, numbers, _, _, _| *numbers = on)
    }

    /// Text: line `line` (from 0) tinted, and scrolled to when the
    /// selection moves.
    pub fn highlight_line(self, line: usize) -> Self {
        self.text_option(|_, _, _, highlight, _, _| *highlight = Some(line))
    }

    /// Text: the highlighted line's tint (Iris by default).
    pub fn highlight_color(self, to: u32) -> Self {
        self.text_option(|_, _, _, _, color, _| *color = to)
    }

    /// Text: long lines wrap (`true`) or are cut at the pane's edge.
    pub fn wrap(self, on: bool) -> Self {
        self.text_option(|_, _, _, _, _, wrap| *wrap = on)
    }

    /// Diff: side by side, old on the left, new on the right.
    pub fn split(mut self, on: bool) -> Self {
        if let Body::Diff { split, .. } = &mut self.body {
            *split = on;
        }
        self
    }

    pub(crate) fn title_ref(&self) -> Option<&SharedString> {
        self.title.as_ref()
    }

    /// The preview in a pane scrolled by `scroll`; `jump` (a new selection)
    /// scrolls to its highlighted line, or to the top.
    pub(crate) fn pane(self, id: &'static str, scroll: &ScrollHandle, jump: bool) -> AnyElement {
        if jump {
            match &self.body {
                Body::Text { highlight: Some(line), .. } => scroll.scroll_to_top_of_item((*line).saturating_sub(3)),
                _ => scroll.set_offset(gpui::point(gpui::px(0.), gpui::px(0.))),
            }
        }
        let pane = div().id(id).size_full().overflow_y_scroll().track_scroll(scroll);
        match self.body {
            // Each line a child of the scrolled div, so it can scroll to one.
            Body::Text { .. } => pane.flex().flex_col().children(self.body.lines()).into_any_element(),
            Body::Image(_) | Body::Empty(_) => div().size_full().flex().flex_col().child(self.body.render()).into_any_element(),
            _ => pane.child(self.body.render()).into_any_element(),
        }
    }
}

impl RenderOnce for Preview {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        self.body.render()
    }
}

impl Body {
    fn lines(self) -> Vec<AnyElement> {
        let Body::Text { text, lang, colors, line_numbers, highlight, color, wrap } = self else { return Vec::new() };
        let colors = match &lang {
            Some(lang) if colors.is_empty() => code_colors(lang, &text),
            _ => colors,
        };
        let code = lang.is_some() || line_numbers;
        let styles: Vec<_> =
            colors.into_iter().map(|(r, c)| (r, HighlightStyle { color: Some(rgb(c).into()), ..Default::default() })).collect();
        let mut lines = crate::text_field::lines(&text, &styles);
        if text.ends_with('\n') {
            lines.pop();
        }
        let digits = lines.len().min(MAX_LINES).to_string().len() as f32;
        lines
            .into_iter()
            .take(MAX_LINES)
            .enumerate()
            .map(|(n, (line, highlights))| {
                let lit = highlight == Some(n);
                // An empty line still takes a line's height.
                let line = if line.is_empty() { " ".to_string() } else { line };
                div()
                    .flex()
                    .flex_none()
                    .gap_3()
                    .px_1()
                    .rounded_sm()
                    .when(code, |d| d.font_family(MONO).text_xs())
                    .when(lit, |d| d.bg(rgba(color << 8 | 0x2e)))
                    .when(line_numbers, |d| {
                        d.child(
                            div()
                                .flex_none()
                                .w(rems(0.6 * digits))
                                .flex()
                                .justify_end()
                                .text_color(rgb(if lit { color } else { MUTED }))
                                .child((n + 1).to_string()),
                        )
                    })
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .when(!wrap, |d| d.whitespace_nowrap().overflow_hidden())
                            .child(StyledText::new(line).with_highlights(highlights)),
                    )
                    .into_any_element()
            })
            .collect()
    }

    fn render(self) -> AnyElement {
        match self {
            Body::Text { .. } => div().flex().flex_col().children(self.lines()).into_any_element(),
            Body::Markdown(text) => markdown(text),
            Body::Image(path) => div()
                .size_full()
                .min_h_0()
                .flex()
                .items_center()
                .justify_center()
                .child(img(path).max_w_full().max_h_full().object_fit(ObjectFit::Contain))
                .into_any_element(),
            Body::Diff { title, lines, split } => {
                ToolCard::new("󰦓", title.clone(), title).diff(lines).split(split).expanded(true, std::rc::Rc::new(|_, _| {})).into_any_element()
            }
            Body::List(items) => crate::list_items(items).into_any_element(),
            Body::Table(rows) => div()
                .flex()
                .flex_col()
                .gap_1()
                .children(rows.into_iter().map(|(key, value)| {
                    div()
                        .flex()
                        .gap_3()
                        .child(div().flex_none().w(rems(7.)).truncate().text_color(rgb(MUTED)).child(key))
                        .child(div().flex_1().min_w_0().child(value))
                }))
                .into_any_element(),
            Body::Transcript(messages) => div()
                .flex()
                .flex_col()
                .gap_3()
                .children(messages.into_iter().map(|(who, text)| match who {
                    Speaker::User => crate::user_bubble(Some(text.into_any_element()), Vec::new()).into_any_element(),
                    Speaker::Agent => crate::agent_text(markdown(text)).into_any_element(),
                    Speaker::Error => crate::error_text(text).into_any_element(),
                }))
                .into_any_element(),
            Body::Stack(parts) => div().flex().flex_col().gap_3().children(parts.into_iter().map(|p| p.body.render())).into_any_element(),
            Body::Element(element) => element,
            Body::Empty(text) => crate::empty_state(text).into_any_element(),
        }
    }
}

#[cfg(feature = "markdown")]
fn code_colors(lang: &str, text: &str) -> Vec<(Range<usize>, u32)> {
    crate::highlight::highlight(lang, text)
}

#[cfg(not(feature = "markdown"))]
fn code_colors(_: &str, _: &str) -> Vec<(Range<usize>, u32)> {
    Vec::new()
}

#[cfg(feature = "markdown")]
fn markdown(text: SharedString) -> AnyElement {
    let blocks = crate::markdown::parse(&text);
    let text_of: crate::markdown::TextOf =
        &|_, text, styles, _| StyledText::new(text).with_highlights(styles).into_any_element();
    let copy = |_: String| -> crate::OnClick { std::rc::Rc::new(|_, _| {}) };
    div().flex().flex_col().gap_2().child(crate::markdown(&blocks, text_of, &copy)).into_any_element()
}

#[cfg(not(feature = "markdown"))]
fn markdown(text: SharedString) -> AnyElement {
    div().child(text).into_any_element()
}
