//! The chats: finding them, opening, closing and ordering their tabs,
//! renaming, forking, importing and exporting.

use std::{path::PathBuf, time::SystemTime};

use gpui::Context;

use super::*;

impl Drawer {
    pub(super) fn chat(&self, id: usize) -> Option<&Chat> {
        self.chats.iter().find(|c| c.id == id)
    }

    pub(super) fn chat_mut(&mut self, id: usize) -> Option<&mut Chat> {
        self.chats.iter_mut().find(|c| c.id == id)
    }

    pub(super) fn active_chat(&self) -> &Chat {
        self.chat(self.active).expect("the active chat exists")
    }

    /// Starts a chat and shows it; its id.
    pub(super) fn new_chat(&mut self, cx: &mut Context<Self>) -> usize {
        // Started in the same folder as the chat on screen.
        let cwd = self.active_chat().cwd.clone();
        self.add_chat(|id| Chat { cwd, ..Chat::new(id) }, cx)
    }

    /// Adds the chat `make` builds around the next id, and shows it; its id.
    fn add_chat(&mut self, make: impl FnOnce(usize) -> Chat, cx: &mut Context<Self>) -> usize {
        let id = self.next_id;
        self.next_id += 1;
        self.chats.push(make(id));
        self.open(id, cx);
        id
    }

    /// The open chats in the tab strip's order: pinned first.
    pub(super) fn tab_order(&self) -> Vec<usize> {
        let open = self.chats.iter().filter(|c| c.open);
        open.clone().filter(|c| c.pinned).chain(open.filter(|c| !c.pinned)).map(|c| c.id).collect()
    }

    /// Shows the tab `by` places along, wrapping round.
    pub(super) fn step_tab(&mut self, by: isize, cx: &mut Context<Self>) {
        let order = self.tab_order();
        let at = order.iter().position(|id| *id == self.active).unwrap_or(0) as isize;
        let next = order[(at + by).rem_euclid(order.len() as isize) as usize];
        self.open(next, cx);
    }

    /// Asks for the folder a chat works in. Only before its first message:
    /// the session is started over there.
    pub(super) fn pick_folder(&mut self, id: usize, cx: &mut Context<Self>) {
        let start = self.chat(id).and_then(|c| c.cwd.clone()).or_else(|| std::env::var_os("HOME").map(PathBuf::from));
        cx.spawn(async move |this, cx| {
            let picked = cx
                .background_executor()
                .spawn(async move {
                    let mut zenity = std::process::Command::new("zenity");
                    zenity.args(["--file-selection", "--directory", "--title=Folder for Claude to work in"]);
                    if let Some(start) = start {
                        zenity.arg(format!("--filename={}/", start.display()));
                    }
                    let out = zenity.output().ok().filter(|o| o.status.success())?;
                    let path = String::from_utf8_lossy(&out.stdout).trim().to_string();
                    (!path.is_empty()).then(|| PathBuf::from(path))
                })
                .await;
            let Some(folder) = picked else { return };
            this.update(cx, |d, cx| d.dispatch(Action::SetFolder { chat: Some(id), folder: Some(folder) }, cx)).ok();
        })
        .detach();
    }

    /// Starts the chat's session over in `folder`.
    pub(super) fn set_folder(&mut self, id: usize, folder: PathBuf, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.cwd = Some(folder);
        chat.session = None;
        self.sessions.remove(&id);
        self.ensure_session(id);
        cx.notify();
    }

    /// Lists Claude Code's stored sessions for the history, off the UI thread.
    pub(super) fn load_stored(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            let listed = cx.background_executor().spawn(async { agent::list_sessions() }).await;
            this.update(cx, |d, cx| match listed {
                Ok(sessions) => {
                    d.stored = sessions;
                    cx.notify();
                }
                Err(e) => eprintln!("drawer: cannot list Claude Code's sessions: {e}"),
            })
            .ok();
        })
        .detach();
    }

    /// Opens a session started elsewhere as a chat, its history replayed
    /// into it; the chat's id.
    pub(super) fn import(&mut self, stored: agent::StoredSession, cx: &mut Context<Self>) -> usize {
        if let Some(id) = self.chats.iter().find(|c| c.session.as_ref() == Some(&stored.id)).map(|c| c.id) {
            self.open(id, cx);
            return id;
        }
        self.add_chat(
            |id| {
                let mut chat = Chat::new(id);
                if !stored.title.is_empty() {
                    chat.title = stored.title.into();
                    chat.named = true;
                }
                chat.session = Some(stored.id);
                chat.load = true;
                chat.cwd = Some(stored.cwd);
                chat
            },
            cx,
        )
    }

    /// The folder a chat works in.
    pub(super) fn folder(&self, chat: &Chat) -> PathBuf {
        chat.cwd.clone().unwrap_or_else(|| std::env::var_os("HOME").map_or_else(|| "/".into(), PathBuf::from))
    }

    /// Saves a chat as markdown where the user picks.
    pub(super) fn export(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat(id) else { return };
        let markdown = chat.to_markdown();
        let name: String = chat.title.chars().map(|c| if c.is_alphanumeric() || c == ' ' || c == '-' { c } else { '_' }).collect();
        let home = std::env::var("HOME").unwrap_or_default();
        cx.spawn(async move |this, cx| {
            let failed = cx.background_executor().spawn(async move {
                let out = std::process::Command::new("zenity")
                    .args(["--file-selection", "--save", "--confirm-overwrite", "--title=Export chat"])
                    .arg(format!("--filename={home}/{}.md", name.trim()))
                    .output();
                let Some(path) = out.ok().filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
                else {
                    return None;
                };
                std::fs::write(&path, markdown).err().map(|e| format!("Cannot export the chat: {path}: {e}"))
            });
            if let Some(failed) = failed.await {
                this.update(cx, |d, cx| d.show_toast(&failed, cx)).ok();
            }
        })
        .detach();
    }

    /// A copy of a chat to go another way from, with its own copy of the
    /// session: the original carries on untouched. The copy's id.
    pub(super) fn fork(&mut self, id: usize, cx: &mut Context<Self>) -> Option<usize> {
        let chat = self.chat(id)?;
        // Chat holds UI handles and so is not Clone; its saved form copies it.
        let mut copy = serde_json::to_value(chat).and_then(serde_json::from_value::<Chat>).ok()?;
        copy.rename(format!("{} (fork)", copy.title));
        copy.pinned = false;
        copy.fork_of = copy.session.take();
        copy.updated = SystemTime::now();
        Some(self.add_chat(|id| Chat { id, ..copy }, cx))
    }

    /// Shows a chat, giving it a tab again if it had none.
    pub(super) fn open(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.open = true;
        chat.unread = false;
        self.place(id);
        self.active = id;
        self.view = View::Chat;
        self.renaming = None;
        self.search = None;
        self.todo_edit = None;
        self.selection = None;
        self.focused = None;
        self.menu = None;
        self.show_buffer(id);
        self.ensure_session(id);
        cx.notify();
    }

    /// Focuses chat `id` if it is not the one on screen: a click in another pane.
    pub(super) fn focus_chat(&mut self, id: usize, cx: &mut Context<Self>) {
        if self.active != id {
            self.open(id, cx);
        }
    }

    /// Whether chat `id` edits as vim does (an unknown one does).
    pub(super) fn vim(&self, id: usize) -> bool {
        self.chat(id).is_none_or(|c| c.vim)
    }

    /// Puts Neovim on the chat's prompt, restoring a saved draft the first time.
    pub(super) fn show_buffer(&mut self, id: usize) {
        let draft = if self.buffered.insert(id) {
            self.chat(id).map(|c| c.prompt.text.clone()).filter(|t| !t.is_empty())
        } else {
            None
        };
        let how = Editing { insert: self.inserting, single_line: false, cancels: false, vim: self.vim(id) };
        self.nvim.open(&buffer(id), draft.as_deref(), how);
    }

    /// Closes a tab. The chat stays in history.
    pub(super) fn close(&mut self, id: usize, cx: &mut Context<Self>) {
        // An empty chat has nothing for the history: it goes, unless it is the
        // last tab, which would only come back as a new "Chat N+1". Closing
        // the last tab otherwise leaves a fresh chat in its place (after_removing).
        if self.chat(id).is_some_and(|c| c.messages.is_empty() && c.prompt.text.trim().is_empty() && !c.busy) {
            if self.tab_order().len() <= 1 {
                return;
            }
            return self.delete(id, cx);
        }
        // Its session ends, unless Claude is working: that finishes first, in
        // the background. The next message resumes it.
        let busy = self.chat(id).is_some_and(|c| c.busy);
        if !busy {
            self.sessions.remove(&id);
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.open = false;
        }
        self.after_removing(id, cx);
    }

    /// Deletes a chat outright.
    pub(super) fn delete(&mut self, id: usize, cx: &mut Context<Self>) {
        self.chats.retain(|c| c.id != id);
        self.sessions.remove(&id);
        self.buffered.remove(&id);
        self.nvim.drop_buffer(&buffer(id));
        self.after_removing(id, cx);
    }

    /// When a chat lost its tab: the last open one takes over the screen, or
    /// a new chat if none is open.
    pub(super) fn after_removing(&mut self, id: usize, cx: &mut Context<Self>) {
        let was_renaming = self.renaming.as_ref().is_some_and(|(renaming, _)| *renaming == id);
        if self.active == id {
            match self.chats.iter().rev().find(|c| c.open).map(|c| c.id) {
                Some(next) => self.open(next, cx),
                None => {
                    self.new_chat(cx);
                }
            }
        } else if was_renaming {
            self.renaming = None;
            self.show_buffer(self.active);
        }
        cx.notify();
    }

    /// Puts chat `from` where chat `to` is, as when dropping its tab there.
    pub(super) fn move_tab(&mut self, from: usize, to: usize, cx: &mut Context<Self>) {
        let position = |chats: &[Chat], id| chats.iter().position(|c| c.id == id);
        let (Some(i), Some(j)) = (position(&self.chats, from), position(&self.chats, to)) else { return };
        let chat = self.chats.remove(i);
        self.chats.insert(j, chat);
        cx.notify();
    }

    pub(super) fn start_rename(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(title) = self.chat(id).map(|c| c.title.to_string()) else { return };
        self.nvim.open(RENAME, Some(&title), Editing::field(self.vim(id)));
        let prompt = Prompt { cursor: title.len(), text: title, ..Prompt::default() };
        self.renaming = Some((id, prompt));
        cx.notify();
    }

    /// Ends a rename, keeping `title` if given and not blank.
    pub(super) fn finish_rename(&mut self, title: Option<String>) {
        let Some((id, _)) = self.renaming.take() else { return };
        if let Some(title) = title {
            self.retitle(id, &title);
        }
        self.inserting = true;
        self.show_buffer(self.active);
    }

    /// Renames a chat, whitespace collapsed; false for a blank title, which is ignored.
    pub(super) fn retitle(&mut self, id: usize, title: &str) -> bool {
        let title = title.split_whitespace().collect::<Vec<_>>().join(" ");
        match self.chat_mut(id) {
            Some(chat) if !title.is_empty() => {
                chat.rename(title);
                true
            }
            _ => false,
        }
    }

    pub(super) fn toggle_history(&mut self, cx: &mut Context<Self>) {
        if self.view == View::Chat {
            self.load_stored(cx);
        }
        self.view = if self.view == View::History { View::Chat } else { View::History };
        cx.notify();
    }
}
