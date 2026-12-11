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
        options.instructions = instructions(id);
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

    /// Stops the answer being written in the chat.
    pub(super) fn stop(&mut self, id: usize) {
        if let Some(Err(e)) = self.sessions.get_mut(&id).map(|s| s.cancel()) {
            eprintln!("drawer: cannot cancel: {e}");
        }
    }

    /// Changes one of the chat's settings to one of its values; the
    /// session confirms it with new settings.
    pub(super) fn set(&mut self, id: usize, setting: String, value: String, cx: &mut Context<Self>) -> Result<(), String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        let Some(known) = chat.settings.iter().find(|s| s.id == setting) else {
            let ids: Vec<&str> = chat.settings.iter().map(|s| s.id.as_str()).collect();
            return Err(format!("no setting {setting:?}; there are {ids:?} (none until the session starts)"));
        };
        if !known.options.iter().any(|(v, _)| *v == value) {
            let values: Vec<&str> = known.options.iter().map(|(v, _)| v.as_str()).collect();
            return Err(format!("{setting} cannot be {value:?}; it can be {values:?}"));
        }
        self.menu = None;
        cx.notify();
        match self.sessions.get_mut(&id).map(|s| s.set(&setting, &value)) {
            Some(Err(e)) => Err(format!("cannot set {setting}: {e}")),
            _ => Ok(()),
        }
    }

    pub(super) fn on_agent(&mut self, id: usize, event: agent::Event, cx: &mut Context<Self>) {
        if matches!(event, agent::Event::Exited { .. }) {
            // Closed on purpose (its tab, or the chat deleted): nothing to say.
            if self.sessions.remove(&id).is_none() {
                return;
            }
        }
        let visible = self.visible;
        let on_screen = visible && self.active == id && matches!(self.view, View::Chat);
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
        // While the drawer is open its tabs show what wants the user, so only a
        // hidden drawer notifies, and never for a turn an agent started.
        let notifies = !visible && !chat.quiet;
        if !on_screen {
            if let Some(asks) = asks {
                if notifies {
                    notify(&chat.title, &asks, true);
                }
            } else if done {
                chat.unread = true;
                if notifies {
                    notify(&chat.title, chat.last_answer().unwrap_or("Done."), false);
                }
            }
        }
        cx.notify();
    }

    /// Answers question `index` of chat `id` with what is picked and `typed`
    /// for its free-text field (the prompt's text if None), or skips it
    /// (`answer` None).
    pub(super) fn reply_question(&mut self, id: usize, index: usize, answer: Option<Option<String>>, cx: &mut Context<Self>) {
        let Some(chat) = self.chat(id) else { return };
        let from_prompt = matches!(answer, Some(None));
        let typed = answer.map(|typed| typed.unwrap_or_else(|| chat.prompt.text.clone()));
        let free_text = matches!(chat.messages.get(index),
            Some(Message::Question { form, .. }) if form.fields.iter().any(|f| f.options.is_empty()));
        let Some((request, answers)) = self.chat_mut(id).and_then(|c| c.answer_question(index, typed.as_deref())) else {
            return;
        };
        // What was typed in the prompt went into the answer.
        if from_prompt && free_text && typed.is_some_and(|t| !t.trim().is_empty()) {
            self.set_prompt(id, String::new(), cx);
        }
        if let Some(Err(e)) = self.sessions.get_mut(&id).map(|s| s.reply(&request, answers)) {
            self.fail(id, format!("Claude Code stopped: {e}"));
        }
        cx.notify();
    }

    /// Alt+M: the next permission mode, as Claude Code's Shift+Tab.
    pub(super) fn cycle_mode(&mut self, id: usize, cx: &mut Context<Self>) -> Result<(), String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        let mode = chat.settings.iter().find(|s| s.id == "mode").ok_or("no modes until the session starts")?;
        let at = mode.options.iter().position(|(v, _)| *v == mode.current).unwrap_or(0);
        let (next, _) = mode.options.get((at + 1) % mode.options.len().max(1)).cloned().ok_or("no modes")?;
        self.set(id, "mode".into(), next, cx)
    }

    /// Sends user message `index` again, or puts it back in the prompt to
    /// change (`edit`): the session is rewound to before it either way.
    pub(super) fn redo(&mut self, id: usize, index: usize, edit: bool, cx: &mut Context<Self>) -> Result<(), String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        let Some(Message::User { text, files, cursor }) = chat.messages.get(index) else {
            return Err(format!("message {index} is not one of the user's"));
        };
        let (text, files, cursor) = (text.clone(), files.clone(), cursor.clone());
        let first = !chat.messages[..index].iter().any(|m| matches!(m, Message::User { .. }));
        if cursor.is_none() && !first {
            let why = "This message cannot be sent again: it has no point to rewind the session to.";
            self.fail(id, why.into());
            cx.notify();
            return Err(why.into());
        }
        if chat.busy {
            self.stop(id);
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.cut(index);
        }
        // What was kept by position past the cut belongs to messages now gone.
        if id == self.active {
            self.focused = None;
            self.selection = None;
        }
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
        }
        if edit {
            self.set_prompt(id, text, cx);
        } else if let Some((text, files)) = self.chat_mut(id).and_then(|c| c.send(text)) {
            self.ask(id, text, files);
        }
        cx.notify();
        Ok(())
    }
}

/// The drawer skill (skill/SKILL.md), built in: every chat's Claude can drive
/// the drawer it runs in, as other agents do with the skill installed.
const SKILL: &str = include_str!("../../skill/SKILL.md");

/// What chat `id`'s Claude is told about the drawer: which chat it is, and
/// the skill without its frontmatter.
fn instructions(id: usize) -> String {
    let body = SKILL.strip_prefix("---\n").and_then(|s| s.split_once("\n---\n")).map_or(SKILL, |(_, body)| body);
    format!(
        "You are drawer chat {id}, one of several chats in the drawer. With `drawer ctl` you can read \
         and drive every chat, not only this one: `drawer ctl state` lists them all, `drawer ctl messages \
         --chat N` reads one, `drawer ctl send \"…\" --chat N --wait` hands it a task and returns its reply, \
         and every other action takes `--chat N` too. Use this when the user asks about or for something \
         in another chat or in the drawer itself. Never `wait` on, or `send` to, chat {id}: that is you, \
         mid-turn, so it would only wait on itself. When a reply names a chat, write it as a link, \
         `[title](drawer://chat/N)`: clicking it opens that tab.\n\n{}",
        body.trim()
    )
}

#[cfg(test)]
mod instruction_tests {
    #[test]
    fn the_skill_goes_in_without_its_frontmatter() {
        let text = super::instructions(7);
        assert!(text.starts_with("You are drawer chat 7,"));
        assert!(text.contains("Never `wait` on, or `send` to, chat 7"));
        assert!(!text.contains("name: drawer"));
        assert!(text.contains("drawer ctl"));
    }
}
