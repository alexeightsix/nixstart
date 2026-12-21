//! The drawer's keys, each turned into an Action; the rest go to Neovim.

use gpui::{Context, KeyDownEvent, px};
use ui::ScrollState;

use crate::{clipboard, nvim};

use super::action::{Action, Choice};
use super::*;

impl Drawer {
    pub(super) fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let key = &event.keystroke;
        let m = &key.modifiers;
        if self.viewing.is_some() && key.key == "escape" {
            return self.dispatch(Action::ViewImage { path: None }, cx);
        }
        if self.context.is_some() && key.key == "escape" {
            return self.dispatch(Action::CloseMenus, cx);
        }
        if key.key == "f1" {
            return self.dispatch(Action::Docs, cx);
        }
        // The finder's own keys while it is open; the rest type its query.
        if self.finder_keys(key.key.as_str(), m, cx) {
            return;
        }
        if self.view == View::Chat {
            let action = match key.key.as_str() {
                "f2" => Some(Action::Dictate { chat: None, send: m.shift }),
                "f3" => Some(Action::Voice { chat: None, on: !self.active_chat().voice }),
                "escape" if self.listening() => Some(Action::CancelDictation),
                _ => None,
            };
            if let Some(action) = action {
                return self.dispatch(action, cx);
            }
        }
        // Closing a pane or tab waits on y (or Enter); any other key keeps it, as tmux asks.
        if let Some(chat) = self.confirm_close.take() {
            if matches!(key.key.as_str(), "y" | "enter") {
                self.run(self.closing(chat), cx).ok();
            }
            return cx.notify();
        }
        // Panes, on the user's tmux keys: Ctrl+B, then a command.
        if std::mem::take(&mut self.prefix) {
            let typed = key.key_char.as_deref().unwrap_or(key.key.as_str());
            let action = match (typed, key.key.as_str()) {
                ("%", _) | (_, "5") if m.shift || typed == "%" => Some(Action::Split { down: false, with: None }),
                ("\"", _) | (_, "'") if m.shift || typed == "\"" => Some(Action::Split { down: true, with: None }),
                // A tab of pinned chats does not close, so it is not asked about.
                (_, "x")
                    if self.pane_after(self.active).is_some()
                        || self.tab_chats(self.active).iter().any(|&c| self.chat(c).is_some_and(|c| !c.pinned)) =>
                {
                    self.confirm_close = Some(self.active);
                    None
                }
                (_, "c") => Some(Action::NewChat { here: false, folder: None, background: false, parent: None }),
                // The same, asking for its title (title_card).
                (_, "n") => {
                    self.run(Action::NewChat { here: false, folder: None, background: false, parent: None }, cx).ok();
                    Some(Action::StartRename { chat: None, tab: false })
                }
                (_, "r") => Some(Action::StartRename { chat: None, tab: true }),
                (_, "tab") => Some(Action::LastTab),
                // The next pane, as tmux's; with one pane, the tab's next chat.
                (_, "o") => {
                    let panes = self.panes();
                    let next = panes.iter().position(|&c| c == self.active).map(|at| panes[(at + 1) % panes.len()]);
                    Some(next.filter(|_| panes.len() > 1).map_or(Action::StepChat { by: 1 }, |chat| Action::Open { chat }))
                }
                (_, "z") => Some(Action::ZoomPane),
                (_, "]") => Some(Action::StepRelated { by: 1 }),
                (_, "[") => Some(Action::StepRelated { by: -1 }),
                (_, "h") => Some(Action::FocusPane { to: Direction::Left }),
                (_, "j") => Some(Action::FocusPane { to: Direction::Down }),
                (_, "k") => Some(Action::FocusPane { to: Direction::Up }),
                (_, "l") => Some(Action::FocusPane { to: Direction::Right }),
                // Ctrl+B twice: Neovim's own Ctrl+B.
                (_, "b") if m.control => {
                    self.nvim.input("<C-b>");
                    None
                }
                _ => None,
            };
            if let Some(action) = action {
                self.run(action, cx).ok();
            }
            return cx.notify();
        }
        let plain_ctrl = m.control && !m.alt && !m.shift && !m.platform;
        if plain_ctrl && key.key == "b" && self.view == View::Chat && self.renaming.is_none() {
            self.prefix = true;
            return cx.notify();
        }
        // Bare Ctrl+h/j/k/l move between panes, as vim-tmux-navigator does,
        // only while there is more than one. With one pane and several chats,
        // h and l go along the strip of them.
        if plain_ctrl && self.view == View::Chat {
            let split = self.tab().layout.chats().len() > 1;
            let several = self.tab_chats(self.active).len() > 1;
            let action = match key.key.as_str() {
                "h" if split => Some(Action::FocusPane { to: Direction::Left }),
                "j" if split => Some(Action::FocusPane { to: Direction::Down }),
                "k" if split => Some(Action::FocusPane { to: Direction::Up }),
                "l" if split => Some(Action::FocusPane { to: Direction::Right }),
                "h" if several => Some(Action::StepChat { by: -1 }),
                "l" if several => Some(Action::StepChat { by: 1 }),
                _ => None,
            };
            if let Some(action) = action {
                return self.dispatch(action, cx);
            }
        }
        if m.control && !m.alt && !m.platform {
            let percent = self.width as f32 * 100. / self.area.w as f32;
            let action = match key.key.as_str() {
                "q" => Some(Action::Hide),
                "r" if !m.shift && self.renaming.is_none() => Some(Action::StartRename { chat: None, tab: false }),
                // With Shift, in this tab.
                "n" => Some(Action::NewChat { here: m.shift, folder: None, background: false, parent: None }),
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
                "p" if !m.shift && self.renaming.is_none() => Some(Action::Find { source: None, query: None }),
                "f" if self.renaming.is_none() => {
                    Some(if self.search.is_some() { Action::CloseSearch } else { Action::Search { query: None } })
                }
                // Like a browser tab. A pinned one stays (run refuses it), as it has no close button.
                "w" => {
                    self.run(Action::Close { chat: None, tab: false }, cx).ok();
                    return;
                }
                // With Shift, so Ctrl+Left/Right stay Neovim's word jumps. The left edge moves the way the arrow points.
                "left" if m.shift => Some(Action::Resize { percent: percent + STEP_PERCENT }),
                "right" if m.shift => Some(Action::Resize { percent: percent - STEP_PERCENT }),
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
        // The search field's Enter is the drawer's. Escape is Neovim's, as in the
        // prompt: the first leaves insert mode, one in normal mode closes it.
        if self.search.is_some() && !m.control && !m.alt && key.key == "enter" {
            return self.dispatch(Action::SearchStep { by: if m.shift { 1 } else { -1 } }, cx);
        }
        if m.alt && !m.control && key.key == "m" {
            return self.dispatch(Action::CycleMode { chat: None }, cx);
        }
        let plain = !m.control && !m.alt && !m.platform;
        let in_chat = self.view == View::Chat && self.renaming.is_none() && self.search.is_none() && self.todo_edit.is_none() && self.finder.is_none();
        // Esc in normal mode stops Claude, as Esc does in Claude Code (the first
        // Esc leaves insert mode; without vim there is no normal mode).
        if in_chat && plain && key.key == "escape" && self.focused.is_none() {
            let chat = self.active_chat();
            if self.footer_menu.is_some() {
                return self.dispatch(Action::CloseMenus, cx);
            }
            if chat.busy && (!chat.prompt.inserting() || !chat.vim) {
                return self.dispatch(Action::Stop { chat: None }, cx);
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
        // The answer card's rows: Tab to the next, Shift+Tab to the one before.
        if key.key == "tab" && !m.control && !m.alt
            && let Some(Field::Answer(id, row)) = self.field.clone().filter(|_| self.renaming.is_some())
        {
            let rows = self.chat(id).and_then(|c| c.card()).map_or(1, |c| c.rows.len());
            let row = if m.shift { (row + rows - 1) % rows } else { (row + 1) % rows };
            return self.dispatch(Action::EditAnswer { chat: Some(id), row }, cx);
        }
        // Tab in an empty prompt goes into the card under the latest reply.
        if key.key == "tab" && plain && !m.shift && in_chat && self.active_chat().prompt.text.is_empty() && self.active_chat().card().is_some() {
            return self.dispatch(Action::EditAnswer { chat: None, row: 0 }, cx);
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
        // Ctrl+Up and Ctrl+Down: the messages sent in this chat, newest first.
        if in_chat && m.control && !m.shift && !m.alt && matches!(key.key.as_str(), "up" | "down") {
            let by = if key.key == "up" { -1 } else { 1 };
            return self.dispatch(Action::Recall { chat: None, by }, cx);
        }
        // The arrows scroll the conversation, except within a prompt of several lines.
        if in_chat && !m.control && !m.alt {
            let prompt = &self.active_chat().prompt;
            let before = prompt.text.get(..prompt.cursor).unwrap_or("");
            let page = self.active_chat().scroll.viewport().0 * 0.9;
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
        // A read-only chat takes no typing.
        if self.view == View::Chat && self.renaming.is_none() && self.active_chat().read_only {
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
        chat.scroll.scroll_to_reveal_item(place);
    }

    /// Scrolls the conversation `by` pixels, down for positive.
    pub(super) fn scroll_by(&mut self, by: f32, cx: &mut Context<Self>) {
        self.active_chat().scroll.scroll_by(px(by));
        cx.notify();
    }
}
