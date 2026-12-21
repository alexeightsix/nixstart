//! The usage page ("shows all usage and analytics for both platforms"): the
//! limits, the tokens by day and model (usage.rs), and the heaviest chats.

use gpui::{AnyElement, Context, Div, div, prelude::*, px};

use super::*;
use crate::{
    agent::Agent,
    usage::{self, DAYS, Usage, Window as Limit},
};

/// The chart's colours, one per agent on every part of the page: darker than
/// the theme's iris and foam, which are too alike to tell apart side by side
/// (checked for colour blindness against BASE).
fn color(agent: Agent) -> u32 {
    match agent {
        Agent::Claude => 0x9a78d0,
        Agent::Codex => 0x2f9e8f,
    }
}

/// The chart's height, in px, and how many chats are listed.
const CHART: f32 = 140.;
const CHATS: usize = 8;

impl Drawer {
    pub(super) fn toggle_usage(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::Usage { View::Chat } else { View::Usage };
        if self.view == View::Usage {
            self.read_usage(cx);
        }
        cx.notify();
    }

    /// Reads the records again, off the UI thread; the page keeps what it had meanwhile.
    fn read_usage(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            let usage = cx.background_executor().spawn(async { usage::read() }).await;
            this.update(cx, |d, cx| {
                d.usage = Some(usage);
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    pub(super) fn usage_page(&self, cx: &mut Context<Self>) -> AnyElement {
        let page = div()
            .id("usage")
            .flex_1()
            .min_h_0()
            .overflow_y_scroll()
            .px_5()
            .py_4()
            .flex()
            .flex_col()
            .gap_6()
            .child(
                div()
                    .child(div().text_lg().text_color(rgb(TEXT)).child("Usage"))
                    .child(note("The last 30 days on this computer, in the drawer and in terminals. Tokens are new input and output; what is read again from the cache is counted apart.")),
            );
        let Some(usage) = &self.usage else {
            return page.child(note("Reading the agents' records…")).into_any_element();
        };
        page.child(section("Limits", self.limits(usage)))
            .child(section("Tokens", tiles(usage)))
            .child(section("By day", chart(usage)))
            .child(section("By model", models(usage)))
            .child(section("Heaviest chats in the drawer", self.heavy_chats(cx)))
            .into_any_element()
    }

    /// Each subscription's windows. Claude Code tells them to the chat that
    /// asked, so they are the latest Claude chat's.
    fn limits(&self, usage: &Usage) -> Div {
        let claude_windows = self.claude_limits.map_or(Vec::new(), |(_, l)| {
            vec![Limit { minutes: 300, used: l.five_hour, resets: None }, Limit { minutes: 10080, used: l.seven_day, resets: None }]
        });
        let card = |agent: Agent, windows: &[Limit], at: u64| {
            let rows = windows.iter().map(|w| {
                let name = match w.minutes {
                    m if m % 1440 == 0 => count(m as usize / 1440, "day"),
                    m => count(m as usize / 60, "hour"),
                };
                let resets = w.resets.map(|at| until(at)).unwrap_or_default();
                div()
                    .flex()
                    .items_center()
                    .gap_3()
                    .text_sm()
                    .child(div().w(gpui::rems(4.)).flex_none().text_color(rgb(SUBTLE)).child(name))
                    .child(bar(w.used as f32, if w.used > 0.9 { LOVE } else if w.used > 0.7 { GOLD } else { color(agent) }))
                    .child(div().flex_none().child(format!("{:.0}% used{resets}", w.used * 100.)))
            });
            let none = windows.is_empty().then(|| note(format!("Known after the next {} turn.", agent.name())));
            let at = (!windows.is_empty()).then(|| note(format!("As of {}", ago(std::time::UNIX_EPOCH + Duration::from_secs(at)))));
            tile().child(heading(agent)).children(rows).children(none).children(at)
        };
        div()
            .flex()
            .flex_wrap()
            .gap_3()
            .child(card(Agent::Claude, &claude_windows, self.claude_limits.map_or(0, |(at, _)| at)))
            .child(card(Agent::Codex, &usage.codex_limits, usage.codex_limits_at))
    }

    /// The drawer's chats that used the most; a click opens one.
    fn heavy_chats(&self, cx: &mut Context<Self>) -> Div {
        let mut chats: Vec<&Chat> = self.chats.iter().filter(|c| c.meta.input + c.meta.output > 0).collect();
        chats.sort_by_key(|c| std::cmp::Reverse(c.meta.input + c.meta.output));
        let rows = chats.into_iter().take(CHATS).map(|c| {
            let open = Self::act(cx, Action::Open { chat: c.id });
            // Only Claude Code works out what its tokens would cost.
            let cost = if c.meta.cost > 0. { format!("${:.2} API", c.meta.cost) } else { "–".into() };
            row([c.title.to_string(), c.agent.name().into(), tokens(c.meta.input), tokens(c.meta.output), cost])
                .id(("usage-chat", c.id))
                .cursor_pointer()
                .hover(|s| s.bg(white(0x0c)))
                .on_click(move |_, window, cx| open(window, cx))
        });
        div()
            .child(head(["Chat", "Agent", "Read", "Written", "Cost"]))
            .children(rows)
            .child(note("All time, cache included. The cost is what the API would charge; a subscription is not billed it."))
    }
}

/// Today, a week and 30 days: both agents' total, then each one's.
fn tiles(usage: &Usage) -> Div {
    let tiles = [(1, "Today"), (7, "Last 7 days"), (DAYS, "Last 30 days")].map(|(days, name)| {
        let parts = Agent::ALL.map(|agent| {
            let t = usage.total(Some(agent), days);
            div()
                .flex()
                .items_center()
                .gap_2()
                .text_xs()
                .text_color(rgb(SUBTLE))
                .child(swatch(agent))
                .child(div().flex_1().child(agent.name()))
                .child(div().text_color(rgb(TEXT)).child(tokens(t.fresh())))
                .child(format!("+ {} cached", tokens(t.cached)))
        });
        tile()
            .child(div().text_xs().text_color(rgb(SUBTLE)).child(name))
            .child(div().text_2xl().font_weight(gpui::FontWeight::SEMIBOLD).child(tokens(usage.total(None, days).fresh())))
            .children(parts)
    });
    div().flex().flex_wrap().gap_3().children(tiles)
}

/// A column per day, Claude's tokens under Codex's; the day's numbers show
/// under the pointer.
fn chart(usage: &Usage) -> Div {
    let days: Vec<(i64, [u64; 2])> =
        (usage.today - DAYS + 1..=usage.today).map(|day| (day, Agent::ALL.map(|agent| usage.on(agent, day)))).collect();
    let most = days.iter().map(|(_, n)| n.iter().sum::<u64>()).max().unwrap_or(0);
    if most == 0 {
        return div().child(note("Nothing yet."));
    }
    let top = nice(most);
    let columns = days.iter().map(|&(day, n)| {
        let text = format!("{}\n{}", usage::date(day), Agent::ALL.iter().zip(n).map(|(a, n)| format!("{}: {}", a.name(), tokens(n))).collect::<Vec<_>>().join("\n"));
        let height = |n: u64| px(n as f32 / top as f32 * CHART);
        // The top one has the round end; a gap keeps the two apart.
        let last = if n[1] > 0 { 1 } else { 0 };
        let parts = [1, 0].into_iter().filter(move |&i| n[i] > 0).map(move |i| {
            div().w_full().h(height(n[i]).max(px(1.))).when(i == last, |d| d.rounded_t(px(3.))).bg(rgb(color(Agent::ALL[i])))
        });
        div()
            .id(("usage-day", day as usize))
            .flex_1()
            .h_full()
            .flex()
            .justify_center()
            .hover(|s| s.bg(white(0x0c)))
            .tooltip(move |_, cx| cx.new(|_| ui::Tooltip(text.clone().into())).into())
            .child(div().w_full().max_w(px(20.)).mx(px(1.5)).h_full().flex().flex_col().justify_end().gap(px(2.)).children(parts))
    });
    let axis = |n: u64| div().text_xs().text_color(rgb(MUTED)).child(tokens(n));
    let label = |day: i64| div().child(usage::date(day)[5..].to_string());
    let legend = Agent::ALL.map(|agent| div().flex().items_center().gap_1p5().child(swatch(agent)).child(agent.name()));
    div()
        .flex()
        .flex_col()
        .gap_2()
        .child(div().flex().gap_4().text_xs().text_color(rgb(SUBTLE)).children(legend))
        .child(
            div()
                .flex()
                .gap_2()
                .child(div().w(gpui::rems(2.5)).flex_none().h(px(CHART)).flex().flex_col().justify_between().items_end().child(axis(top)).child(axis(0)))
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .child(div().h(px(CHART)).flex().items_end().border_t_1().border_b_1().border_color(white(0x14)).children(columns))
                        .child(
                            div()
                                .pt_1()
                                .flex()
                                .justify_between()
                                .text_xs()
                                .text_color(rgb(MUTED))
                                .child(label(usage.today - DAYS + 1))
                                .child(label(usage.today - DAYS / 2))
                                .child("today"),
                        ),
                ),
        )
}

/// The next of 1, 2 or 5 times a power of ten: the axis' end (the schedules chart's too).
pub(super) fn nice(n: u64) -> u64 {
    let mut unit = 1;
    loop {
        if let Some(end) = [1, 2, 5].into_iter().map(|k| k * unit).find(|end| *end >= n) {
            return end;
        }
        unit *= 10;
    }
}

fn models(usage: &Usage) -> Div {
    let rows = usage.models().into_iter().map(|(agent, model, t)| {
        row([model_name(&model), agent.name().into(), tokens(t.input), tokens(t.cached), tokens(t.output)])
    });
    div().child(head(["Model", "Agent", "Input", "Cached", "Output"])).children(rows)
}

/// "· resets in 2h", for a Unix time.
fn until(at: u64) -> String {
    let left = (std::time::UNIX_EPOCH + Duration::from_secs(at)).duration_since(std::time::SystemTime::now());
    match left.map_or(0, |d| d.as_secs()) {
        0 => " · has started over".into(),
        s if s < 3600 => format!(" · resets in {}m", s / 60 + 1),
        s if s < 86400 => format!(" · resets in {}h", s / 3600),
        s => format!(" · resets in {}d", s / 86400),
    }
}

pub(super) fn section(title: &'static str, body: Div) -> Div {
    div().flex().flex_col().gap_2().child(div().text_sm().font_weight(gpui::FontWeight::SEMIBOLD).text_color(rgb(TEXT)).child(title)).child(body)
}

pub(super) fn note(text: impl Into<SharedString>) -> Div {
    div().pt_1().text_xs().text_color(rgb(MUTED)).child(text.into())
}

fn tile() -> Div {
    div()
        .flex_1()
        .min_w(gpui::rems(15.))
        .p_3()
        .flex()
        .flex_col()
        .gap_1p5()
        .rounded_lg()
        .border_1()
        .border_color(white(0x12))
        .bg(rgb(SURFACE))
}

fn heading(agent: Agent) -> Div {
    div().flex().items_center().gap_2().text_sm().child(swatch(agent)).child(agent.name())
}

fn swatch(agent: Agent) -> Div {
    div().flex_none().size(px(8.)).rounded(px(2.)).bg(rgb(color(agent)))
}

/// A bar filled to `fraction`.
fn bar(fraction: f32, color: u32) -> Div {
    div()
        .flex_1()
        .min_w(px(40.))
        .h(px(6.))
        .rounded_full()
        .bg(white(0x14))
        .child(div().h_full().w(gpui::relative(fraction.clamp(0., 1.))).rounded_full().bg(rgb(color)))
}

/// A table's row: a name, then the other columns lined up at the right.
pub(super) fn row<const N: usize, E: IntoElement>(cells: [E; N]) -> Div {
    let mut cells = cells.into_iter();
    let name = cells.next().expect("a row has a name");
    div()
        .flex()
        .items_center()
        .gap_3()
        .px_2()
        .py_1p5()
        .rounded_md()
        .text_sm()
        .child(div().flex_1().min_w_0().truncate().child(name))
        .children(cells.map(|cell| div().w(gpui::rems(5.)).flex_none().text_right().text_color(rgb(SUBTLE)).child(cell)))
}

pub(super) fn head<const N: usize>(names: [&'static str; N]) -> Div {
    row(names).text_xs().border_b_1().border_color(white(0x12)).text_color(rgb(MUTED))
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_axis_ends_on_a_round_number() {
        assert_eq!([1, 3, 10, 11, 4_200_000].map(super::nice), [1, 5, 10, 20, 5_000_000]);
    }
}
