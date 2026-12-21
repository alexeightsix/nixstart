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
            Some((id, prompt)) if *id == chat.id && self.tagging.is_none() && !self.naming_tab && self.field.is_none() && self.asking_title().is_none() => text_field(prompt).into_any_element(),
            _ => chat.title.clone().into_any_element(),
        }
    }

    /// The hovered tab's full title, in a popup by the pointer.
    pub(super) fn tab_popup(&self) -> Option<AnyElement> {
        let (title, at) = self.hovered_tab.clone()?;
        let popup = div()
            .ml_4()
            .mt_4()
            .max_w(px(420.))
            .px_3()
            .py_1p5()
            .rounded_lg()
            .bg(rgb(OVERLAY))
            .border_1()
            .border_color(white(0x18))
            .shadow_lg()
            .text_xs()
            .text_color(rgb(TEXT))
            .child(title);
        Some(gpui::deferred(gpui::anchored().position(at).child(popup)).into_any_element())
    }

    /// Chat `id`'s entry in the strip of its tab's chats, or (`whole`) its
    /// tab's in the tab bar, which sums up the chats in it.
    pub(super) fn tab_entry(&self, id: usize, whole: bool, listed: bool, cx: &Context<Self>) -> Option<ui::Tab> {
        let chat = self.chat(id)?;
        let folder = chat.in_folder.clone();
        // A tab of one chat, never named, is that chat.
        let grouped = whole && self.grouped(id);
        let ids = if whole { self.tab_chats(id) } else { vec![id] };
        let chats: Vec<&Chat> = ids.iter().filter_map(|&id| self.chat(id)).collect();
        let title = if grouped { self.tab_title(id) } else { chat.title.clone() };
        let label = match &self.renaming {
            Some((renaming, prompt)) if grouped && self.naming_tab && ids.contains(renaming) => text_field(prompt).into_any_element(),
            _ if grouped => title.clone().into_any_element(),
            _ => self.title(chat),
        };
        let current = self.view == View::Chat && if whole { ids.contains(&self.active) } else { id == self.active };
        // The bar's marks (home/desktop/wm/statusbar.nix): waiting, working, unread.
        let status = if chats.iter().any(|c| c.waiting()) {
            Some(("󰝥", LOVE, false))
        } else if chats.iter().any(|c| c.busy) {
            Some(("󰝦", GOLD, true))
        } else if chats.iter().any(|c| c.unread) {
            Some(("󰝥", FOAM, false))
        } else {
            history::schedule_mark(chat).map(|(glyph, color)| (glyph, color, false))
        };
        // How far along its plan is, while it has one.
        let todo: Vec<&agent::PlanEntry> = chats.iter().filter_map(|c| c.todo()).flatten().collect();
        let pinned = chats.iter().any(|c| c.pinned);
        // Read aloud, or muted from here.
        let talking = self.talking().filter(|t| ids.contains(t)).map(|t| (t, false));
        let sound = talking.or_else(|| chats.iter().find(|c| c.muted).map(|c| (c.id, true)));
        let popup = if grouped { format!("{title}  ·  {}", count(ids.len(), "chat")) } else { format!("{title}  ·  chat {id}") };
        let this = cx.weak_entity();
        let tab = ui::Tab::new((if whole { "tab" } else { "tab-chat" }, id), label, current)
            .when_some(status, |tab, (glyph, color, working)| tab.status(glyph, color, working))
            .pinned(pinned)
            .when_some(sound, |tab, (chat, muted)| {
                tab.sound(muted, Self::act(cx, Action::Mute { chat: Some(chat), muted: !muted }))
            })
            // The user talking into it: the speaker too ("show a speaker icon too"); a click drops it.
            .when(self.dictating().is_some_and(|c| ids.contains(&c)), |tab| tab.sound(false, Self::act(cx, Action::CancelDictation)))
            .when(!todo.is_empty(), |tab| tab.progress(todo.iter().filter(|e| e.status == "completed").count(), todo.len()))
            .on_select(Self::act(cx, Action::Open { chat: id }))
            .on_rename(Self::act(cx, Action::StartRename { chat: Some(id), tab: whole }))
            .on_close(Self::act(cx, Action::Close { chat: Some(id), tab: whole }))
            .on_pin(Self::act(cx, Action::Pin { chat: Some(id), pinned: !pinned, tab: whole }))
            // The full title in a popup, as a row cuts a long one off.
            .on_hover({
                let this = this.clone();
                move |hovered, window, cx| {
                    let at = window.mouse_position();
                    this.update(cx, |d, cx| {
                        if hovered {
                            d.hovered_tab = Some((popup.clone(), at));
                        } else if d.hovered_tab.as_ref().is_some_and(|(t, _)| *t == popup) {
                            d.hovered_tab = None;
                        }
                        cx.notify();
                    })
                    .ok();
                }
            })
            .on_menu(Self::on_value(&this, move |d, at, cx| {
                d.context = Some((at, if grouped { MenuFor::Group(id) } else { MenuFor::Tab(id) }));
                cx.notify();
            }))
            .draggable(
                ui::DraggedTab { key: id, whole, title },
                Self::on_value(&this, move |d, dragged: ui::DraggedTab, cx| {
                    // In the chat list, a chat dropped on one in another folder goes into that folder.
                    if listed && d.chat(dragged.key).is_some_and(|c| c.in_folder != folder) {
                        return d.dispatch(Action::FileChat { chat: Some(dragged.key), folder: folder.clone(), tab: dragged.whole }, cx);
                    }
                    if whole && dragged.whole {
                        return d.dispatch(Action::MoveTab { chat: dragged.key, to: id }, cx);
                    }
                    // Into this tab: the chat, or every chat of a whole tab.
                    let moving = if dragged.whole { d.tab_chats(dragged.key) } else { vec![dragged.key] };
                    for chat in moving {
                        d.dispatch(Action::MoveChat { chat: Some(chat), to: Some(id) }, cx);
                    }
                }),
            );
        Some(tab)
    }

    /// The chats of the tab on screen, over them, and a button for one more;
    /// nothing while the tab is one chat.
    pub(super) fn chat_strip(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        if !self.grouped(self.active) {
            return None;
        }
        let chats: Vec<ui::Tab> = self.tab_chats(self.active).into_iter().filter_map(|id| self.tab_entry(id, false, false, cx)).collect();
        let new = ui::chip("new-chat-here", "󰐕 chat", false)
            .on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::NewChat { here: true, folder: None, background: false, parent: None }, cx)));
        Some(
            div()
                .id("tab-chats")
                .flex_none()
                .flex()
                .items_center()
                .gap_0p5()
                .px_2()
                .py_1()
                .border_b_1()
                .border_color(white(0x0e))
                .overflow_x_scroll()
                .children(chats)
                .child(div().flex_none().pl_1().child(new))
                .into_any_element(),
        )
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
        let side = self.tab_side;
        let vertical = side.vertical();
        let collapsed = vertical && self.tabs_collapsed;
        // A side bar lists the open chats by folder and project; a row or a folded strip, the open tabs.
        let tabs: Vec<AnyElement> = if vertical && !collapsed {
            self.chat_list(true, false, cx)
        } else {
            let style = if collapsed { ui::TabStyle::Dot } else { ui::TabStyle::Pill };
            ids.into_iter().filter_map(|id| self.tab_entry(id, true, false, cx)).map(|t| t.style(style).into_any_element()).collect()
        };
        let act = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let search = if self.search.is_some() { Action::CloseSearch } else { Action::Search { query: None } };
        let tabs = div()
            .id("tabs")
            .flex()
            .flex_1()
            .gap_0p5()
            .track_scroll(&self.tab_scroll)
            .children(tabs);
        // The wheel scrolls it along: sideways in a row, down a column.
        // A column keeps clear of its scrollbar (below).
        let tabs = if vertical { tabs.flex_col().min_h_0().overflow_y_scroll().pr_2() } else { tabs.overflow_x_scroll() };
        let buttons = [
            ui::icon_toggle("search", "󰍉", self.search.is_some()).tip("Search  Ctrl+F").on_click(act(search)),
            ui::icon_toggle("find", "󰈞", self.finder.is_some()).tip("Find  Ctrl+P").on_click(act(Action::Find { source: None, query: None })),
            ui::icon_toggle("history", "󰋚", self.view == View::History).tip("History").on_click(act(Action::ToggleHistory)),
            ui::icon_toggle("todos", "󰄲", self.view == View::Todos).tip("Todos").on_click(act(Action::ToggleTodos)),
            ui::icon_toggle("schedules", "󰃰", self.view == View::Schedules).tip("Schedules").on_click(act(Action::ToggleSchedules)),
            ui::icon_toggle("settings", "󰒓", self.view == View::Settings).tip("Settings").on_click(act(Action::ToggleSettings)),
            ui::icon_button("docs", "󰋖").tip("Documentation  F1").on_click(act(Action::Docs)),
            ui::icon_button("reload", "󰑓").tip("Reload the drawer").on_click(act(Action::Reload)),
            ui::icon_button("close-drawer", "󰅖").tip("Hide  Ctrl+Q").on_click(act(Action::Hide)),
        ];
        let new_chat = ui::icon_button("new-chat", "󰐕").tip("New chat  Ctrl+N").on_click(act(Action::NewChat { here: false, folder: None, background: false, parent: None }));
        let quest = ui::icon_button("new-quest", "󰈻").tip("New quest").on_click(act(Action::Quest { folder: None, text: None }));
        // Once the tab has several, its own strip has the button.
        let new_here = (!self.grouped(self.active))
            .then(|| ui::icon_button("new-chat-in-tab", "󰙓").tip("New chat in this tab  Ctrl+Shift+N").on_click(act(Action::NewChat { here: true, folder: None, background: false, parent: None })));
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
            return bar.items_center().child(tabs).child(new_chat).child(quest).children(new_here).children(buttons);
        }
        // A sidebar, as herdr has: a header with new chat and collapse, the
        // tabs as rows with their mark on the left, the buttons at the foot.
        // Collapsed, the marks alone in a narrow strip.
        let toward_edge = (side == TabSide::Left) != collapsed;
        let fold = ui::icon_button("fold-tabs", if toward_edge { "󰄽" } else { "󰄾" })
            .tip(if collapsed { "Expand the tab bar" } else { "Collapse the tab bar" })
            .on_click(act(Action::TabBar { side: None, collapsed: Some(!collapsed) }));
        let header = div().flex().items_center().gap_2().pb_1().map(|d| {
            if collapsed {
                d.flex_col().child(fold).child(new_chat).child(quest).children(new_here)
            } else {
                d.child(div().flex_1().pl_2().text_xs().text_color(rgb(MUTED)).child("Chats")).children(new_here).child(quest).child(new_chat).child(fold)
            }
        });
        let foot = div().flex().items_center().gap_2().pt_1().when(collapsed, |d| d.flex_col()).when(!collapsed, |d| d.flex_wrap()).children(buttons);
        bar.flex_col()
            .flex_none()
            .w(px(if collapsed { 44. } else { 220. }))
            .when(collapsed, |d| d.items_center())
            .child(header)
            // A scrollbar beside the rows, so a long list shows it scrolls and can be dragged.
            .child(
                div()
                    .relative()
                    .flex_1()
                    .min_h_0()
                    .flex()
                    .flex_col()
                    .child(tabs)
                    .children(ui::scrollbar("bar-tabs", &self.tab_scroll, Self::on(cx, |_, cx| cx.notify()))),
            )
            .child(foot)
    }
}
