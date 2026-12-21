//! The settings page ("font size, tab pos, zoom should be in a settings
//! page"): the drawer's own settings, where the history is shown. A chat's
//! settings (model, effort, mode) stay as chips under its prompt.

use gpui::{Context, div, prelude::*};

use super::*;

impl Drawer {
    pub(super) fn toggle_settings(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::Settings { View::Chat } else { View::Settings };
        if self.view == View::Settings {
            self.look_at_audio(cx);
        }
        cx.notify();
    }

    pub(super) fn prefs(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let act = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let row = |label: &str, control: gpui::Div| ui::setting_row(label.to_string(), control);
        let width = PRESETS.map(|percent| {
            let lit = self.width == percent_of(self.area, percent as f32);
            ui::chip(("size", percent as usize), format!("{percent}%"), lit).on_click(act(Action::Resize { percent: percent as f32 }))
        });
        let sides = TabSide::ALL.map(|side| {
            ui::chip(("tab-side", side as usize), side.label(), side == self.tab_side)
                .on_click(act(Action::TabBar { side: Some(side), collapsed: None }))
        });
        let text = ui::segmented(vec![
            ui::chip("text-smaller", "A−", false).on_click(act(Action::TextSize { size: self.text_size - 1. })),
            ui::chip("text-size", format!("{}", self.text_size as i32), false).on_click(act(Action::TextSize { size: TEXT_SIZE })),
            ui::chip("text-larger", "A+", false).on_click(act(Action::TextSize { size: self.text_size + 1. })),
        ]);
        // Off (opaque), then steps of 5 and presets across 25 to 95.
        let set = |percent: f32| act(Action::Opacity { percent: Some(percent), transparent: None });
        let lit = |p: f32| self.transparent && self.opacity == p;
        let opacity = ui::segmented(
            [
                ui::chip("opacity-off", "Off", !self.transparent).on_click(act(Action::Opacity { percent: None, transparent: Some(false) })),
                ui::chip("opacity-less", "−", false).on_click(set(self.opacity - 5.)),
            ]
            .into_iter()
            .chain([25, 50, 75, 95].map(|p| ui::chip(("opacity", p as usize), format!("{p}%"), lit(p as f32)).on_click(set(p as f32))))
            .chain([ui::chip("opacity-more", "+", false).on_click(set(self.opacity + 5.))]),
        );
        let opacity_label = if self.transparent { format!("Opacity {}%", self.opacity as i32) } else { "Opacity off".into() };
        let agent_keys = ui::segmented(AGENT_KEYS.map(|key| {
            ui::chip(("agent-key", key as usize), key.to_string(), key == self.agent_key)
                .on_click(act(Action::AgentKey { key: key.to_string() }))
        }));
        let collapsed = ui::segmented(vec![
            ui::chip("tabs-open", "Names", !self.tabs_collapsed).on_click(act(Action::TabBar { side: None, collapsed: Some(false) })),
            ui::chip("tabs-folded", "Marks", self.tabs_collapsed).on_click(act(Action::TabBar { side: None, collapsed: Some(true) })),
        ]);
        // Each chip sets the side (`left`) or the folding (`collapsed`); lit when `lit` is true of it.
        let sidebar = |chips: &[(&'static str, Option<bool>, Option<bool>)], lit: &dyn Fn(bool) -> bool| {
            ui::segmented(chips.iter().map(|&(label, left, collapsed)| {
                ui::chip((label, 0usize), label, lit(left.or(collapsed).unwrap_or(false)))
                    .on_click(act(Action::TodoSidebar { collapsed, left, width: None }))
            }).collect::<Vec<_>>())
        };
        div()
            .id("settings")
            .flex_1()
            .min_h_0()
            .overflow_y_scroll()
            .track_scroll(&self.settings_scroll)
            .px_5()
            .py_4()
            .child(div().pb_2().text_lg().text_color(rgb(TEXT)).child("Settings"))
            .child(row("Width", ui::segmented(width)))
            .child(row("Text size", text))
            .child(row(&opacity_label, opacity))
            .child(row("Key to mention a chat", agent_keys))
            .child(row("Tab bar", ui::segmented(sides)))
            .when(self.tab_side.vertical(), |d| d.child(row("Side tab bar shows", collapsed)))
            .child(row("Notifications", ui::segmented(BannerPosition::ALL.map(|p| {
                ui::chip(("banner-position", p as usize), p.label(), p == self.banner_position)
                    .on_click(act(Action::BannerPosition { position: p }))
            }))))
            .child(row("Diffs", ui::segmented(vec![
                ui::chip("diff-unified", "Unified", !self.diff_split).on_click(act(Action::DiffView { split: false })),
                ui::chip("diff-split", "Side by side", self.diff_split).on_click(act(Action::DiffView { split: true })),
            ])))
            .child(row("Todos page", ui::segmented(vec![
                ui::chip("todos-list", "List", !self.todos_board).on_click(act(Action::TodosLayout { board: false })),
                ui::chip("todos-board", "Board", self.todos_board).on_click(act(Action::TodosLayout { board: true })),
            ])))
            .child(row("Schedules page", ui::segmented(vec![
                ui::chip("schedules-table", "Table", !self.schedules_graph).on_click(act(Action::SchedulesLayout { graph: false })),
                ui::chip("schedules-graph", "Graph", self.schedules_graph).on_click(act(Action::SchedulesLayout { graph: true })),
            ])))
            .child(div().pt_4().pb_1().text_sm().text_color(rgb(SUBTLE)).child("Layout"))
            .child(row("Plan and widgets", sidebar(&[("Left", Some(true), None), ("Right", Some(false), None)], &|l| l == self.todo_left)))
            .child(row("Widgets show", sidebar(&[("Whole", None, Some(false)), ("A strip", None, Some(true))], &|c| c == self.todo_collapsed)))
            .child(row("Widgets width", ui::segmented(SIDEBAR_WIDTHS.map(|w| {
                ui::chip(("sidebar-width", w as usize), format!("{w}px"), self.todo_width == w as f32)
                    .on_click(act(Action::TodoSidebar { collapsed: None, left: None, width: Some(w as f32) }))
            }))))
            .child(div().pt_1().pb_4().text_xs().text_color(rgb(MUTED)).child("Agents add widgets; where they go is yours. Drag a widget onto another to take its place."))
            .children(agent::Agent::ALL.map(|agent| self.model_prefs(agent, cx)))
            .child(self.voice_prefs(cx))
    }

    /// `agent`'s models, lit while the model menu shows them.
    fn model_prefs(&self, agent: agent::Agent, cx: &mut Context<Self>) -> gpui::Div {
        let known = self.models.get(&agent).map_or(&[][..], |m| m);
        let chips = known.iter().enumerate().map(|(i, (value, name))| {
            let shown = !self.hidden_models.contains(value);
            let toggle = Self::act(cx, Action::ShowModel { model: value.clone(), shown: !shown });
            ui::chip((agent.name(), i), name.clone(), shown).on_click(move |_, window, cx| toggle(window, cx))
        });
        let chips = div().flex().flex_1().flex_wrap().justify_end().gap_1().children(chips);
        let chips = chips.when(known.is_empty(), |d| {
            d.child(div().text_xs().text_color(rgb(MUTED)).child(format!("Listed once a {} chat has started", agent.name())))
        });
        ui::setting_row(format!("{} models in the menu", agent.name()), chips)
    }
}

/// The widths the settings page offers the plan and widgets, in px.
const SIDEBAR_WIDTHS: [u32; 4] = [200, 240, 320, 400];
