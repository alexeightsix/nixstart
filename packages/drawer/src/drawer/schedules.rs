//! The schedules page ("a dashboard of scheduled chats and every run they
//! made"): each scheduled chat, with what can be done to it, and its runs as
//! a table or a graph (schedules_chart.rs).

use gpui::{AnyElement, App, Context, Div, div, prelude::*};

use super::{
    schedules_chart::{duration, span},
    usage::{head, note, row, section},
    *,
};
use crate::schedule::{self, Run, RunStatus};

/// How many runs the table shows, the newest.
const ROWS: usize = 200;

impl Drawer {
    /// Shows or leaves the schedules page.
    pub(super) fn toggle_schedules(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::Schedules { View::Chat } else { View::Schedules };
        cx.notify();
    }

    pub(super) fn schedules_page(&self, cx: &mut Context<Self>) -> AnyElement {
        let now = schedule::now();
        let runs = runs(&self.chats);
        let scheduled: Vec<&Chat> = self.chats.iter().filter(|c| c.schedule.is_some()).collect();
        let (today, used) = today(&runs, now, self.utc_offset);
        let summary = format!("{} · {} today · {} tokens today", count(scheduled.len(), "schedule"), count(today, "run"), tokens(used));
        let pick = |graph: bool, cx: &mut Context<Self>| {
            let set = Self::act(cx, Action::SchedulesLayout { graph });
            move |_: &gpui::ClickEvent, window: &mut gpui::Window, cx: &mut App| set(window, cx)
        };
        let layout = ui::segmented(vec![
            ui::chip("schedules-table", "Table", !self.schedules_graph).on_click(pick(false, cx)),
            ui::chip("schedules-graph", "Graph", self.schedules_graph).on_click(pick(true, cx)),
        ]);
        let title = div()
            .flex_1()
            .flex()
            .flex_col()
            .gap_1()
            .child(div().text_lg().text_color(rgb(TEXT)).child("Schedules"))
            .child(div().text_xs().text_color(rgb(MUTED)).child(summary));
        let page = div()
            .id("schedules")
            .flex_1()
            .min_h_0()
            .overflow_y_scroll()
            .px_5()
            .py_4()
            .flex()
            .flex_col()
            .gap_6()
            .child(div().flex().items_center().gap_2().child(title).child(layout));
        let list = if scheduled.is_empty() {
            note("No chat has a schedule. Write a message in a chat's prompt, then schedule it from its menu.")
        } else {
            div().child(head(["Chat", "Runs", "Tokens", "Cost"])).children(scheduled.into_iter().map(|c| self.schedule_row(c, now, cx)))
        };
        let runs = if runs.is_empty() {
            note("No runs yet.")
        } else if self.schedules_graph {
            super::schedules_chart::runs_chart(&runs, self.utc_offset, cx)
        } else {
            self.runs_table(&runs, now, cx)
        };
        page.child(section("Scheduled chats", list)).child(section("Runs", runs)).into_any_element()
    }

    /// A scheduled chat: its title (a click opens it), when it runs and how
    /// its last run went, what its runs used; and the read-only bar's chips.
    fn schedule_row(&self, c: &Chat, now: u64, cx: &mut Context<Self>) -> Div {
        let s = c.schedule.as_ref().expect("scheduled");
        let id = Some(c.id);
        let on = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let next = if s.paused {
            "paused".to_string()
        } else {
            s.next(now, self.utc_offset).map_or("not within a week".into(), |at| format!("next {}", schedule::when(at, now, self.utc_offset)))
        };
        let last = c.runs.last().map(|r| {
            div().flex().gap_1().child("· last").child(status(r.status)).child(schedule::when(r.at, now, self.utc_offset))
        });
        let name = div()
            .flex()
            .flex_col()
            .child(div().truncate().text_color(rgb(TEXT)).child(c.title.clone()))
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .gap_1()
                    .text_xs()
                    .text_color(rgb(MUTED))
                    .child(div().font_family(MONO).child(s.cron.clone()))
                    .child(format!("· {next}"))
                    .children(last),
            );
        let open = on(Action::Open { chat: c.id });
        let used: u64 = c.runs.iter().map(|r| r.input + r.output).sum();
        let cost: f64 = c.runs.iter().map(|r| r.cost).sum();
        let cells = [name, div().child(c.runs.len().to_string()), div().child(tokens(used)), div().child(dollars(cost))];
        let pause = Action::Schedule { chat: id, cron: None, text: None, paused: Some(!s.paused) };
        let chips = div()
            .flex()
            .flex_wrap()
            .gap_1()
            .px_2()
            .child(ui::chip(("sched-run", c.id), "󰐊 Run now", false).on_click(on(Action::RunSchedule { chat: id })))
            .child(ui::chip(("sched-pause", c.id), if s.paused { "󰐊 Resume" } else { "󰏤 Pause" }, s.paused).on_click(on(pause)))
            .child(ui::chip(("sched-delete", c.id), "󰆴 Delete", false).on_click(on(Action::Delete { chat: id })));
        div()
            .pb_2()
            .child(row(cells).id(("sched-chat", c.id)).cursor_pointer().hover(|s| s.bg(white(0x0c))).on_click(open))
            .child(chips)
    }

    /// Every run, newest first, `ROWS` at most; a click opens its chat. Its
    /// status goes with its name, so the name keeps room in a narrow drawer.
    fn runs_table(&self, runs: &[(&Chat, &Run)], now: u64, cx: &mut Context<Self>) -> Div {
        let rows = runs.iter().rev().take(ROWS).enumerate().map(|(i, (c, r))| {
            let open = Self::act(cx, Action::Open { chat: c.id });
            let name = div()
                .flex()
                .flex_col()
                .child(div().truncate().child(c.title.clone()))
                .child(div().flex().gap_1().text_xs().text_color(rgb(MUTED)).child(status(r.status)).child(schedule::when(r.at, now, self.utc_offset)));
            let took = match r.status {
                RunStatus::Running => "running…".into(),
                _ => duration(r, now).map_or("–".into(), span),
            };
            // What it used of the machine, under how long it took.
            let took = div().flex().flex_col().child(took).children(r.load.text().map(|l| div().text_xs().text_color(rgb(MUTED)).child(l)));
            let cells = [name, took, div().child(tokens(r.input + r.output)), div().child(dollars(r.cost))];
            row(cells).id(("sched-run-row", i)).cursor_pointer().hover(|s| s.bg(white(0x0c))).on_click(move |_, window, cx| open(window, cx))
        });
        let more = (runs.len() > ROWS).then(|| note(format!("The newest {ROWS} of {} runs; `drawer ctl runs` has them all.", runs.len())));
        div().child(head(["Chat · run", "Took", "Tokens", "Cost"])).children(rows).children(more)
    }
}

/// Every run of every chat, its schedule taken away or not, oldest first.
fn runs(chats: &[Chat]) -> Vec<(&Chat, &Run)> {
    let mut runs: Vec<(&Chat, &Run)> = chats.iter().flat_map(|c| c.runs.iter().map(move |r| (c, r))).collect();
    runs.sort_by_key(|(c, r)| (r.at, c.id));
    runs
}

/// How many runs started today (local time), the skipped ones not, and the tokens they used.
fn today(runs: &[(&Chat, &Run)], now: u64, offset: i64) -> (usize, u64) {
    let day = |t: u64| (t as i64 + offset).div_euclid(86400);
    let today: Vec<&Run> = runs.iter().map(|(_, r)| *r).filter(|r| day(r.at) == day(now) && !matches!(r.status, RunStatus::Skipped | RunStatus::NoTokens)).collect();
    (today.len(), today.iter().map(|r| r.input + r.output).sum())
}

fn dollars(cost: f64) -> String {
    if cost > 0. { format!("${cost:.2}") } else { "–".into() }
}

/// A run's status, in its colour.
fn status(status: RunStatus) -> Div {
    let (name, color) = match status {
        RunStatus::Done => ("done", FOAM),
        RunStatus::Failed => ("failed", LOVE),
        RunStatus::Running => ("running", GOLD),
        RunStatus::Skipped => ("skipped", MUTED),
        RunStatus::Lost => ("lost", MUTED),
        RunStatus::NoTokens => ("no tokens", LOVE),
    };
    div().text_color(rgb(color)).child(name)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(at: u64, input: u64) -> Run {
        Run { at, end: Some(at + 30), status: RunStatus::Done, input, output: 1, cost: 0., from: (0, 0, 0.), load: Default::default() }
    }

    #[test]
    fn runs_oldest_first_and_today_in_local_time() {
        let nine = 1_797_516_000; // 9:00 in Toronto, Thu 2026-12-17
        let toronto = -5 * 3600;
        let mut a = Chat::new(1);
        a.runs = vec![run(nine - 86400, 10), run(nine, 20)];
        // Its schedule taken away: its runs still count.
        let mut b = Chat::new(2);
        b.runs = vec![run(nine - 3600 * 10, 5), Run { status: RunStatus::Skipped, ..run(nine - 60, 0) }];
        let chats = [a, b];
        let runs = runs(&chats);
        assert_eq!(runs.iter().map(|(c, r)| (c.id, r.input)).collect::<Vec<_>>(), [(1, 10), (2, 5), (2, 0), (1, 20)]);
        // 4:00 UTC is today in UTC, but 23:00 the night before in Toronto; the skipped run never ran.
        assert_eq!(today(&runs, nine, toronto), (1, 21));
        assert_eq!(today(&runs, nine, 0), (2, 27));
    }
}
