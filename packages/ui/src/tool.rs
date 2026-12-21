use gpui::{AnyElement, App, SharedString, Window, div, prelude::*, rgb};

use crate::{OnClick, pill, theme::*};

/// A line of a diff, as the tool card shows it.
#[derive(Clone, Copy, PartialEq)]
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
    diff: Vec<(Change, SharedString, Vec<(std::ops::Range<usize>, u32)>)>,
    /// The diff shows side by side: old on the left, new on the right.
    split: bool,
    choices: Vec<(SharedString, bool, OnClick)>,
    /// Shows all of the output and diff, and a subagent's steps.
    expanded: bool,
    on_toggle: Option<OnClick>,
    /// A subagent's tool calls: icon, title, failed.
    steps: Vec<(&'static str, SharedString, bool)>,
    /// Shown under the title, such as the plan Claude asks to start on.
    body: Option<AnyElement>,
    /// The input and output drawn by the caller (selectable text), in place
    /// of the plain strings where they show whole.
    input_view: Option<AnyElement>,
    output_view: Option<AnyElement>,
    /// A click on a diff line: it gets the line with its sign ("+new", "-old").
    on_line: Option<std::rc::Rc<dyn Fn(SharedString, &mut Window, &mut App)>>,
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
            split: false,
            choices: Vec::new(),
            expanded: false,
            on_toggle: None,
            steps: Vec::new(),
            body: None,
            input_view: None,
            output_view: None,
            on_line: None,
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

    /// Lines with their syntax colours.
    pub fn diff(mut self, lines: Vec<(Change, SharedString, Vec<(std::ops::Range<usize>, u32)>)>) -> Self {
        self.diff = lines;
        self
    }

    /// Shows the diff side by side rather than unified.
    pub fn split(mut self, split: bool) -> Self {
        self.split = split;
        self
    }

    /// Collapsed, it shows a line of output and the start of a diff; a
    /// click on its header toggles.
    pub fn expanded(mut self, expanded: bool, on_toggle: OnClick) -> Self {
        self.expanded = expanded;
        self.on_toggle = Some(on_toggle);
        self
    }

    pub fn body(mut self, body: impl IntoElement) -> Self {
        self.body = Some(body.into_any_element());
        self
    }

    /// Draws the input and output with these where they show whole: the
    /// input while waiting, the output when expanded.
    pub fn views(mut self, input: Option<AnyElement>, output: Option<AnyElement>) -> Self {
        self.input_view = input;
        self.output_view = output;
        self
    }

    /// Makes each diff line a button: a click hands it to `on_line`.
    pub fn on_line(mut self, on_line: std::rc::Rc<dyn Fn(SharedString, &mut Window, &mut App)>) -> Self {
        self.on_line = Some(on_line);
        self
    }

    pub fn steps(mut self, steps: Vec<(&'static str, SharedString, bool)>) -> Self {
        self.steps = steps;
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
        let expanded = self.expanded;
        // Lines a collapsed card keeps of a diff.
        const DIFF_PEEK: usize = 12;
        let more_output = self.output.lines().count().saturating_sub(1);
        // A row is one line, or side by side the old line and the new.
        let rows: Vec<[Option<DiffLine>; 2]> =
            if self.split { side_by_side(self.diff) } else { self.diff.into_iter().map(|l| [Some(l), None]).collect() };
        let hidden_diff = if expanded { 0 } else { rows.len().saturating_sub(DIFF_PEEK) };
        let can_expand = more_output > 0 || hidden_diff > 0 || !self.steps.is_empty();
        let on_toggle = self.on_toggle.filter(|_| can_expand);
        let header = div()
            .id("tool-header")
            .flex()
            .gap_2()
            .min_w_0()
            .when_some(on_toggle, |h, toggle| h.cursor_pointer().on_click(move |_, window, cx| toggle(window, cx)))
            .child(div().flex_none().text_color(rgb(if self.failed { LOVE } else { FOAM })).child(self.glyph))
            // A long title (a search's query, a path) wraps rather than running off the card.
            .child(div().min_w_0().text_color(rgb(FOAM)).child(self.title.clone()))
            .when(!waiting && self.input != self.title, |h| {
                // min_w_0 lets the input shrink, and so truncate, inside the row.
                h.child(div().flex_1().min_w_0().text_color(rgb(SUBTLE)).truncate().child(self.input.clone()))
            });
        let shown_diff = rows.len() - hidden_diff;
        let on_line = self.on_line;
        let split = self.split;
        // A line's cell; `None` is the blank beside a line only one side has.
        let cell = |n: usize, line: Option<DiffLine>| {
            let Some((change, line, colors)) = line else {
                return div().id(("diff-line", n)).bg(white(0x04));
            };
            let (sign, bg, fg) = match change {
                Change::Removed => ("-", gpui::rgba(LOVE << 8 | 0x22), LOVE),
                Change::Added => ("+", gpui::rgba(FOAM << 8 | 0x22), FOAM),
                Change::Same => (" ", white(0x00), MUTED),
            };
            let highlights = colors.into_iter().map(|(range, color)| {
                (range, gpui::HighlightStyle { color: Some(rgb(color).into()), ..Default::default() })
            });
            let quoted: SharedString = format!("{sign}{line}").into();
            let code = gpui::StyledText::new(line).with_highlights(highlights);
            div()
                .id(("diff-line", n))
                .when_some(on_line.clone(), |d, on_line| {
                    d.cursor_pointer().hover(|s| s.bg(iris(0x22))).on_click(move |_, window, cx| on_line(quoted.clone(), window, cx))
                })
                .flex()
                .gap_2()
                .px_2()
                .bg(bg)
                .text_color(rgb(if change == Change::Same { SUBTLE } else { TEXT }))
                .child(div().flex_none().text_color(rgb(fg)).child(sign))
                .child(div().flex_1().min_w_0().child(code))
        };
        let diff = (!rows.is_empty()).then(|| {
            div().flex().flex_col().rounded_md().overflow_hidden().children(rows.into_iter().take(shown_diff).enumerate().map(|(n, [old, new])| {
                if split {
                    // Halves of a fixed width, so the columns line up row to row.
                    div().flex().child(cell(2 * n, old).w_1_2().min_w_0()).child(cell(2 * n + 1, new).w_1_2().min_w_0()).into_any_element()
                } else {
                    cell(n, old).into_any_element()
                }
            }))
        });
        let footer = if waiting {
            let buttons =
                self.choices.into_iter().enumerate().map(|(i, (label, primary, handler))| pill(("choice", i), label, primary, handler));
            div()
                .flex()
                .flex_wrap()
                .items_center()
                .gap_2()
                .pt_1()
                .child(div().flex_1().font_family(FONT).text_color(rgb(IRIS)).child(if self.body.is_some() { "Start on this plan?" } else { "Allow this?" }))
                .children(buttons)
        } else if expanded {
            let output = self.output;
            let output_view = self.output_view;
            div()
                .flex()
                .flex_col()
                .gap_1()
                .children(self.steps.into_iter().map(|(glyph, title, failed)| {
                    div()
                        .flex()
                        .gap_2()
                        .min_w_0()
                        .text_color(rgb(if failed { LOVE } else { SUBTLE }))
                        .child(div().flex_none().child(glyph))
                        .child(div().min_w_0().truncate().child(title))
                }))
                .when(!output.is_empty(), |d| {
                    d.child(
                        div()
                            .id("tool-output")
                            .max_h(gpui::px(320.))
                            .overflow_y_scroll()
                            .p_2()
                            .rounded_md()
                            .bg(gpui::rgba(0x00000033))
                            .text_color(rgb(if self.failed { LOVE } else { SUBTLE }))
                            .child(output_view.unwrap_or_else(|| output.into_any_element())),
                    )
                })
        } else {
            let first = self.output.lines().next().unwrap_or("").to_string();
            let line = if first.is_empty() && self.running { "running…".to_string() } else { first };
            let mut more = Vec::new();
            if more_output > 0 {
                more.push(format!("{more_output} more lines"));
            }
            if hidden_diff > 0 {
                more.push(format!("{hidden_diff} more changes"));
            }
            if !self.steps.is_empty() {
                more.push(format!("{} steps", self.steps.len()));
            }
            div()
                .flex()
                .gap_2()
                .min_w_0()
                .when(!line.is_empty(), |d| {
                    d.child(
                        div()
                            .min_w_0()
                            .truncate()
                            .text_color(rgb(if self.failed { LOVE } else { MUTED }))
                            .child(format!("└ {line}")),
                    )
                })
                .when(!more.is_empty(), |d| d.child(div().flex_none().text_color(rgb(IRIS)).child(format!("+ {}", more.join(", ")))))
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
            .children(self.body.map(|body| div().py_1().font_family(FONT).text_sm().child(body)))
            // Waiting: all of the input, on lines of its own, so the user sees what they allow.
            .when(waiting && self.input != self.title, |card| {
                let input = self.input_view.unwrap_or_else(|| self.input.into_any_element());
                card.child(div().w_full().text_color(rgb(TEXT)).child(input))
            })
            .children(diff)
            .child(footer)
    }
}

/// A diff line as the card takes it: its change, text and syntax colours.
type DiffLine = Line<SharedString>;
type Line<T> = (Change, T, Vec<(std::ops::Range<usize>, u32)>);

/// The rows of a side-by-side diff: an unchanged line on both sides, and in
/// each run of changes the removed lines beside the added, in order, the
/// longer side against blanks.
fn side_by_side<T: Clone>(lines: Vec<Line<T>>) -> Vec<[Option<Line<T>>; 2]> {
    let (mut rows, mut old, mut new) = (Vec::new(), Vec::new(), Vec::new());
    let flush = |rows: &mut Vec<[Option<_>; 2]>, old: &mut Vec<_>, new: &mut Vec<_>| {
        let (mut old, mut new) = (std::mem::take(old).into_iter(), std::mem::take(new).into_iter());
        loop {
            match (old.next(), new.next()) {
                (None, None) => break,
                pair => rows.push([pair.0, pair.1]),
            }
        }
    };
    for line in lines {
        match line.0 {
            Change::Removed => old.push(line),
            Change::Added => new.push(line),
            Change::Same => {
                flush(&mut rows, &mut old, &mut new);
                rows.push([Some(line.clone()), Some(line)]);
            }
        }
    }
    flush(&mut rows, &mut old, &mut new);
    rows
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn side_by_side_pairs_each_run() {
        let l = |c, t: &'static str| (c, t, Vec::new());
        let rows = side_by_side(vec![
            l(Change::Same, "a"),
            l(Change::Removed, "b"),
            l(Change::Removed, "c"),
            l(Change::Added, "B"),
            l(Change::Same, "d"),
            l(Change::Added, "e"),
        ]);
        let rows: Vec<_> = rows.iter().map(|[o, n]| (o.as_ref().map(|l| l.1), n.as_ref().map(|l| l.1))).collect();
        assert_eq!(rows, [(Some("a"), Some("a")), (Some("b"), Some("B")), (Some("c"), None), (Some("d"), Some("d")), (None, Some("e"))]);
    }
}
