//! Each chat's agent session (Claude Code's or Codex's): starting it, sending
//! to it, answering what it asks, its events, and switching agents.

use gpui::Context;

use super::*;

impl Drawer {
    /// Starts the chat's session (resuming its saved one) if it has none running.
    pub(super) fn ensure_session(&mut self, id: usize) {
        if self.sessions.contains_key(&id) {
            return;
        }
        let Some(chat) = self.chat_mut(id) else { return };
        let fork = chat.fork_of.take();
        // Its agent may still run under Rex from before a restart (host.rs).
        let back = chat.session.clone().filter(|_| fork.is_none() && !chat.load);
        let from = chat.host_seq;
        // Claude Code keeps a session only once it has a message: an empty one is started afresh.
        let resume = if chat.messages.is_empty() && !chat.load { None } else { chat.session.clone() };
        let mut options = agent::Options {
            agent: chat.agent,
            model: chat.model.take(),
            fork: fork.is_some(),
            load: chat.load,
            resume: fork.or(resume),
            ..Default::default()
        };
        let agent = chat.agent.name();
        if let Some(cwd) = chat.cwd.clone() {
            options.cwd = cwd;
        }
        options.instructions = instructions(id, &self.skills);
        options.chat = Some(id);
        let mut attached = None;
        if let Some(session) = back {
            let resume = options.resume.replace(session);
            match agent::Session::attach(&options, from) {
                Ok(found) => attached = found,
                Err(e) => {
                    eprintln!("drawer: cannot go back to chat {id}'s {agent} under Rex: {e}; starting it again");
                    crate::host::kill(id);
                }
            }
            options.resume = resume;
        }
        let back = attached.is_some();
        let started = attached.map_or_else(
            || {
                // A new host numbers its lines from 1.
                if let Some(chat) = self.chat_mut(id) {
                    chat.host_seq = 0;
                }
                agent::Session::start(&options)
            },
            Ok,
        );
        match started {
            Ok((session, events)) => {
                // A turn that ran on while the drawer was away.
                if back && session.queued() > 0 && let Some(chat) = self.chat_mut(id) {
                    chat.busy = true;
                }
                let tx = self.agent_events.clone();
                let process = session.process();
                std::thread::spawn(move || {
                    for event in events {
                        if tx.send_blocking((id, process, event)).is_err() {
                            break;
                        }
                    }
                });
                self.sessions.insert(id, session);
            }
            Err(e) => self.fail(id, format!("Cannot start {agent}: {e}")),
        }
    }

    /// After a restart: goes back to every chat's agent still running under
    /// Rex (host.rs), shown or not, so a turn's output keeps coming; ends the
    /// hosts of chats that are gone.
    pub(super) fn reattach_hosts(&mut self) {
        let ids: Vec<usize> =
            self.chats.iter().filter(|c| c.session.is_some() && crate::host::socket(c.id).exists()).map(|c| c.id).collect();
        for id in ids {
            self.ensure_session(id);
        }
        let keep: Vec<usize> = self.sessions.keys().copied().collect();
        crate::host::sweep(&keep);
    }

    /// Hands the chat to another agent, or only changes its model if that one
    /// answers it already. The agent is told the conversation with the next message.
    pub(super) fn switch_agent(&mut self, id: usize, agent: agent::Agent, model: Option<String>, cx: &mut Context<Self>) -> Result<(), String> {
        let chat = self.chat_mut(id).ok_or("no such chat")?;
        if chat.agent == agent {
            return model.map_or(Ok(()), |model| self.set(id, "model".into(), model, cx));
        }
        if chat.busy {
            return Err(format!("{} is working: stop it first", chat.agent.name()));
        }
        chat.switch(agent, model);
        self.menu = None;
        self.sessions.remove(&id);
        self.ensure_session(id);
        cx.notify();
        Ok(())
    }

    /// What the chat's agent missed, to go ahead of the next message; the
    /// whole conversation goes to a file it can read.
    pub(super) fn handoff(&mut self, id: usize) -> Result<String, String> {
        let Some(chat) = self.chat_mut(id) else { return Ok(String::new()) };
        let Some(from) = chat.unseen else { return Ok(String::new()) };
        let dir = store::dir().join("handoff");
        let file = dir.join(format!("chat-{id}.md"));
        std::fs::create_dir_all(&dir)
            .and_then(|()| std::fs::write(&file, chat.to_markdown()))
            .map_err(|e| format!("cannot write the conversation for {}: {}: {e}", chat.agent.name(), file.display()))?;
        chat.unseen = None;
        Ok(chat.handoff(from, &file))
    }

    /// Sends a message to the chat's session.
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
                self.stopped(id, &e);
            }
            None => {}
        }
    }

    /// Its process is gone.
    fn stopped(&mut self, id: usize, why: &std::io::Error) {
        let agent = self.chat(id).map_or("The agent", |c| c.agent.name());
        self.fail(id, format!("{agent} stopped: {why}"));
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
            self.stopped(id, &e);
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

    pub(super) fn on_agent(&mut self, id: usize, process: u32, event: agent::Event, cx: &mut Context<Self>) {
        // Last words of a session closed on purpose (its tab, the chat deleted) or
        // replaced (another agent): not the chat's any more.
        if self.sessions.get(&id).is_none_or(|s| s.process() != process) {
            return;
        }
        // A host's line (host.rs): its events, then where to go on from after a restart.
        if let agent::Event::Host { seq, events } = event {
            for event in events {
                self.on_agent(id, process, event, cx);
            }
            if let Some(chat) = self.chat_mut(id) {
                chat.host_seq = seq;
            }
            return;
        }
        if matches!(event, agent::Event::Exited { .. }) {
            self.sessions.remove(&id);
        }
        let visible = self.visible;
        let on_screen = visible && matches!(self.view, View::Chat) && self.panes().contains(&id);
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
        // Not for a loaded session's history.
        let old = (matches!(event, agent::Event::Plan(_)) && chat.busy).then(|| chat.todo().map(<[_]>::to_vec)).flatten();
        let agent = chat.agent;
        let models = match &event {
            agent::Event::Settings(settings) => settings.iter().find(|s| s.id == "model").map(|s| s.options.clone()),
            _ => None,
        };
        let limits = match &event {
            agent::Event::Context { limits, .. } => *limits,
            _ => None,
        };
        chat.apply(event);
        // A scheduled run's share of Claude's windows: how far they moved since it was sent.
        if let Some(l) = limits
            && let Some(run) = chat.current_run().filter(|r| r.status == crate::schedule::RunStatus::Running)
            && let Some(w) = run.load.window
        {
            run.load.share = Some(((l.five_hour - w.0).max(0.), (l.seven_day - w.1).max(0.)));
        }
        if let Some(limits) = limits {
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs());
            self.claude_limits = Some((now, limits));
        }
        if let Some(models) = models {
            self.models.insert(agent, models);
        }
        if let Some(old) = old {
            self.list_changed(id, crate::widget::PLAN, &old, false, cx);
        }
        let asks = asks.filter(|_| !self.quest_answers(id, cx));
        let Some(chat) = self.chat_mut(id) else { return };
        if done && !on_screen && asks.is_none() {
            chat.unread = true;
        }
        // What it asks is read too, but not a whole command.
        let asked = asks.clone().filter(|_| chat.voice && !chat.muted).map(|a| if a.starts_with("Wants to run:") { "May I run a command?".into() } else { a });
        self.read_on(id, done || asked.is_some(), cx);
        if let Some(asked) = asked {
            self.say(id, &asked, cx);
        }
        let Some(chat) = self.chat_mut(id) else { return };
        // A sound and the queue for every ask and every finished turn, never for
        // a turn an agent started; a banner only while the drawer is hidden, as
        // its tabs show the rest.
        let said = match asks {
            Some(asks) => Some((asks, true)),
            None if done => Some((chat.last_answer().unwrap_or("Done.").to_string(), false)),
            None => None,
        };
        if let Some((body, urgent)) = said.filter(|_| !chat.quiet) {
            self.notify(id, &body, urgent, !visible, cx);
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
            self.stopped(id, &e);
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
        // Only Claude Code's sessions can be rewound, and only to its own messages.
        let cursor = cursor.clone().filter(|_| chat.agent == agent::Agent::Claude);
        let (text, files) = (text.clone(), files.clone());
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
            // A new session, told what came before.
            None => {
                self.sessions.remove(&id);
                if let Some(chat) = self.chat_mut(id) {
                    chat.restart();
                }
            }
        }
        let text = text.to_string();
        if let Some(chat) = self.chat_mut(id) {
            chat.files = files;
        }
        if edit {
            self.set_prompt(id, text, cx);
        } else {
            let before = self.handoff(id)?;
            if let Some((text, files)) = self.chat_mut(id).and_then(|c| c.send(text)) {
                self.ask(id, before + &text, files);
            }
        }
        cx.notify();
        Ok(())
    }
}

/// The drawer skill (skill/SKILL.md), built in: every chat's Claude can drive
/// the drawer it runs in, as other agents do with the skill installed.
const SKILL: &str = include_str!("../../skill/SKILL.md");

/// The skills loaded into a new chat's prompt when none are chosen yet.
pub fn default_skills() -> Vec<String> {
    vec!["drawer".into()]
}

/// A skill that can go into every chat's base prompt: the drawer's own,
/// built in, or one under ~/.claude/skills.
pub(super) struct Skill {
    pub name: String,
    pub description: String,
    body: String,
}

/// A SKILL.md's name and description, from its frontmatter, and its body.
// shortcut: reads one-line `name:` and `description:` only; parse YAML if a
// skill's description spans lines.
fn parse_skill(text: &str) -> Option<Skill> {
    let (front, body) = text.strip_prefix("---\n")?.split_once("\n---\n")?;
    let field = |key: &str| {
        front.lines().find_map(|l| l.strip_prefix(key)?.strip_prefix(':')).map(|v| v.trim().trim_matches('"').to_string())
    };
    Some(Skill { name: field("name")?, description: field("description").unwrap_or_default(), body: body.trim().to_string() })
}

/// The skills there are to load: the drawer's, then those under
/// ~/.claude/skills (two folders deep at most), by name.
pub(super) fn skills() -> Vec<Skill> {
    let mut found: Vec<Skill> = parse_skill(SKILL).into_iter().collect();
    let mut dirs: Vec<(std::path::PathBuf, usize)> =
        std::env::var_os("HOME").map(|home| (std::path::PathBuf::from(home).join(".claude/skills"), 0)).into_iter().collect();
    while let Some((dir, depth)) = dirs.pop() {
        let Ok(entries) = std::fs::read_dir(&dir) else { continue };
        for path in entries.flatten().map(|e| e.path()) {
            if path.is_dir() && depth < 2 {
                dirs.push((path, depth + 1));
            } else if path.file_name().is_some_and(|n| n == "SKILL.md")
                && let Some(skill) = std::fs::read_to_string(&path).ok().as_deref().and_then(parse_skill)
                && !found.iter().any(|s| s.name == skill.name)
            {
                found.push(skill);
            }
        }
    }
    found[1..].sort_by(|a, b| a.name.cmp(&b.name));
    found
}

/// What chat `id`'s Claude is told: which chat it is and how to use the
/// drawer, then the bodies of the skills `loaded`.
/// How to use the sidebar's widgets and tags, for every chat's Claude; `{id}` is the chat.
const GUIDE: &str = include_str!("../../skill/widgets.md");

fn instructions(id: usize, loaded: &[String]) -> String {
    let bodies: Vec<String> = skills()
        .into_iter()
        .filter(|s| loaded.contains(&s.name))
        // The drawer skill takes the API reference generated from the code.
        .map(|s| s.body.replace(super::api::MARK, &super::api::reference()))
        .collect();
    format!(
        "You are drawer chat {id}, one of several chats in the drawer. With `drawer ctl` you can read \
         and drive every chat, not only this one: `drawer ctl state` lists them all, `drawer ctl messages \
         --chat N` reads one, `drawer ctl send \"…\" --chat N --wait` hands it a task and returns its reply, \
         and every other action takes `--chat N` too. Use this when the user asks about or for something \
         in another chat or in the drawer itself. Never `wait` on, or `send` to, chat {id}: that is you, \
         mid-turn, so it would only wait on itself. When a reply names a chat, write it as a link, \
         `[title](drawer://chat/N)`: clicking it opens that tab.\n\n\
         The todo list comes first, always: at the start of every turn, before any other tool call or \
         reply, update it with `drawer ctl widget todo --chat {id} --patch \"[~] Read the code\\n[ ] Fix \
         the login\\n[x] Old step\\n[-] Dropped step\"`: only the lines that changed (`[ ]` to do, `[~]` \
         doing, `[x]` done, `[-]` drops it), or `--text` for the whole list. Add what the user just asked \
         for, and mark what you are starting. Then keep it current as you work: a step `[~]` when you \
         start it, `[x]` as soon as it is done. The list is always \
         the first priority and never stale: each message from the user comes with the list as it \
         stands (`<drawer-todo>`), which the user may have edited, and a hook (`drawer hook stop`) \
         sends you back before a turn ends if the list was not updated since the user's last message \
         or a step is left `[~]` that is not still running. Before your last words, mark done \
         what is done and leave `[ ]` what waits on the user. Work on several steps \
         at once where they are independent (subagents, background shells, parallel tool calls), \
         and mark every one of them `[~]` while it runs, so the list shows all that is \
         going on. Read \
         it back with `drawer ctl state --chat {id}` (`chat.todo`) when you resume or the user asks \
         where things stand; the user can edit it too, and you are then sent only what changed. \
         Another chat's list is read the same way with its id. It shows in a sidebar beside the \
         conversation.\n\n{}\n\n{}",
        GUIDE.replace("{id}", &id.to_string()),
        bodies.join("\n\n")
    )
}

#[cfg(test)]
mod instruction_tests {
    #[test]
    fn the_skill_goes_in_without_its_frontmatter() {
        let text = super::instructions(7, &super::default_skills());
        assert!(text.starts_with("You are drawer chat 7,"));
        assert!(text.contains("Never `wait` on, or `send` to, chat 7"));
        assert!(!text.contains("name: drawer"));
        assert!(text.contains("# Driving the drawer"));
        assert!(text.contains("drawer ctl widget prs --chat 7") && !text.contains("{id}"));
        assert!(text.contains("| `send` |"), "the generated API reference is in");
        assert!(!super::instructions(7, &[]).contains("# Driving the drawer"));
    }

    #[test]
    fn a_skill_is_read_from_its_frontmatter() {
        let skill = super::parse_skill("---\nname: nix\ndescription: \"Rebuilds\"\n---\n\n# Nix\n").unwrap();
        assert_eq!((skill.name.as_str(), skill.description.as_str(), skill.body.as_str()), ("nix", "Rebuilds", "# Nix"));
        assert!(super::parse_skill("no frontmatter").is_none());
    }
}
