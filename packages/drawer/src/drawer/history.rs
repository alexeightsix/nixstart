//! Every chat, pinned then newest first, and the Claude Code sessions not
//! yet here.

use std::collections::HashSet;

use gpui::{AnyElement, Context, div, prelude::*, rgb};

use super::*;

impl Drawer {
    pub(super) fn history(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let mut chats: Vec<&Chat> = self.chats.iter().collect();
        chats.sort_by_key(|c| (!c.pinned, std::cmp::Reverse(c.updated)));
        let rows = chats.into_iter().map(|chat| {
            let id = chat.id;
            let detail = format!("{} · {}", count(chat.user_messages(), "message"), ago(chat.updated));
            ui::HistoryRow::new(("history", id), self.title(chat), detail)
                .current(id == self.active)
                .on_open(Self::on(cx, move |d, cx| d.open(id, cx)))
                .action("pin", "󰐃", chat.pinned, Self::on(cx, move |d, cx| d.toggle_pin(id, cx)))
                .action("fork", "󰘬", false, Self::on(cx, move |d, cx| d.fork(id, cx)))
                .action("rename", "󰏫", false, Self::on(cx, move |d, cx| d.start_rename(id, cx)))
                .action("export", "󰈔", false, Self::on(cx, move |d, cx| d.export(id, cx)))
                .action("delete", "󰆴", false, Self::on(cx, move |d, cx| d.delete(id, cx)))
                .into_any_element()
        });
        let mut rows: Vec<AnyElement> = rows.collect();
        // Sessions from a terminal's Claude Code, not yet chats here.
        let known: HashSet<&str> = self.chats.iter().filter_map(|c| c.session.as_deref()).collect();
        let stored: Vec<AnyElement> = self
            .stored
            .iter()
            .filter(|s| !known.contains(s.id.as_str()))
            .enumerate()
            .map(|(i, s)| {
                let title = if s.title.is_empty() { "Untitled".to_string() } else { s.title.clone() };
                let when = s.updated.get(..10).unwrap_or("");
                let detail = format!("{} · {when}", tilde(&s.cwd));
                let picked = s.clone();
                ui::HistoryRow::new(("stored", i), title, detail)
                    .on_open(Self::on(cx, move |d, cx| d.import(picked.clone(), cx)))
                    .into_any_element()
            })
            .collect();
        if !stored.is_empty() {
            rows.push(
                div().pt_4().pb_1().px_3().text_xs().text_color(rgb(MUTED)).child("Claude Code sessions").into_any_element(),
            );
            rows.extend(stored);
        }
        ui::scroll_list(
            "history-list",
            &self.history_scroll,
            rows,
            ui::empty_state("No chats yet").into_any_element(),
        )
    }
}
