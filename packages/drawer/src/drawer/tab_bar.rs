//! The strip along the top: the tabs, and the drawer's own buttons.

use gpui::{AnyElement, Context, div, prelude::*};

use super::*;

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
        let lone = order.len() == 1;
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
                .on_select(Self::on(cx, move |d, cx| d.open(id, cx)))
                .on_rename(Self::on(cx, move |d, cx| d.start_rename(id, cx)))
                .when(!lone, |tab| tab.on_close(Self::on(cx, move |d, cx| d.close(id, cx))))
                .on_pin(Self::on(cx, move |d, cx| d.toggle_pin(id, cx)))
                .on_menu(Self::on_value(&this, move |d, at, cx| {
                    d.context = Some((at, MenuFor::Tab(id)));
                    cx.notify();
                }))
                .draggable(
                    ui::DraggedTab { key: id, title: chat.title.clone() },
                    Self::on_value(&this, move |d, dragged, cx| d.move_tab(dragged, id, cx)),
                )
        });
        let presets = PRESETS.map(|percent| {
            let width = percent_of(self.area, percent);
            ui::chip(("size", percent as usize), format!("{percent}%"), self.width == width)
                .on_click(cx.listener(move |this, _, _, cx| this.resize(width, cx)))
        });
        div()
            .flex()
            .items_center()
            .gap_1()
            .px_2()
            .py_2()
            .border_b_1()
            .border_color(white(0x0e))
            .child(
                div()
                    .id("tabs")
                    .flex()
                    .flex_1()
                    .gap_0p5()
                    // The wheel scrolls it sideways.
                    .overflow_x_scroll()
                    .track_scroll(&self.tab_scroll)
                    .children(tabs),
            )
            .child(
                ui::icon_toggle("search", "󰍉", self.search.is_some())
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_search(cx))),
            )
            .child(
                ui::icon_button("new-chat", "󰐕")
                    .on_click(cx.listener(|this, _, _, cx| this.new_chat(cx))),
            )
            .child(
                ui::icon_toggle("history", "󰋚", self.view == View::History)
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_history(cx))),
            )
            .child(ui::segmented(presets))
            .child(ui::segmented(vec![
                ui::chip("text-smaller", "A−", false).on_click(cx.listener(|d, _, _, cx| d.set_text_size(d.text_size - 1., cx))),
                ui::chip("text-size", format!("{}", self.text_size as i32), false)
                    .on_click(cx.listener(|d, _, _, cx| d.set_text_size(TEXT_SIZE, cx))),
                ui::chip("text-larger", "A+", false).on_click(cx.listener(|d, _, _, cx| d.set_text_size(d.text_size + 1., cx))),
            ]))
            .child(ui::icon_button("reload", "󰑓").on_click(cx.listener(|this, _, _, _| this.reload())))
            .child(ui::icon_button("close-drawer", "󰅖").on_click(cx.listener(|this, _, _, cx| this.hide(cx))))
    }
}
