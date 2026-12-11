//! The drawer's keys; the rest go to Neovim.

use gpui::{Context, KeyDownEvent, px};

use crate::nvim;

use super::*;

impl Drawer {
    pub(super) fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let key = &event.keystroke;
        let m = &key.modifiers;
        if self.context.is_some() && key.key == "escape" {
            self.context = None;
            return cx.notify();
        }
        if m.control && !m.alt && !m.platform {
            let step = percent_of(self.area, STEP_PERCENT);
            match key.key.as_str() {
                "q" => return self.hide(cx),
                "r" if !m.shift && self.renaming.is_none() => return self.start_rename(self.active, cx),
                "n" if !m.shift => return self.new_chat(cx),
                "tab" => return self.step_tab(if m.shift { -1 } else { 1 }, cx),
                n @ ("1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9") if !m.shift => {
                    let order = self.tab_order();
                    // Ctrl+9 is the last tab, as in a browser.
                    let index = if n == "9" { order.len() - 1 } else { n.parse::<usize>().unwrap() - 1 };
                    if let Some(id) = order.get(index) {
                        self.open(*id, cx);
                    }
                    return;
                }
                // Copies the text selected with the mouse; without one, it is Neovim's.
                "c" if !m.shift && self.selected_text().is_some() => return self.copy_selection(cx),
                "f" if self.renaming.is_none() => return self.toggle_search(cx),
                // Like a browser tab; a pinned one stays, as it has no close button.
                "w" => {
                    if !self.active_chat().pinned {
                        self.close(self.active, cx);
                    }
                    return;
                }
                // The left edge moves the way the arrow points.
                "left" => return self.resize(self.width + step, cx),
                "right" => return self.resize(self.width - step, cx),
                "=" | "+" => return self.set_text_size(self.text_size + 1., cx),
                "-" => return self.set_text_size(self.text_size - 1., cx),
                "0" => return self.set_text_size(TEXT_SIZE, cx),
                "v" if self.renaming.is_none()
                    && self.view == View::Chat
                    && self.active_chat().prompt.inserting()
                    && self.paste_files(cx) =>
                {
                    return;
                }
                _ => {}
            }
        }
        // The search field's Enter and Escape are the drawer's, not Neovim's.
        if self.search.is_some() && !m.control && !m.alt {
            match key.key.as_str() {
                "enter" => return self.search_step(if m.shift { 1 } else { -1 }, cx),
                "escape" => return self.finish_search(cx),
                _ => {}
            }
        }
        if m.alt && !m.control && key.key == "m" {
            return self.cycle_mode(cx);
        }
        let plain = !m.control && !m.alt && !m.platform;
        let in_chat = self.view == View::Chat && self.renaming.is_none() && self.search.is_none();
        // Esc in normal mode stops Claude, as Esc does in Claude Code (the first
        // Esc leaves insert mode).
        if in_chat && plain && key.key == "escape" && self.focused.is_none() {
            let chat = self.active_chat();
            if self.footer_menu.is_some() {
                self.footer_menu = None;
                return cx.notify();
            }
            if chat.busy && !chat.prompt.inserting() {
                return self.stop();
            }
            // Esc in plain normal mode, where Neovim has nothing left to cancel, closes the drawer.
            if chat.prompt.mode == "n" {
                return self.hide(cx);
            }
        }
        // A permission waiting, with nothing typed: 1-9 pick a choice, Enter allows once.
        if in_chat && plain && !m.shift && self.active_chat().prompt.text.is_empty() {
            let n = match key.key.as_str() {
                "enter" => Some(None),
                k if k.len() == 1 && k.as_bytes()[0].is_ascii_digit() && k != "0" => Some(Some(k.parse::<usize>().unwrap() - 1)),
                _ => None,
            };
            if let Some(n) = n
                && self.answer_by_key(n, cx)
            {
                return;
            }
        }
        if in_chat && plain && self.message_keys(key.key.as_str(), m.shift, cx) {
            return;
        }
        // Shift+Tab: the next tab.
        if key.key == "tab" && m.shift && !m.control && !m.alt && self.renaming.is_none() {
            return self.step_tab(1, cx);
        }
        // The completion menu takes the arrows and Tab while it is open.
        let matches = if in_chat { self.completion().map_or(0, |c| c.items.len()) } else { 0 };
        if matches > 0 && plain && !m.shift {
            match key.key.as_str() {
                "up" => {
                    self.pick = (self.pick + matches - 1) % matches;
                    return cx.notify();
                }
                "down" => {
                    self.pick = (self.pick + 1) % matches;
                    return cx.notify();
                }
                "tab" => return self.complete(self.pick.min(matches - 1), cx),
                _ => {}
            }
        }
        // The arrows scroll the conversation, except within a prompt of several lines.
        if in_chat && !m.control && !m.alt {
            let prompt = &self.active_chat().prompt;
            let before = prompt.text.get(..prompt.cursor).unwrap_or("");
            let page = f32::from(self.active_chat().scroll.bounds().size.height) * 0.9;
            let by = match key.key.as_str() {
                "up" if !before.contains('\n') => Some(-60.),
                "down" if !prompt.text[before.len()..].contains('\n') => Some(60.),
                "pageup" => Some(-page),
                "pagedown" => Some(page),
                _ => None,
            };
            if let Some(by) = by {
                return self.scroll_by(by, cx);
            }
        }
        // The history has no prompt: Escape goes back to the chat.
        if self.view == View::History && self.renaming.is_none() {
            if key.key == "escape" {
                self.toggle_history(cx);
            }
            return;
        }
        if let Some(keys) = nvim::notation(key) {
            self.nvim.input(&keys);
        }
    }

    /// Moving between messages, as in Neovim: k on the prompt's first line
    /// (normal mode) picks the last message; then k and j step, yy copies,
    /// b bookmarks it as a note, and Esc, i or j past the last goes back to
    /// the prompt. Whether it took the key.
    fn message_keys(&mut self, key: &str, shift: bool, cx: &mut Context<Self>) -> bool {
        let chat = self.active_chat();
        let shown = chat.shown();
        let Some(index) = self.focused else {
            let prompt = &chat.prompt;
            let first_line = !prompt.text.get(..prompt.cursor).unwrap_or("").contains('\n');
            if (key == "k" && !shift) && !prompt.inserting() && first_line && let Some(&last) = shown.last() {
                self.focus_message(last, cx);
                return true;
            }
            return false;
        };
        let yank = std::mem::take(&mut self.yank);
        let at = shown.iter().position(|&i| i == index).unwrap_or(0);
        match (key, shift) {
            ("k" | "up", false) => self.focus_message(shown[at.saturating_sub(1)], cx),
            ("j" | "down", false) if at + 1 < shown.len() => self.focus_message(shown[at + 1], cx),
            ("j" | "down" | "escape", false) => {
                self.focused = None;
                cx.notify();
            }
            // Back to the prompt, and on to Neovim's insert mode.
            ("i" | "a" | "o", false) => {
                self.focused = None;
                cx.notify();
                return false;
            }
            ("g", false) => self.focus_message(shown[0], cx),
            ("g", true) => self.focus_message(shown[shown.len() - 1], cx),
            ("y", false) if yank => self.copy_message(index, cx),
            ("y", false) => self.yank = true,
            ("b", false) => {
                let id = self.active;
                let Some(chat) = self.chat_mut(id) else { return true };
                let added = !chat.bookmarks.contains(&index);
                chat.bookmarks.retain(|&i| i != index);
                if added {
                    chat.bookmarks.push(index);
                }
                self.show_toast(if added { "Saved to notes" } else { "Removed from notes" }, cx);
            }
            // Other keys do nothing while a message is picked.
            _ => {}
        }
        true
    }

    /// Picks message `index` of the chat on screen and scrolls to it.
    pub(super) fn focus_message(&mut self, index: usize, cx: &mut Context<Self>) {
        self.focused = Some(index);
        self.scroll_to_message(index);
        cx.notify();
    }

    /// Scrolls to message `index`, by its place among the messages drawn.
    pub(super) fn scroll_to_message(&self, index: usize) {
        let chat = self.active_chat();
        let place = chat.shown().iter().position(|&i| i >= index).unwrap_or(0);
        chat.scroll.scroll_to_item(place);
    }

    /// Scrolls the conversation `by` pixels, down for positive.
    pub(super) fn scroll_by(&mut self, by: f32, cx: &mut Context<Self>) {
        let scroll = &self.active_chat().scroll;
        let max = f32::from(scroll.max_offset().height);
        let y = (f32::from(scroll.offset().y) - by).clamp(-max, 0.);
        scroll.set_offset(gpui::point(scroll.offset().x, px(y)));
        cx.notify();
    }
}
