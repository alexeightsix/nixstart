//! Each chat's Claude Code session: starting it, sending to it, answering
//! what it asks, and its events.

use gpui::Context;

use super::*;

impl Drawer {
    /// Starts the chat's Claude Code session (resuming its saved one) if
    /// it has none running.
    pub(super) fn ensure_session(&mut self, id: usize) {
        if self.sessions.contains_key(&id) {
            return;
        }
        let Some(chat) = self.chat_mut(id) else { return };
        let fork = chat.fork_of.take();
        // Claude Code keeps a session only once it has a message: an empty one is started afresh.
        let resume = if chat.messages.is_empty() && !chat.load { None } else { chat.session.clone() };
        let mut options = agent::Options { fork: fork.is_some(), load: chat.load, resume: fork.or(resume), ..Default::default() };
        if let Some(cwd) = chat.cwd.clone() {
            options.cwd = cwd;
        }
        match agent::Session::start(&options) {
            Ok((session, events)) => {
                let tx = self.agent_events.clone();
                std::thread::spawn(move || {
                    for event in events {
                        if tx.send_blocking((id, event)).is_err() {
                            break;
                        }
                    }
                });
                self.sessions.insert(id, session);
            }
            Err(e) => self.fail(id, format!("Cannot start Claude Code: {e}")),
        }
    }

    /// Sends a message to the chat's Claude Code session.
    pub(super) fn ask(&mut self, id: usize, text: String, files: Vec<PathBuf>) {
        self.ensure_session(id);
        let sent = self.sessions.get_mut(&id).map(|s| s.send(&text, &files));
        match sent {
            Some(Ok(())) => {
                if let Some(chat) = self.chat_mut(id) {
                    chat.busy = true;
                }
            }
            Some(Err(e)) => {
                self.sessions.remove(&id);
                self.fail(id, format!("Claude Code stopped: {e}"));
            }
            None => {}
        }
    }

    pub(super) fn fail(&mut self, id: usize, error: String) {
        if let Some(chat) = self.chat_mut(id) {
            chat.apply(agent::Event::Error(error));
            chat.busy = false;
        }
    }

    /// Answers the permission request on message `index` of chat `id` with
    /// one of its choices.
    pub(super) fn answer(&mut self, id: usize, index: usize, choice: String, cx: &mut Context<Self>) {
        let Some(approval) = self.chat_mut(id).and_then(|c| c.take_approval(index)) else { return };
        let answered = self.sessions.get_mut(&id).map(|s| s.answer(&approval.request, Some(&choice)));
        if let Some(Err(e)) = answered {
            self.fail(id, format!("Claude Code stopped: {e}"));
        }
        cx.notify();
    }

    /// Stops the answer being written in the chat on screen.
    pub(super) fn stop(&mut self) {
        if let Some(Err(e)) = self.sessions.get_mut(&self.active).map(|s| s.cancel()) {
            eprintln!("drawer: cannot cancel: {e}");
        }
    }

    pub(super) fn toggle_menu(&mut self, setting: String, cx: &mut Context<Self>) {
        self.menu = if self.menu.as_ref() == Some(&setting) { None } else { Some(setting) };
        cx.notify();
    }

    /// Changes a setting of the chat on screen; the session confirms it
    /// with new settings.
    pub(super) fn set(&mut self, setting: String, value: String, cx: &mut Context<Self>) {
        self.menu = None;
        if let Some(Err(e)) = self.sessions.get_mut(&self.active).map(|s| s.set(&setting, &value)) {
            eprintln!("drawer: cannot set {setting}: {e}");
        }
        cx.notify();
    }

    pub(super) fn on_agent(&mut self, id: usize, event: agent::Event, cx: &mut Context<Self>) {
        if matches!(event, agent::Event::Exited { .. }) {
            // Closed on purpose (its tab, or the chat deleted): nothing to say.
            if self.sessions.remove(&id).is_none() {
                return;
            }
        }
        let on_screen = self.visible && self.active == id && matches!(self.view, View::Chat);
        let asks = match &event {
            agent::Event::Permission { tool, .. } => tool.input.clone().or(tool.title.clone()).map(|c| format!("Wants to run: {c}")),
            agent::Event::Question { form, .. } => Some(form.message.clone()),
            _ => None,
        };
        let done = matches!(event, agent::Event::TurnDone { .. });
        // A tab closed while Claude worked: its session ends with the turn.
        if done && self.chat(id).is_some_and(|c| !c.open) {
            self.sessions.remove(&id);
        }
        let Some(chat) = self.chat_mut(id) else { return };
        chat.apply(event);
        if !on_screen {
            if let Some(asks) = asks {
                notify(&chat.title, &asks, true);
            } else if done {
                chat.unread = true;
                notify(&chat.title, chat.last_answer().unwrap_or("Done."), false);
            }
        }
        cx.notify();
    }

    /// Answers question `index` of the chat on screen with what is picked
    /// (and typed in the prompt), or skips it.
    pub(super) fn reply_question(&mut self, index: usize, answer: bool, cx: &mut Context<Self>) {
        let id = self.active;
        let typed = self.active_chat().prompt.text.clone();
        let free_text = matches!(self.active_chat().messages.get(index),
            Some(Message::Question { form, .. }) if form.fields.iter().any(|f| f.options.is_empty()));
        let Some((request, answers)) = self.chat_mut(id).and_then(|c| c.answer_question(index, answer.then_some(typed.as_str()))) else {
            return;
        };
        // What was typed went into the answer.
        if answer && free_text && !typed.trim().is_empty() {
            if let Some(chat) = self.chat_mut(id) {
                chat.prompt.text.clear();
            }
            self.nvim.replace("", 0);
        }
        if let Some(Err(e)) = self.sessions.get_mut(&id).map(|s| s.reply(&request, answers)) {
            self.fail(id, format!("Claude Code stopped: {e}"));
        }
        cx.notify();
    }

    /// Answers the permission waiting in the chat on screen with its choice
    /// `n` (from 0), or its first "allow once" for None; whether one waited.
    pub(super) fn answer_by_key(&mut self, n: Option<usize>, cx: &mut Context<Self>) -> bool {
        let chat = self.active_chat();
        let waiting = chat.messages.iter().enumerate().rev().find_map(|(i, m)| match m {
            Message::Tool { approval: Some(a), .. } => Some((i, a)),
            _ => None,
        });
        let Some((index, approval)) = waiting else { return false };
        let choice = match n {
            Some(n) => approval.choices.get(n),
            None => approval.choices.iter().find(|c| c.kind == "allow_once").or(approval.choices.first()),
        };
        let Some(choice) = choice.map(|c| c.id.clone()) else { return false };
        let id = self.active;
        self.answer(id, index, choice, cx);
        true
    }

    /// Alt+M: the next permission mode, as Claude Code's Shift+Tab.
    pub(super) fn cycle_mode(&mut self, cx: &mut Context<Self>) {
        let Some(mode) = self.active_chat().settings.iter().find(|s| s.id == "mode") else { return };
        let at = mode.options.iter().position(|(v, _)| *v == mode.current).unwrap_or(0);
        let Some((next, _)) = mode.options.get((at + 1) % mode.options.len().max(1)).cloned() else { return };
        self.set("mode".into(), next, cx);
    }

    /// Sends user message `index` again, or puts it back in the prompt to
    /// change (`edit`): the session is rewound to before it either way.
    pub(super) fn redo(&mut self, index: usize, edit: bool, cx: &mut Context<Self>) {
        self.context = None;
        let id = self.active;
        let chat = self.active_chat();
        let Some(Message::User { text, files, cursor }) = chat.messages.get(index) else { return };
        let (text, files, cursor) = (text.clone(), files.clone(), cursor.clone());
        let first = !chat.messages[..index].iter().any(|m| matches!(m, Message::User { .. }));
        if cursor.is_none() && !first {
            self.fail(id, "This message cannot be sent again: it has no point to rewind the session to.".into());
            return cx.notify();
        }
        if chat.busy {
            self.stop();
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.cut(index);
        }
        // What was kept by position past the cut belongs to messages now gone.
        self.focused = None;
        self.selection = None;
        self.expanded.retain(|&(chat, i)| chat != id || i < index);
        match cursor {
            Some(cursor) => {
                if let Some(Err(e)) = self.sessions.get_mut(&id).map(|s| s.rewind(&cursor)) {
                    self.fail(id, format!("Cannot rewind: {e}"));
                }
            }
            // Before the first message: a new session is the same thing.
            None => {
                self.sessions.remove(&id);
                if let Some(chat) = self.chat_mut(id) {
                    chat.session = None;
                }
            }
        }
        let text = text.to_string();
        if let Some(chat) = self.chat_mut(id) {
            chat.files = files;
            if edit {
                chat.prompt.text = text.clone();
            }
        }
        if edit {
            self.nvim.open(&buffer(id), Some(&text), true, false);
        } else if let Some((text, files)) = self.chat_mut(id).and_then(|c| c.send(text)) {
            self.ask(id, text, files);
        }
        cx.notify();
    }
}
