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
            let chat_id = Some(id);
            let detail = format!("{} · {}", count(chat.user_messages(), "message"), ago(chat.updated));
            let act = |action| Self::act(cx, action);
            ui::HistoryRow::new(("history", id), self.title(chat), detail)
                .current(id == self.active)
                .on_open(act(Action::Open { chat: id }))
                .action("pin", "󰐃", chat.pinned, act(Action::Pin { chat: chat_id, pinned: !chat.pinned }))
                .action("fork", "󰘬", false, act(Action::Fork { chat: chat_id }))
                .action("rename", "󰏫", false, act(Action::StartRename { chat: chat_id }))
                .action("export", "󰈔", false, act(Action::Export { chat: chat_id, path: None }))
                .action("delete", "󰆴", false, act(Action::Delete { chat: chat_id }))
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
                ui::HistoryRow::new(("stored", i), title, detail)
                    .on_open(Self::act(cx, Action::Import { session: s.id.clone() }))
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
