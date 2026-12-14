//! The tab bar: the tabs, and the drawer's own buttons, along the edge
//! `TabSide` names: a row on the top or bottom, a column on the left or right.

use gpui::{AnyElement, Context, div, prelude::*, px};
use serde::{Deserialize, Serialize};

use super::*;

/// The edge the tab bar is on.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum TabSide {
    #[default]
    Top,
    Right,
    Bottom,
    Left,
}

impl TabSide {
    /// A column of tabs rather than a row.
    pub fn vertical(self) -> bool {
        matches!(self, Self::Left | Self::Right)
    }

    /// Every edge, in the settings page's order.
    pub const ALL: [Self; 4] = [Self::Top, Self::Right, Self::Bottom, Self::Left];

    pub fn label(self) -> &'static str {
        match self {
            Self::Top => "Top",
            Self::Right => "Right",
            Self::Bottom => "Bottom",
            Self::Left => "Left",
        }
    }
}

impl Drawer {
    /// A chat's title, or the field editing it.
    pub(super) fn title(&self, chat: &Chat) -> AnyElement {
        match &self.renaming {
            Some((id, prompt)) if *id == chat.id => text_field(prompt).into_any_element(),
            _ => chat.title.clone().into_any_element(),
        }
    }

    pub(super) fn tab_bar(&mut self, cx: &mut Context<Self>) -> impl IntoElement {
        let ids = self.tab_order();
        // Brings a newly shown chat's tab into view, once: the strip
        // otherwise scrolls freely with the wheel.
        if self.scrolled_to != Some(self.active) {
            if let Some(index) = ids.iter().position(|id| *id == self.active) {
                self.tab_scroll.scroll_to_item(index);
            }
            self.scrolled_to = Some(self.active);
        }
        let order: Vec<&Chat> = ids.into_iter().filter_map(|id| self.chat(id)).collect();
        let this = cx.weak_entity();
        let tabs = order.into_iter().map(|chat| {
            let id = chat.id;
            let current = self.view == View::Chat && id == self.active;
            // The bar's marks (home/desktop/wm/statusbar.nix): waiting, working, unread.
            let status = if chat.waiting() {
                Some(("󰝥", LOVE, false))
            } else if chat.busy {
                Some(("󰝦", GOLD, true))
            } else if chat.unread {
                Some(("󰝥", FOAM, false))
            } else {
                None
            };
            ui::Tab::new(("tab", id), self.title(chat), current)
                .when_some(status, |tab, (glyph, color, working)| tab.status(glyph, color, working))
                .pinned(chat.pinned)
                // How far along its plan is, while it has one.
                .when_some(chat.todo().filter(|t| !t.is_empty()), |tab, todo| {
                    tab.progress(todo.iter().filter(|e| e.status == "completed").count(), todo.len())
                })
                .on_select(Self::act(cx, Action::Open { chat: id }))
                .on_rename(Self::act(cx, Action::StartRename { chat: Some(id) }))
                .on_close(Self::act(cx, Action::Close { chat: Some(id) }))
                .on_pin(Self::act(cx, Action::Pin { chat: Some(id), pinned: !chat.pinned }))
                .on_menu(Self::on_value(&this, move |d, at, cx| {
                    d.context = Some((at, MenuFor::Tab(id)));
                    cx.notify();
                }))
                .draggable(
                    ui::DraggedTab { key: id, title: chat.title.clone() },
                    Self::on_value(&this, move |d, dragged, cx| d.dispatch(Action::MoveTab { chat: dragged, to: id }, cx)),
                )
        });
        let act = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let search = if self.search.is_some() { Action::CloseSearch } else { Action::Search { query: None } };
        let side = self.tab_side;
        let vertical = side.vertical();
        let collapsed = vertical && self.tabs_collapsed;
        let style = match (vertical, collapsed) {
            (false, _) => ui::TabStyle::Pill,
            (true, false) => ui::TabStyle::Row,
            (true, true) => ui::TabStyle::Dot,
        };
        let tabs = div()
            .id("tabs")
            .flex()
            .flex_1()
            .gap_0p5()
            .track_scroll(&self.tab_scroll)
            .children(tabs.map(|tab| tab.style(style)));
        // The wheel scrolls it along: sideways in a row, down a column.
        let tabs = if vertical { tabs.flex_col().min_h_0().overflow_y_scroll() } else { tabs.overflow_x_scroll() };
        let buttons = [
            ui::icon_toggle("search", "󰍉", self.search.is_some()).on_click(act(search)),
            ui::icon_toggle("history", "󰋚", self.view == View::History).on_click(act(Action::ToggleHistory)),
            ui::icon_toggle("settings", "󰒓", self.view == View::Settings).on_click(act(Action::ToggleSettings)),
            ui::icon_button("reload", "󰑓").on_click(act(Action::Reload)),
            ui::icon_button("close-drawer", "󰅖").on_click(act(Action::Hide)),
        ];
        let new_chat = ui::icon_button("new-chat", "󰐕").on_click(act(Action::NewChat));
        let bar = div()
            .flex()
            .gap_2()
            .p_2()
            .border_color(white(0x0e))
            .map(|d| match side {
                TabSide::Top => d.border_b_1(),
                TabSide::Bottom => d.border_t_1(),
                TabSide::Left => d.border_r_1(),
                TabSide::Right => d.border_l_1(),
            });
        if !vertical {
            return bar.items_center().child(tabs).child(new_chat).children(buttons);
        }
        // A sidebar, as herdr has: a header with new chat and collapse, the
        // tabs as rows with their mark on the left, the buttons at the foot.
        // Collapsed, the marks alone in a narrow strip.
        let toward_edge = (side == TabSide::Left) != collapsed;
        let fold = ui::icon_button("fold-tabs", if toward_edge { "󰄽" } else { "󰄾" })
            .on_click(act(Action::TabBar { side: None, collapsed: Some(!collapsed) }));
        let header = div().flex().items_center().gap_2().pb_1().map(|d| {
            if collapsed {
                d.flex_col().child(fold).child(new_chat)
            } else {
                d.child(div().flex_1().pl_2().text_xs().text_color(rgb(MUTED)).child("Chats")).child(new_chat).child(fold)
            }
        });
        let foot = div().flex().items_center().gap_2().pt_1().when(collapsed, |d| d.flex_col()).when(!collapsed, |d| d.flex_wrap()).children(buttons);
        bar.flex_col()
            .flex_none()
            .w(px(if collapsed { 44. } else { 220. }))
            .when(collapsed, |d| d.items_center())
            .child(header)
            .child(tabs)
            .child(foot)
    }
}
