//! The Schedules page's Graph view: a column per scheduled run, the latest
//! ones, for the tokens it used and, under it, how long it took. The usage
//! page's chart (usage.rs) is the model.

use gpui::{Context, Div, div, prelude::*, px};

use super::{usage::nice, *};
use crate::schedule::{self, Run, RunStatus};

/// How many runs show, the latest.
const SHOWN: usize = 60;
/// The heights of the tokens chart and of the timing one under it, in px.
const TOKENS: f32 = 120.;
const TIMING: f32 = 56.;

const STATUSES: [(RunStatus, &str); 6] = [
    (RunStatus::Done, "Done"),
    (RunStatus::Failed, "Failed"),
    (RunStatus::Running, "Running"),
    (RunStatus::Skipped, "Skipped"),
    (RunStatus::Lost, "Lost"),
    (RunStatus::NoTokens, "No tokens"),
];

/// The runs as charts: tokens, then duration, a column each, coloured by
/// status; the numbers show under the pointer and a click opens the run's
/// chat. `runs` is oldest first; past `SHOWN`, only the latest show.
pub(super) fn runs_chart(runs: &[(&Chat, &Run)], offset: i64, cx: &mut Context<Drawer>) -> Div {
    let runs = shown(runs);
    if runs.is_empty() {
        return div().text_xs().text_color(rgb(MUTED)).child("Nothing yet.");
    }
    let now = schedule::now();
    let columns: Vec<Column> = runs
        .iter()
        .map(|(chat, run)| Column {
            tokens: run.input + run.output,
            seconds: duration(run, now).unwrap_or(0),
            color: color(run.status),
            tip: tip(chat, run, now, offset).into(),
            open: Drawer::act(cx, Action::Open { chat: chat.id }),
        })
        .collect();
    let legend = STATUSES.map(|(status, name)| {
        div().flex().items_center().gap_1p5().child(div().size_2().rounded_full().bg(rgb(color(status)))).child(name)
    });
    div()
        .flex()
        .flex_col()
        .gap_2()
        .child(div().flex().flex_wrap().gap_4().text_xs().text_color(rgb(SUBTLE)).children(legend))
        .child(bars("run-tokens", &columns, |c| c.tokens, tokens, TOKENS))
        .child(div().text_xs().text_color(rgb(SUBTLE)).child("Time taken"))
        .child(bars("run-time", &columns, |c| c.seconds, span, TIMING))
}

/// What one run draws, in both charts.
struct Column {
    tokens: u64,
    seconds: u64,
    color: u32,
    tip: SharedString,
    open: ui::OnClick,
}

/// A chart of `value` for each column, `height` px tall, its axis written by `label`.
fn bars(id: &'static str, columns: &[Column], value: fn(&Column) -> u64, label: fn(u64) -> String, height: f32) -> Div {
    let top = nice(columns.iter().map(value).max().unwrap_or(0).max(1));
    let bars = columns.iter().enumerate().map(|(i, c)| {
        let (tip, open) = (c.tip.clone(), c.open.clone());
        let tall = px(value(c) as f32 / top as f32 * height);
        div()
            .id((id, i))
            .flex_1()
            .h_full()
            .flex()
            .flex_col()
            .justify_end()
            .items_center()
            .cursor_pointer()
            .hover(|s| s.bg(white(0x0c)))
            .tooltip(move |_, cx| cx.new(|_| ui::Tooltip(tip.clone())).into())
            .on_click(move |_, window, cx| open(window, cx))
            .child(div().w_full().max_w(px(20.)).px(px(1.5)).child(div().w_full().h(tall.max(px(1.))).rounded_t(px(3.)).bg(rgb(c.color))))
    });
    let axis = |n: u64| div().text_xs().text_color(rgb(MUTED)).child(label(n));
    div()
        .flex()
        .gap_2()
        .child(div().w(gpui::rems(2.5)).flex_none().h(px(height)).flex().flex_col().justify_between().items_end().child(axis(top)).child(axis(0)))
        .child(div().flex_1().min_w_0().h(px(height)).flex().border_t_1().border_b_1().border_color(white(0x14)).children(bars))
}

/// The latest `SHOWN` runs, oldest first.
fn shown<'a, T>(runs: &'a [T]) -> &'a [T] {
    &runs[runs.len().saturating_sub(SHOWN)..]
}

/// How long the run took, so far for one still running; unknown for one lost, or never sent.
pub(super) fn duration(run: &Run, now: u64) -> Option<u64> {
    match (run.status, run.end) {
        (RunStatus::Running, _) => Some(now.saturating_sub(run.at)),
        (_, Some(end)) => Some(end.saturating_sub(run.at)),
        _ => None,
    }
}

/// Seconds as "45s", "3m 20s", "2h 5m".
pub(super) fn span(secs: u64) -> String {
    match secs {
        s if s < 60 => format!("{s}s"),
        s if s < 3600 => format!("{}m{}", s / 60, if s % 60 > 0 { format!(" {}s", s % 60) } else { String::new() }),
        s => format!("{}h{}", s / 3600, if s % 3600 / 60 > 0 { format!(" {}m", s % 3600 / 60) } else { String::new() }),
    }
}

/// The run's numbers, under the pointer.
fn tip(chat: &Chat, run: &Run, now: u64, offset: i64) -> String {
    let status = STATUSES.iter().find(|(s, _)| *s == run.status).map_or("", |(_, name)| name);
    let took = duration(run, now).map_or("–".into(), span);
    let cost = if run.cost > 0. { format!("\n${:.2} API", run.cost) } else { String::new() };
    let load = run.load.text().map_or(String::new(), |l| format!("\n{l}"));
    format!(
        "{}\n{} · {status}\nTook {took}\nRead {} · written {}{cost}{load}",
        chat.title,
        schedule::when(run.at, now, offset),
        tokens(run.input),
        tokens(run.output)
    )
}

fn color(status: RunStatus) -> u32 {
    match status {
        RunStatus::Done => FOAM,
        RunStatus::Failed | RunStatus::NoTokens => LOVE,
        RunStatus::Running => GOLD,
        RunStatus::Skipped | RunStatus::Lost => MUTED,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(status: RunStatus, at: u64, end: Option<u64>) -> Run {
        Run { at, end, status, input: 0, output: 0, cost: 0., from: (0, 0, 0.), load: Default::default() }
    }

    #[test]
    fn only_the_latest_runs_show() {
        let runs: Vec<usize> = (0..100).collect();
        assert_eq!(shown(&runs).len(), SHOWN);
        assert_eq!(shown(&runs)[0], 100 - SHOWN);
        assert_eq!(shown(&runs[..3]), &[0, 1, 2]);
    }

    #[test]
    fn durations_and_their_text() {
        assert_eq!(duration(&run(RunStatus::Done, 100, Some(190)), 1000), Some(90));
        assert_eq!(duration(&run(RunStatus::Running, 100, None), 160), Some(60));
        assert_eq!(duration(&run(RunStatus::Lost, 100, None), 1000), None);
        assert_eq!(duration(&run(RunStatus::Skipped, 100, None), 1000), None);
        assert_eq!([45, 60, 200, 3600, 7500].map(span), ["45s", "1m", "3m 20s", "1h", "2h 5m"]);
    }
}
