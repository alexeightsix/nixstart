//! Ctrl+F's search over the chat, and copying: text selected with the mouse,
//! or a whole message.

use std::time::Duration;

use gpui::{AnyElement, ClipboardItem, Context, SharedString, div, prelude::*, px, rgb};

use super::*;

impl Drawer {
    /// Ctrl+F: a field over the chat, with `query` typed in if given; the
    /// newest message matching it shows.
    pub(super) fn start_search(&mut self, query: Option<String>, cx: &mut Context<Self>) {
        self.view = View::Chat;
        let text = query.unwrap_or_default();
        self.nvim.open(SEARCH, Some(&text), Editing::field(self.active_chat().vim));
        // Matched now rather than when Neovim reports the text back.
        self.update_search(Prompt { cursor: text.len(), text, ..Prompt::default() });
        cx.notify();
    }

    pub(super) fn finish_search(&mut self, cx: &mut Context<Self>) {
        if self.search.take().is_some() {
            self.inserting = true;
            self.show_buffer(self.active);
            cx.notify();
        }
    }

    /// Goes `by` matches along, newer for positive, wrapping round.
    pub(super) fn search_step(&mut self, by: isize, cx: &mut Context<Self>) {
        let Some(search) = &mut self.search else { return };
        let n = search.matches.len() as isize;
        if n > 0 {
            search.current = (search.current as isize + by).rem_euclid(n) as usize;
            self.show_match();
        }
        cx.notify();
    }

    pub(super) fn update_search(&mut self, prompt: Prompt) {
        let query = prompt.text.trim().to_lowercase();
        let matches: Vec<usize> = if query.is_empty() {
            Vec::new()
        } else {
            let chat = self.active_chat();
            (0..chat.messages.len()).filter(|i| copy_text(&chat.messages[*i]).to_lowercase().contains(&query)).collect()
        };
        let current = matches.len().saturating_sub(1);
        self.search = Some(Search { prompt, matches, current });
        self.show_match();
    }

    pub(super) fn show_match(&self) {
        if let Some(index) = self.search.as_ref().and_then(|s| s.matches.get(s.current)) {
            self.scroll_to_message(*index);
        }
    }

    pub(super) fn selected_text(&self) -> Option<String> {
        let s = self.selection.as_ref()?;
        s.text.get(s.range()).filter(|t| !t.is_empty()).map(String::from)
    }

    pub(super) fn copy_selection(&mut self, cx: &mut Context<Self>) {
        if let Some(text) = self.selected_text() {
            cx.write_to_clipboard(ClipboardItem::new_string(text));
            self.show_toast("Copied to the clipboard", cx);
        }
        self.context = None;
        cx.notify();
    }

    /// Copies a whole message, and says so under it for a moment.
    pub(super) fn copy_message(&mut self, id: usize, index: usize, cx: &mut Context<Self>) -> Result<(), String> {
        let m = self.chat(id).and_then(|c| c.messages.get(index)).ok_or("no such message")?;
        cx.write_to_clipboard(ClipboardItem::new_string(copy_text(m)));
        self.show_toast("Copied to the clipboard", cx);
        if id != self.active {
            return Ok(());
        }
        self.copied = Some(index);
        cx.notify();
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_millis(1500)).await;
            this.update(cx, |d, cx| {
                if d.copied == Some(index) {
                    d.copied = None;
                    cx.notify();
                }
            })
            .ok();
        })
        .detach();
        Ok(())
    }

    /// Shows `text` over the composer for a moment.
    pub(super) fn show_toast(&mut self, text: &str, cx: &mut Context<Self>) {
        let text = SharedString::from(text.to_string());
        self.toast = Some(text.clone());
        cx.notify();
        cx.spawn(async move |this, cx| {
            // Long enough to read it.
            cx.background_executor().timer(Duration::from_millis((text.len() as u64 * 60).max(1500))).await;
            this.update(cx, |d, cx| {
                // A newer toast keeps its own time.
                if d.toast.as_ref() == Some(&text) {
                    d.toast = None;
                    cx.notify();
                }
            })
            .ok();
        })
        .detach();
    }

    /// Ctrl+F's field, over the conversation.
    pub(super) fn search_bar(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let search = self.search.as_ref()?;
        let count = match (search.prompt.text.trim().is_empty(), search.matches.len()) {
            (true, _) => String::new(),
            (false, 0) => "No matches".into(),
            (false, n) => format!("{} of {n}", search.current + 1),
        };
        let step = |id: &'static str, glyph: &'static str, by: isize| {
            let tip = if by < 0 { "Older match  Enter" } else { "Newer match  Shift+Enter" };
            ui::icon_button(id, glyph).tip(tip).size(px(22.)).on_click(cx.listener(move |d, _, _, cx| d.dispatch(Action::SearchStep { by }, cx)))
        };
        Some(
            div()
                .flex()
                .items_center()
                .gap_2()
                .mx_3()
                .mt_2()
                .pl_3()
                .pr_1()
                .py_1()
                .rounded_xl()
                .bg(white(0x0a))
                .border_1()
                // Neovim's mode, as the composer's border shows it.
                .border_color(rgb(mode_color(&search.prompt.mode)))
                .child(div().font_family(MONO).text_color(rgb(MUTED)).child("󰍉"))
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .font_family(MONO)
                        .text_sm()
                        .child(text_field(&search.prompt).placeholder("Search this chat")),
                )
                .child(div().flex_none().text_xs().text_color(rgb(MUTED)).child(count))
                .child(step("search-older", "󰅃", -1))
                .child(step("search-newer", "󰅀", 1))
                .child(ui::icon_button("search-close", "󰅖").tip("Close search  Ctrl+F").size(px(22.)).on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::CloseSearch, cx))))
                .into_any_element(),
        )
    }
}

/// What a message's copy button copies.
pub(super) fn copy_text(message: &Message) -> String {
    match message {
        Message::User { text, files, .. } => {
            let files = files.iter().map(|f| f.display().to_string());
            std::iter::once(text.to_string()).filter(|t| !t.is_empty()).chain(files).collect::<Vec<_>>().join("\n")
        }
        Message::Agent(text) | Message::Thought(text) => text.to_string(),
        Message::Question { form, answer, .. } => {
            format!("{}{}", form.message, answer.as_ref().map(|a| format!("\n{a}")).unwrap_or_default())
        }
        Message::Plan(entries) => entries.iter().map(|e| format!("- {}", e.content)).collect::<Vec<_>>().join("\n"),
        Message::Tool { input, output, .. } => format!("{input}\n{output}"),
        Message::Error(text) => text.to_string(),
    }
}
