use gpui::{App, SharedString, Window, div, prelude::*, rgb};

use super::OnClick;
use crate::theme::*;

/// A line of a diff, as the tool card shows it.
pub enum Change {
    Removed,
    Added,
    Same,
}

/// A tool the agent ran or wants to run: an icon, its title, its input,
/// then its output or diff. With choices it is waiting on the user: the
/// whole input shows, wrapped, with a button per choice.
#[derive(IntoElement)]
pub struct ToolCard {
    glyph: &'static str,
    title: SharedString,
    input: SharedString,
    output: SharedString,
    failed: bool,
    running: bool,
    diff: Vec<(Change, SharedString)>,
    choices: Vec<(SharedString, bool, OnClick)>,
}

impl ToolCard {
    pub fn new(glyph: &'static str, title: impl Into<SharedString>, input: impl Into<SharedString>) -> Self {
        Self {
            glyph,
            title: title.into(),
            input: input.into(),
            output: SharedString::default(),
            failed: false,
            running: false,
            diff: Vec::new(),
            choices: Vec::new(),
        }
    }

    pub fn output(mut self, output: impl Into<SharedString>, failed: bool) -> Self {
        self.output = output.into();
        self.failed = failed;
        self
    }

    pub fn running(mut self, running: bool) -> Self {
        self.running = running;
        self
    }

    pub fn diff(mut self, lines: Vec<(Change, SharedString)>) -> Self {
        self.diff = lines;
        self
    }

    /// A button for one answer; `primary` is the lit one.
    pub fn choice(mut self, label: impl Into<SharedString>, primary: bool, handler: OnClick) -> Self {
        self.choices.push((label.into(), primary, handler));
        self
    }
}

impl RenderOnce for ToolCard {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let waiting = !self.choices.is_empty();
        let header = div()
            .flex()
            .gap_2()
            .min_w_0()
            .child(div().flex_none().text_color(rgb(if self.failed { LOVE } else { FOAM })).child(self.glyph))
            // A long title (a search's query, a path) wraps rather than running off the card.
            .child(div().min_w_0().text_color(rgb(FOAM)).child(self.title.clone()))
            .when(!waiting && self.input != self.title, |h| {
                // min_w_0 lets the input shrink, and so truncate, inside the row.
                h.child(div().flex_1().min_w_0().text_color(rgb(SUBTLE)).truncate().child(self.input.clone()))
            });
        let diff = (!self.diff.is_empty()).then(|| {
            div().flex().flex_col().rounded_md().overflow_hidden().children(self.diff.into_iter().map(|(change, line)| {
                let (sign, bg, fg) = match change {
                    Change::Removed => ("-", gpui::rgba(LOVE << 8 | 0x22), LOVE),
                    Change::Added => ("+", gpui::rgba(FOAM << 8 | 0x22), FOAM),
                    Change::Same => (" ", white(0x00), MUTED),
                };
                div().flex().gap_2().px_2().bg(bg).text_color(rgb(fg)).child(sign).child(div().flex_1().min_w_0().child(line))
            }))
        });
        let footer = if waiting {
            let buttons = self.choices.into_iter().enumerate().map(|(i, (label, primary, handler))| {
                div()
                    .id(("choice", i))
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
            });
            div()
                .flex()
                .flex_wrap()
                .items_center()
                .gap_2()
                .pt_1()
                .child(div().flex_1().font_family(FONT).text_color(rgb(IRIS)).child("Allow this?"))
                .children(buttons)
        } else {
            let output = if self.output.is_empty() && self.running { "running…".into() } else { self.output };
            div()
                .when(!output.is_empty(), |d| {
                    d.text_color(rgb(if self.failed { LOVE } else { MUTED })).truncate().child(format!("└ {output}"))
                })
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
            .child(header)
            // Waiting: all of the input, on lines of its own, so the user sees what they allow.
            .when(waiting, |card| card.child(div().w_full().text_color(rgb(TEXT)).child(self.input)))
            .children(diff)
            .child(footer)
    }
}
