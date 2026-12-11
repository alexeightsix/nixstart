//! The drawer's keys; the rest go to Neovim.

use gpui::{ClipboardItem, Context, KeyDownEvent, px};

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
                "c" if !m.shift && let Some(text) = self.selected_text() => {
                    return cx.write_to_clipboard(ClipboardItem::new_string(text));
                }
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
        if in_chat && plain && key.key == "escape" && self.active_chat().busy && !self.active_chat().prompt.inserting() {
            return self.stop();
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

    /// Scrolls the conversation `by` pixels, down for positive.
    pub(super) fn scroll_by(&mut self, by: f32, cx: &mut Context<Self>) {
        let scroll = &self.active_chat().scroll;
        let max = f32::from(scroll.max_offset().height);
        let y = (f32::from(scroll.offset().y) - by).clamp(-max, 0.);
        scroll.set_offset(gpui::point(scroll.offset().x, px(y)));
        cx.notify();
    }
}
