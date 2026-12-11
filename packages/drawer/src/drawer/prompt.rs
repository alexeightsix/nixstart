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
                    && matches!(chat::completing(&active.text, active.cursor), Some(chat::Completing::File { .. }))
                {
                    self.list_files(cx);
                }
            }
            Event::Cancel { name } if name == SEARCH => self.finish_search(cx),
            Event::Submit { name, text } if name == RENAME => self.finish_rename(Some(text)),
            Event::Cancel { name } if name == RENAME => self.finish_rename(None),
            Event::Submit { name, text } => {
                let Some(id) = chat_of_buffer(&name) else { return };
                // "!command" runs it here, as in Claude Code.
                if let Some(command) = text.trim_start().strip_prefix('!').map(str::trim).filter(|c| !c.is_empty()) {
                    return self.run_shell(id, command.to_string(), cx);
                }
                let Some(chat) = self.chat_mut(id) else { return };
                if let Some((text, files)) = chat.send(text) {
                    // What `!` commands printed goes along, ahead of the message.
                    let context = std::mem::take(&mut chat.shell_context);
                    let text = if context.is_empty() { text } else { format!("{context}\n{text}") };
                    self.ask(id, text, files);
                }
            }
            Event::Cancel { .. } => {}
            Event::Hide => self.hide(cx),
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
        match chat::completing(text, cursor)? {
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
            chat::Completing::File { start, query } => {
                let files = self.file_lists.get(&self.folder(chat))?;
                let items = chat::match_files(files, query, COMPLETIONS).into_iter().map(|f| (f.clone(), format!("@{f} ")));
                Some(Completion { range: start..cursor, items: items.collect(), title: "Files  ·  Tab to complete" })
            }
        }
        .filter(|c| !c.items.is_empty())
    }

    /// Writes completion `index` into the prompt.
    pub(super) fn complete(&mut self, index: usize, cx: &mut Context<Self>) {
        let Some(completion) = self.completion() else { return };
        let Some((_, insert)) = completion.items.get(index) else { return };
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
const COMPLETIONS: usize = 8;
