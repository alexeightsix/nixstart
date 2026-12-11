//! The drawer's keys, each turned into an Action; the rest go to Neovim.

use gpui::{Context, KeyDownEvent, px};

use crate::{clipboard, nvim};

use super::action::{Action, Choice};
use super::*;

impl Drawer {
    pub(super) fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let key = &event.keystroke;
        let m = &key.modifiers;
        if self.context.is_some() && key.key == "escape" {
            return self.dispatch(Action::CloseMenus, cx);
        }
        if m.control && !m.alt && !m.platform {
            let percent = self.width as f32 * 100. / self.area.w as f32;
            let action = match key.key.as_str() {
                "q" => Some(Action::Hide),
                "r" if !m.shift && self.renaming.is_none() => Some(Action::StartRename { chat: None }),
                "n" if !m.shift => Some(Action::NewChat),
                "tab" => Some(Action::StepTab { by: if m.shift { -1 } else { 1 } }),
                n @ ("1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9") if !m.shift => {
                    let order = self.tab_order();
                    // Ctrl+9 is the last tab, as in a browser.
                    let index = if n == "9" { order.len() - 1 } else { n.parse::<usize>().unwrap() - 1 };
                    match order.get(index) {
                        Some(&chat) => Some(Action::Open { chat }),
                        None => return,
                    }
                }
                // Copies the text selected with the mouse; without one, it is Neovim's.
                "c" if !m.shift && self.selected_text().is_some() => Some(Action::CopySelection),
                "f" if self.renaming.is_none() => {
                    Some(if self.search.is_some() { Action::CloseSearch } else { Action::Search { query: None } })
                }
                // Like a browser tab. A pinned one stays (run refuses it), as it has no close button.
                "w" => {
                    self.run(Action::Close { chat: None }, cx).ok();
                    return;
                }
                // The left edge moves the way the arrow points.
                "left" => Some(Action::Resize { percent: percent + STEP_PERCENT }),
                "right" => Some(Action::Resize { percent: percent - STEP_PERCENT }),
                "=" | "+" => Some(Action::TextSize { size: self.text_size + 1. }),
                "-" => Some(Action::TextSize { size: self.text_size - 1. }),
                "0" => Some(Action::TextSize { size: TEXT_SIZE }),
                // The clipboard's files or image are attached; its text is Neovim's to paste.
                "v" if self.renaming.is_none() && self.view == View::Chat && self.active_chat().prompt.inserting() => {
                    let files = clipboard::files(&store::dir());
                    (!files.is_empty()).then_some(Action::Attach { chat: None, files })
                }
                _ => None,
            };
            if let Some(action) = action {
                return self.dispatch(action, cx);
            }
        }
        // The search field's Enter and Escape are the drawer's, not Neovim's.
        if self.search.is_some() && !m.control && !m.alt {
            match key.key.as_str() {
                "enter" => return self.dispatch(Action::SearchStep { by: if m.shift { 1 } else { -1 } }, cx),
                "escape" => return self.dispatch(Action::CloseSearch, cx),
                _ => {}
            }
        }
        if m.alt && !m.control && key.key == "m" {
            return self.dispatch(Action::CycleMode { chat: None }, cx);
        }
        let plain = !m.control && !m.alt && !m.platform;
        let in_chat = self.view == View::Chat && self.renaming.is_none() && self.search.is_none();
        // Esc in normal mode stops Claude, as Esc does in Claude Code (the first
        // Esc leaves insert mode).
        if in_chat && plain && key.key == "escape" && self.focused.is_none() {
            let chat = self.active_chat();
            if self.footer_menu.is_some() {
                return self.dispatch(Action::CloseMenus, cx);
            }
            if chat.busy && !chat.prompt.inserting() {
                return self.dispatch(Action::Stop { chat: None }, cx);
            }
            // Esc in plain normal mode, where Neovim has nothing left to cancel, closes the drawer.
            if chat.prompt.mode == "n" {
                return self.dispatch(Action::Hide, cx);
            }
        }
        // A permission waiting, with nothing typed: 1-9 pick a choice, Enter allows once.
        if in_chat && plain && !m.shift && self.active_chat().prompt.text.is_empty() {
            let choice = match key.key.as_str() {
                "enter" => Some(None),
                k if k.len() == 1 && k.as_bytes()[0].is_ascii_digit() && k != "0" => Some(Some(Choice::Number(k.parse().unwrap()))),
                _ => None,
            };
            // With no permission waiting, or no such choice, the key is Neovim's.
            if let Some(choice) = choice
                && self.run(Action::Answer { chat: None, message: None, choice }, cx).is_ok()
            {
                return;
            }
        }
        if in_chat && plain && self.message_keys(key.key.as_str(), m.shift, cx) {
            return;
        }
        // Shift+Tab: the next tab.
        if key.key == "tab" && m.shift && !m.control && !m.alt && self.renaming.is_none() {
            return self.dispatch(Action::StepTab { by: 1 }, cx);
        }
        // The completion menu takes the arrows and Tab while it is open.
        let matches = if in_chat { self.completion().map_or(0, |c| c.items.len()) } else { 0 };
        if matches > 0 && plain && !m.shift {
            match key.key.as_str() {
                // Only the highlight moves: nothing happens yet.
                "up" => {
                    self.pick = (self.pick + matches - 1) % matches;
                    return cx.notify();
                }
                "down" => {
                    self.pick = (self.pick + 1) % matches;
                    return cx.notify();
                }
                "tab" => return self.dispatch(Action::Complete { index: self.pick.min(matches - 1) }, cx),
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
                return self.dispatch(Action::Scroll { by }, cx);
            }
        }
        // The history has no prompt: Escape goes back to the chat.
        if self.view == View::History && self.renaming.is_none() {
            if key.key == "escape" {
                self.dispatch(Action::ToggleHistory, cx);
            }
            return;
        }
        if let Some(keys) = nvim::notation(key) {
            self.dispatch(Action::Keys { keys }, cx);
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
                self.dispatch(Action::Focus { message: Some(last) }, cx);
                return true;
            }
            return false;
        };
        let noted = chat.bookmarks.contains(&index);
        let yank = std::mem::take(&mut self.yank);
        let at = shown.iter().position(|&i| i == index).unwrap_or(0);
        let focus = |message| Action::Focus { message };
        let action = match (key, shift) {
            ("k" | "up", false) => focus(Some(shown[at.saturating_sub(1)])),
            ("j" | "down", false) if at + 1 < shown.len() => focus(Some(shown[at + 1])),
            ("j" | "down" | "escape", false) => focus(None),
            // Back to the prompt, and on to Neovim's insert mode.
            ("i" | "a" | "o", false) => {
                self.dispatch(focus(None), cx);
                return false;
            }
            ("g", false) => focus(Some(shown[0])),
            ("g", true) => focus(Some(shown[shown.len() - 1])),
            ("y", false) if yank => Action::CopyMessage { chat: None, message: index },
            ("y", false) => {
                self.yank = true;
                return true;
            }
            ("b", false) => Action::Note { chat: None, message: index, noted: !noted },
            // Other keys do nothing while a message is picked.
            _ => return true,
        };
        self.dispatch(action, cx);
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
