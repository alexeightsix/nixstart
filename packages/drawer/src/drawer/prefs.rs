//! The settings page ("font size, tab pos, zoom should be in a settings
//! page"): the drawer's own settings, where the history is shown. A chat's
//! settings (model, effort, mode) stay as chips under its prompt.

use gpui::{Context, div, prelude::*};

use super::*;

impl Drawer {
    pub(super) fn toggle_settings(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::Settings { View::Chat } else { View::Settings };
        cx.notify();
    }

    pub(super) fn prefs(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let act = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let row = |label: &'static str, control: gpui::Div| {
            div()
                .flex()
                .items_center()
                .justify_between()
                .gap_4()
                .py_3()
                .border_b_1()
                .border_color(white(0x0a))
                .child(div().text_sm().text_color(rgb(TEXT)).child(label))
                .child(control)
        };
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
        // Steps of 5, and the presets across the range; the number resets it.
        let opacity = ui::segmented(
            std::iter::once(ui::chip("opacity-less", "−", false).on_click(act(Action::Opacity { percent: self.opacity - 5. })))
                .chain([25, 50, 75, 100].map(|p| {
                    ui::chip(("opacity", p as usize), format!("{p}%"), self.opacity == p as f32)
                        .on_click(act(Action::Opacity { percent: p as f32 }))
                }))
                .chain([
                    ui::chip("opacity-now", format!("{}%", self.opacity as i32), false)
                        .on_click(act(Action::Opacity { percent: default_opacity() })),
                    ui::chip("opacity-more", "+", false).on_click(act(Action::Opacity { percent: self.opacity + 5. })),
                ]),
        );
        let collapsed = ui::segmented(vec![
            ui::chip("tabs-open", "Names", !self.tabs_collapsed).on_click(act(Action::TabBar { side: None, collapsed: Some(false) })),
            ui::chip("tabs-folded", "Marks", self.tabs_collapsed).on_click(act(Action::TabBar { side: None, collapsed: Some(true) })),
        ]);
        div()
            .id("settings")
            .flex_1()
            .min_h_0()
            .overflow_y_scroll()
            .px_5()
            .py_4()
            .child(div().pb_2().text_lg().text_color(rgb(TEXT)).child("Settings"))
            .child(row("Width", ui::segmented(width)))
            .child(row("Text size", text))
            .child(row("Opacity", opacity))
            .child(row("Tab bar", ui::segmented(sides)))
            .when(self.tab_side.vertical(), |d| d.child(row("Side tab bar shows", collapsed)))
    }
}
