//! The prompt: Neovim's events, the "/" and "@" completions, and `!` commands.

use gpui::{Context, Task};

use crate::nvim::Event;

use super::*;

impl Drawer {
    pub(super) fn on_nvim(&mut self, event: Event, cx: &mut Context<Self>) {
        match event {
            Event::State { name, text, cursor, mode, selection } => {
                self.inserting = mode.starts_with('i');
                let state = Prompt { text, cursor, mode, selection };
                if name == SEARCH {
                    if self.search.is_some() {
                        self.update_search(state);
                    }
                    return cx.notify();
                }
                if name == FIND {
                    self.find_typed(state);
                    return cx.notify();
                }
                if name == TODO {
                    if let Some((_, prompt)) = &mut self.todo_edit {
                        *prompt = state;
                    }
                    return cx.notify();
                }
                let chat = chat_of_buffer(&name);
                if chat == Some(self.active) {
                    // Keeps the caret's line in view.
                    let line = state.text.get(..state.cursor).unwrap_or(&state.text).matches('\n').count();
                    self.prompt_scroll.scroll_to_item(line);
                }
                let prompt = if name == RENAME {
                    self.renaming.as_mut().map(|(_, p)| p)
                } else {
                    chat.and_then(|id| self.chat_mut(id)).map(|c| &mut c.prompt)
                };
                if let Some(prompt) = prompt {
                    *prompt = state;
                }
                let active = &self.active_chat().prompt;
                if chat == Some(self.active)
                    && matches!(chat::completing(&active.text, active.cursor, self.agent_key), Some(chat::Completing::File { .. }))
                {
                    self.list_files(cx);
                }
            }
            Event::Cancel { name } if name == SEARCH => self.dispatch(Action::CloseSearch, cx),
            Event::Cancel { name } if name == FIND => self.dispatch(Action::CloseFind, cx),
            Event::Submit { name, text } if name == TODO => self.finish_todo_edit(Some(text), cx),
            Event::Cancel { name } if name == TODO => self.finish_todo_edit(None, cx),
            Event::Submit { name, text } if name == RENAME => {
                let chat = self.renaming.as_ref().map(|(id, _)| *id);
                let field = self.field.clone();
                if let Some(field) = field {
                    let action = match field {
                        // The field holds the last name only: the folder stays where it is (blank removes it).
                        Field::Folder(folder) => {
                            let to = match super::folders::parent(&folder) {
                                Some(parent) if !text.trim().is_empty() => format!("{parent}/{text}"),
                                _ => text,
                            };
                            Action::Folder { folder, to: Some(to), folded: None }
                        }
                        Field::Cron(id) => Action::Schedule { chat: Some(id), cron: Some(text), text: None, paused: None },
                        Field::Answer(id, _) => {
                            if let Some((_, prompt)) = &mut self.renaming {
                                prompt.text = text;
                            }
                            Action::SubmitAnswers { chat: Some(id) }
                        }
                    };
                    // A cron line that will not do keeps the card open, saying why.
                    match self.run(action, cx) {
                        Ok(_) => self.finish_rename(None),
                        Err(e) => self.show_toast(&e, cx),
                    }
                    return cx.notify();
                }
                match self.tagging {
                    Some(message) => {
                        self.finish_rename(None);
                        self.dispatch(Action::Tag { chat, message: Some(message), reply: false, tags: vec![text] }, cx);
                    }
                    None => self.dispatch(Action::Rename { chat, title: text, tab: self.naming_tab }, cx),
                }
            }
            Event::Cancel { name } if name == RENAME => self.dispatch(Action::CancelRename, cx),
            Event::Submit { name, text } => {
                let Some(id) = chat_of_buffer(&name) else { return };
                // An empty prompt has nothing to send, and nothing to say about it.
                self.run(Action::Send { chat: Some(id), text: Some(text), files: Vec::new() }, cx).ok();
            }
            Event::Cancel { .. } => {}
            Event::Hide => self.dispatch(Action::Hide, cx),
            Event::Exited => {
                // A fresh Neovim, with each chat's draft put back as it is opened.
                (self.nvim, self._nvim_events) = start_nvim(cx);
                self.buffered.clear();
                self.renaming = None;
                self.search = None;
                self.show_buffer(self.active);
            }
        }
        cx.notify();
    }

    /// The completions for the prompt on screen, if it is completing.
    pub(super) fn completion(&self) -> Option<Completion> {
        let chat = self.active_chat();
        let (text, cursor) = (&chat.prompt.text, chat.prompt.cursor);
        match chat::completing(text, cursor, self.agent_key)? {
            // Other chats ("do \">\" which shows autocomplete of all running agents to ref it"):
            // working ones first, then the rest of the open ones.
            chat::Completing::Agent { start, query } => {
                let query = query.to_lowercase();
                let mut found: Vec<&Chat> = self
                    .chats
                    .iter()
                    .filter(|c| c.open && c.id != chat.id && (c.title.to_lowercase().contains(&query) || c.id.to_string().starts_with(&query)))
                    .collect();
                found.sort_by_key(|c| !c.busy);
                let items = found.into_iter().take(COMPLETIONS).map(|c| {
                    let state = if c.waiting() { "waiting" } else if c.busy { "working" } else { "idle" };
                    // A link the agent reads as the chat's id, and the drawer draws as its tab.
                    (format!("{}  ·  chat {}  ·  {state}", c.title, c.id), format!("[{}](drawer://chat/{}) ", c.title, c.id))
                });
                Some(Completion { range: start..cursor, items: items.collect(), title: "Agents  ·  Tab to complete" })
            }
            chat::Completing::Command(query) => {
                let mut found: Vec<&agent::SlashCommand> = chat.commands.iter().filter(|c| c.name.contains(query)).collect();
                found.sort_by_key(|c| !c.name.starts_with(query));
                let items = found.into_iter().take(COMPLETIONS).map(|c| {
                    let about = c.description.lines().next().unwrap_or("");
                    let label = if about.is_empty() { format!("/{}", c.name) } else { format!("/{}  ·  {about}", c.name) };
                    (label, format!("/{} ", c.name))
                });
                Some(Completion { range: 0..text.len(), items: items.collect(), title: "Commands  ·  Tab to complete" })
            }
            // A path from / or ~ lists that folder, so all of the disk is in reach.
            chat::Completing::File { start, query } if query.starts_with('/') || query.starts_with('~') => {
                let items = browse(query).into_iter().take(COMPLETIONS).map(|path| {
                    // A folder stays open for its own entries; a file ends the mention.
                    let insert = if path.ends_with('/') { format!("@{path}") } else { format!("@{path} ") };
                    (path, insert)
                });
                Some(Completion { range: start..cursor, items: items.collect(), title: "Files  ·  Tab to complete" })
            }
            chat::Completing::File { start, query } => {
                let files = self.file_lists.get(&self.folder(chat))?;
                let items = chat::match_files(files, query, COMPLETIONS).into_iter().map(|f| (f.clone(), format!("@{f} ")));
                Some(Completion { range: start..cursor, items: items.collect(), title: "Files  ·  Tab to complete" })
            }
        }
        .filter(|c| !c.items.is_empty())
    }

    /// Replaces the chat's prompt text, caret at the end. The prompt on
    /// screen is replaced in Neovim, typing; another chat's buffer only
    /// gets the text.
    pub(super) fn set_prompt(&mut self, id: usize, text: String, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.prompt.text = text.clone();
        chat.prompt.cursor = text.len();
        if self.current_buffer() == buffer(id) {
            self.nvim.replace(&text, text.len());
        } else if self.buffered.contains(&id) {
            self.nvim.set(&buffer(id), &text);
        }
        cx.notify();
    }

    /// Steps through what the user sent in chat `id`, as a shell's history
    /// does (Ctrl+Up older, `by` -1; Ctrl+Down newer, 1). Past the newest, the
    /// draft typed before comes back. Editing a recalled message starts over
    /// from it.
    pub(super) fn recall(&mut self, id: usize, by: isize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat(id) else { return };
        let mut sent: Vec<String> = chat
            .messages
            .iter()
            .rev()
            .filter_map(|m| match m {
                Message::User { text, .. } if !text.trim().is_empty() => Some(text.to_string()),
                _ => None,
            })
            .collect();
        sent.dedup();
        let text = chat.prompt.text.clone();
        // (chat, steps back, the draft, what was put in the prompt)
        let (back, draft) = match self.recalled.take() {
            Some((chat, back, draft, put)) if chat == id && put == text => (back, draft),
            _ => (0, text),
        };
        let back = (back as isize - by).clamp(0, sent.len() as isize) as usize;
        let put = if back == 0 { draft.clone() } else { sent[back - 1].clone() };
        if back > 0 {
            self.recalled = Some((id, back, draft, put.clone()));
        }
        self.set_prompt(id, put, cx);
    }

    /// Writes completion `index` into the prompt.
    pub(super) fn complete(&mut self, index: usize, cx: &mut Context<Self>) -> Result<(), String> {
        let completion = self.completion().ok_or("the prompt is not completing a \"/\" command or \"@\" file")?;
        let (_, insert) = completion.items.get(index).ok_or_else(|| format!("no completion {index}"))?;
        let id = self.active;
        let text = &self.active_chat().prompt.text;
        let text = format!("{}{insert}{}", &text[..completion.range.start], &text[completion.range.end..]);
        let caret = completion.range.start + insert.len();
        if let Some(chat) = self.chat_mut(id) {
            chat.prompt.text = text.clone();
            chat.prompt.cursor = caret;
        }
        self.pick = 0;
        self.nvim.replace(&text, caret);
        cx.notify();
        Ok(())
    }

    /// Runs a `!` command in the chat's folder; its output goes to Claude
    /// with the next message.
    pub(super) fn run_shell(&mut self, id: usize, command: String, cx: &mut Context<Self>) {
        self.shells += 1;
        let card = format!("shell-{}", self.shells);
        let Some(chat) = self.chat(id) else { return };
        let folder = self.folder(chat);
        if let Some(chat) = self.chat_mut(id) {
            chat.push_shell(card.clone(), &command);
        }
        cx.spawn(async move |this, cx| {
            let run = command.clone();
            let (output, ok) = cx
                .background_executor()
                .spawn(async move {
                    match std::process::Command::new("sh").arg("-c").arg(&run).current_dir(&folder).stdin(std::process::Stdio::null()).output() {
                        Ok(out) => {
                            let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
                            (text.trim_end().to_string(), out.status.success())
                        }
                        Err(e) => (format!("Cannot run it: {e}"), false),
                    }
                })
                .await;
            this.update(cx, |d, cx| {
                if let Some(chat) = d.chat_mut(id) {
                    chat.finish_shell(&card, &command, output, ok);
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
        cx.notify();
    }
}

/// Starts the prompt's Neovim, with its events going to the drawer.
pub(super) fn start_nvim(cx: &mut Context<Drawer>) -> (Nvim, Task<()>) {
    let (nvim, events) = Nvim::spawn().expect("drawer: cannot start nvim");
    let task = cx.spawn(async move |this, cx| {
        while let Ok(event) = events.recv().await {
            if this.update(cx, |d, cx| d.on_nvim(event, cx)).is_err() {
                break;
            }
        }
    });
    (nvim, task)
}

/// How many completions the menu over the composer lists.
pub(super) const COMPLETIONS: usize = 8;

/// The entries of the folder a typed path is in that start with its last
/// part, as paths written the way it was typed ("~/" stays "~/"). Folders
/// end in "/"; hidden ones show once the part starts with ".".
// shortcut: reads the folder on every render while the menu is up, fine for one folder; cache it if a huge one lags.
pub(super) fn browse(typed: &str) -> Vec<String> {
    let (folder, part) = typed.rsplit_once('/').map_or((typed, ""), |(f, p)| (f, p));
    let folder = format!("{folder}/");
    let on_disk = match folder.strip_prefix('~') {
        Some(rest) => format!("{}{rest}", std::env::var("HOME").unwrap_or_default()),
        None => folder.clone(),
    };
    let part = part.to_lowercase();
    let Ok(entries) = std::fs::read_dir(&on_disk) else { return Vec::new() };
    let mut found: Vec<String> = entries
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().into_owned();
            let lower = name.to_lowercase();
            let shown = lower.starts_with(&part) && (part.starts_with('.') || !name.starts_with('.'));
            let dir = std::fs::metadata(e.path()).is_ok_and(|m| m.is_dir());
            shown.then(|| format!("{folder}{name}{}", if dir { "/" } else { "" }))
        })
        .collect();
    found.sort();
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paths_list_their_folder() {
        let dir = std::env::temp_dir().join(format!("drawer-browse-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("src")).unwrap();
        for f in ["main.rs", "Makefile", ".hidden"] {
            std::fs::write(dir.join(f), "").unwrap();
        }
        let base = dir.display().to_string();
        let names = |typed: &str| browse(typed).into_iter().map(|p| p[base.len()..].to_string()).collect::<Vec<_>>();
        assert_eq!(names(&format!("{base}/")), ["/Makefile", "/main.rs", "/src/"]);
        assert_eq!(names(&format!("{base}/m")), ["/Makefile", "/main.rs"]);
        assert_eq!(names(&format!("{base}/.")), ["/.hidden"]);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
