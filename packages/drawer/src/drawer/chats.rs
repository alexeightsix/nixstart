//! The chats and their tabs: finding them, opening, closing, ordering and
//! moving them between tabs, renaming, forking, importing and exporting.

use std::path::PathBuf;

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

    /// The tab on screen.
    pub(super) fn tab(&self) -> &Tab {
        let id = self.active_chat().tab;
        self.tabs.iter().find(|t| t.id == id).expect("every open chat has a tab")
    }

    pub(super) fn tab_mut(&mut self) -> &mut Tab {
        self.tab_of(self.active).expect("every open chat has a tab")
    }

    /// The tab chat `id` is in.
    pub(super) fn tab_of(&mut self, id: usize) -> Option<&mut Tab> {
        let tab = self.chat(id)?.tab;
        self.tabs.iter_mut().find(|t| t.id == tab)
    }

    /// The chats sharing a tab with chat `id`, itself included, in order.
    pub(super) fn tab_chats(&self, id: usize) -> Vec<usize> {
        self.chat(id).map(|c| layout::members(&self.chats, c.tab).map(|c| c.id).collect()).unwrap_or_default()
    }

    /// After chats opened, closed or moved.
    pub(super) fn sync_tabs(&mut self) {
        layout::sync(&mut self.tabs, &mut self.chats);
    }

    /// Starts a chat and shows it, in a tab of its own or (`here`) in the
    /// tab on screen; its id.
    pub(super) fn new_chat(&mut self, here: bool, folder: Option<PathBuf>, cx: &mut Context<Self>) -> usize {
        let id = self.new_chat_behind(here, folder);
        self.open(id, cx);
        id
    }

    /// Starts a chat with its tab, as `new_chat`, but leaves the screen as
    /// it is: no focus, no tab switch (quest workers); its id.
    pub(super) fn new_chat_behind(&mut self, here: bool, folder: Option<PathBuf>) -> usize {
        let id = self.add_beside();
        if folder.is_some() && let Some(chat) = self.chat_mut(id) {
            chat.cwd = folder;
        }
        if here && let Some(tab) = self.chat(self.active).map(|c| c.tab) && let Some(chat) = self.chat_mut(id) {
            chat.tab = tab;
        }
        self.sync_tabs();
        id
    }

    /// Adds a chat in the same folder as the one on screen; its id.
    pub(super) fn add_beside(&mut self) -> usize {
        let cwd = self.chat(self.active).and_then(|c| c.cwd.clone());
        self.add_chat(|id| Chat { cwd, ..Chat::new(id) })
    }

    /// Adds the chat `make` builds around the next id; its id.
    fn add_chat(&mut self, make: impl FnOnce(usize) -> Chat) -> usize {
        let id = self.next_id;
        self.next_id += 1;
        self.chats.push(make(id));
        id
    }

    /// The tabs in the tab bar's order, the ones with a pinned chat first:
    /// each as the chat it shows.
    pub(super) fn tab_order(&self) -> Vec<usize> {
        let (pinned, rest): (Vec<&Tab>, Vec<&Tab>) =
            self.tabs.iter().partition(|t| layout::members(&self.chats, t.id).any(|c| c.pinned));
        pinned.into_iter().chain(rest).map(|t| t.active).collect()
    }

    /// Shows the tab `by` places along, wrapping round.
    pub(super) fn step_tab(&mut self, by: isize, cx: &mut Context<Self>) {
        self.step(self.tab_order(), by, cx);
    }

    /// Shows the chat `by` places along in this tab, wrapping round.
    pub(super) fn step_chat(&mut self, by: isize, cx: &mut Context<Self>) {
        self.step(self.tab_chats(self.active), by, cx);
    }

    /// The chats `id` started, open or not, in the order they were started.
    pub(super) fn children(&self, id: usize) -> Vec<usize> {
        self.chats.iter().filter(|c| c.parent == Some(id)).map(|c| c.id).collect()
    }

    /// What `step_related` goes through from `id`: its group's open chats (`related_group`).
    pub(super) fn related_group(&self, id: usize) -> Vec<usize> {
        related_group(&self.chats.iter().map(|c| (c.id, c.parent, c.open)).collect::<Vec<_>>(), id)
    }

    pub(super) fn step(&mut self, order: Vec<usize>, by: isize, cx: &mut Context<Self>) {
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
                    zenity.args(["--file-selection", "--directory", "--title=Folder to work in"]);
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

    /// Lists the agents' stored sessions for the history, off the UI thread.
    pub(super) fn load_stored(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            let mut stored = Vec::new();
            for agent in agent::Agent::ALL {
                match cx.background_executor().spawn(async move { agent::list_sessions(agent) }).await {
                    Ok(sessions) => stored.extend(sessions),
                    Err(e) => eprintln!("drawer: cannot list {}'s sessions: {e}", agent.name()),
                }
            }
            // ISO dates, so the newest sort last.
            stored.sort_by(|a, b| b.updated.cmp(&a.updated));
            this.update(cx, |d, cx| {
                d.stored = stored;
                d.refresh_finder();
                cx.notify();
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
        let id = self.add_chat(
            |id| {
                let mut chat = Chat::new(id);
                if !stored.title.is_empty() {
                    chat.title = stored.title.into();
                    chat.named = true;
                }
                chat.agent = stored.agent;
                chat.session = Some(stored.id);
                chat.load = true;
                chat.cwd = Some(stored.cwd);
                chat
            },
        );
        self.open(id, cx);
        id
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
    /// session, in the same tab: the original carries on untouched. The copy's id.
    pub(super) fn fork(&mut self, id: usize, cx: &mut Context<Self>) -> Option<usize> {
        let copy = self.chat(id)?.fork()?;
        let id = self.add_chat(|id| Chat { id, ..copy });
        self.open(id, cx);
        Some(id)
    }

    /// Shows a chat, its tab with it: in the pane it has there, else in
    /// place of the one last focused. One with no tab goes back to the tab
    /// it was in, if that is still there, else gets one.
    pub(super) fn open(&mut self, id: usize, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.open = true;
        chat.unread = false;
        self.sync_tabs();
        let Some(tab) = self.tab_of(id) else { return };
        if !tab.layout.chats().contains(&id) {
            tab.layout.replace(tab.active, id);
        }
        tab.active = id;
        let left = self.chat(self.active).map(|c| c.tab);
        if self.active != id && left != self.chat(id).map(|c| c.tab) {
            self.last = Some(self.active);
        }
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

    /// Closes every chat of chat `id`'s tab but the pinned ones.
    pub(super) fn close_tab(&mut self, id: usize, cx: &mut Context<Self>) {
        let mut closing = self.tab_chats(id);
        closing.retain(|&c| self.chat(c).is_some_and(|c| !c.pinned));
        // The one on screen last, so the others are not each shown on the way.
        closing.sort_by_key(|c| *c == self.active);
        for chat in closing {
            self.close(chat, cx);
        }
    }

    /// Closes a chat: its place in its tab goes, and the tab with its last
    /// one. The chat stays in history.
    pub(super) fn close(&mut self, id: usize, cx: &mut Context<Self>) {
        // An empty chat has nothing for the history: it goes, unless it is the
        // last tab, which would only come back as a new "Chat N+1". Closing
        // the last tab otherwise leaves a fresh chat in its place (after_removing).
        if self.chat(id).is_some_and(|c| c.messages.is_empty() && c.prompt.text.trim().is_empty() && !c.busy) {
            if self.chats.iter().filter(|c| c.open).count() <= 1 {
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
        let next = self.next_after(id);
        if let Some(chat) = self.chat_mut(id) {
            chat.open = false;
        }
        self.after_removing(id, next, cx);
    }

    /// Deletes a chat outright.
    pub(super) fn delete(&mut self, id: usize, cx: &mut Context<Self>) {
        let next = self.next_after(id);
        // Deleted from a page (the schedules page's Delete): the next chat shows under it, the page stays.
        let view = std::mem::replace(&mut self.view, View::Chat);
        self.chats.retain(|c| c.id != id);
        self.sessions.remove(&id);
        self.buffered.remove(&id);
        self.nvim.drop_buffer(&buffer(id));
        self.after_removing(id, next, cx);
        self.view = view;
    }

    /// The chat to show when chat `id` goes: the pane next to it, else the
    /// next chat of its tab, else the next tab's.
    fn next_after(&self, id: usize) -> Option<usize> {
        let beside = |order: Vec<usize>| {
            let at = order.iter().position(|c| *c == id)?;
            order.get(at + 1).or_else(|| order.get(at.checked_sub(1)?)).copied()
        };
        self.pane_after(id).or_else(|| beside(self.tab_chats(id))).or_else(|| beside(self.tab_order()))
    }

    /// When chat `id` closed or was deleted: `next` takes over the screen if
    /// it was there, or a new chat if none is open.
    fn after_removing(&mut self, id: usize, next: Option<usize>, cx: &mut Context<Self>) {
        self.sync_tabs();
        let was_renaming = self.renaming.as_ref().is_some_and(|(renaming, _)| *renaming == id);
        if self.active == id {
            match next {
                Some(next) => self.open(next, cx),
                None => {
                    self.new_chat(false, None, cx);
                }
            }
        } else if was_renaming {
            self.renaming = None;
            self.show_buffer(self.active);
        }
        cx.notify();
    }

    /// Puts chat `from`'s tab where chat `to`'s is, as when dropping it there.
    pub(super) fn move_tab(&mut self, from: usize, to: usize, cx: &mut Context<Self>) {
        let place = |id: usize| self.tabs.iter().position(|t| Some(t.id) == self.chat(id).map(|c| c.tab));
        let (Some(i), Some(j)) = (place(from), place(to)) else { return };
        let tab = self.tabs.remove(i);
        self.tabs.insert(j, tab);
        cx.notify();
    }

    /// Moves chat `id` to chat `to`'s place, in its tab if that is another;
    /// without `to`, to a tab of its own.
    pub(super) fn move_chat(&mut self, id: usize, to: Option<usize>, cx: &mut Context<Self>) {
        let tab = to.and_then(|to| self.chat(to)).map_or(0, |c| c.tab);
        let same = self.chat(id).is_some_and(|c| c.tab == tab);
        let place = |chats: &[Chat], id| chats.iter().position(|c| c.id == id);
        let Some(i) = place(&self.chats, id) else { return };
        // Within a tab, the place it was dropped on; in another, the end.
        let j = to.filter(|_| same).and_then(|to| place(&self.chats, to)).unwrap_or(self.chats.len() - 1);
        let mut chat = self.chats.remove(i);
        (chat.tab, chat.open) = (tab, true);
        self.chats.insert(j, chat);
        self.sync_tabs();
        // The screen goes along with the chat on it.
        if id == self.active {
            self.open(id, cx);
        }
        cx.notify();
    }

    /// Whether chat `id`'s tab shows as one of several chats: it has them,
    /// or the user named it.
    pub(super) fn grouped(&self, id: usize) -> bool {
        self.tab_chats(id).len() > 1 || self.tab_name(id).is_some()
    }

    fn tab_name(&self, id: usize) -> Option<&str> {
        let tab = self.chat(id)?.tab;
        self.tabs.iter().find(|t| t.id == tab)?.name.as_deref()
    }

    /// What chat `id`'s tab goes by: its name, or its first chat's title.
    pub(super) fn tab_title(&self, id: usize) -> SharedString {
        if let Some(name) = self.tab_name(id) {
            return name.to_string().into();
        }
        self.tab_chats(id).first().and_then(|&c| self.chat(c)).map(|c| c.title.clone()).unwrap_or_default()
    }

    /// Whether chat `id` still has the "Chat N" it was made with.
    fn untitled(&self, id: usize) -> bool {
        self.chat(id).is_some_and(|c| !c.named && c.messages.is_empty())
    }

    /// The new chat whose title is being asked for, in a card (title_card).
    pub(super) fn asking_title(&self) -> Option<(usize, &Prompt)> {
        let (id, prompt) = self.renaming.as_ref()?;
        (self.tagging.is_none() && !self.naming_tab && self.field.is_none() && self.untitled(*id)).then_some((*id, prompt))
    }

    /// Edits chat `id`'s title in place; its tab's name instead (`tab`),
    /// where the tab shows as one of several chats.
    pub(super) fn start_rename(&mut self, id: usize, tab: bool, cx: &mut Context<Self>) {
        let Some(title) = self.chat(id).map(|c| c.title.to_string()) else { return };
        self.naming_tab = tab && self.grouped(id);
        // A new chat's "Chat N" is only a stand-in, not a title to edit.
        let title = if self.naming_tab {
            self.tab_title(id).to_string()
        } else if self.untitled(id) {
            String::new()
        } else {
            title
        };
        self.nvim.open(RENAME, Some(&title), Editing::field(self.vim(id)));
        let prompt = Prompt { cursor: title.len(), text: title, ..Prompt::default() };
        self.renaming = Some((id, prompt));
        self.tagging = None;
        self.field = None;
        cx.notify();
    }

    /// Edits message `message`'s tags, comma-separated, in a field under it.
    pub(super) fn start_tag(&mut self, id: usize, message: usize, cx: &mut Context<Self>) {
        let Some(mut text) = self.chat(id).map(|c| c.tags_of(message).join(", ")) else { return };
        // Ready for one more.
        if !text.is_empty() {
            text.push_str(", ");
        }
        self.nvim.open(RENAME, Some(&text), Editing::field(self.vim(id)));
        self.renaming = Some((id, Prompt { cursor: text.len(), text, ..Prompt::default() }));
        self.tagging = Some(message);
        self.naming_tab = false;
        self.field = None;
        cx.notify();
    }

    /// Ends a rename, keeping `title` if given and not blank.
    pub(super) fn finish_rename(&mut self, title: Option<String>) {
        let Some((id, _)) = self.renaming.take() else { return };
        // A folder's name or a schedule's time is not the chat's title.
        if let Some(title) = title.filter(|_| self.field.take().is_none()) {
            self.retitle(id, &title, self.naming_tab);
        }
        self.inserting = true;
        self.show_buffer(self.active);
    }

    /// Renames a chat, whitespace collapsed; false for a blank title, which
    /// is ignored. Or its tab (`tab`), where a blank name takes the name away.
    pub(super) fn retitle(&mut self, id: usize, title: &str, tab: bool) -> bool {
        let title = title.split_whitespace().collect::<Vec<_>>().join(" ");
        if tab {
            if let Some(tab) = self.tab_of(id) {
                tab.name = Some(title).filter(|t| !t.is_empty());
            }
            return true;
        }
        match self.chat_mut(id) {
            Some(chat) if !title.is_empty() => {
                chat.rename(title);
                true
            }
            _ => false,
        }
    }

}

/// The group `id` is in, from each chat's (id, parent, open): the lead (its parent, if that still
/// exists, else `id` itself), then the lead's children by id, the order they were started; only
/// the open ones, and `id`.
pub(super) fn related_group(chats: &[(usize, Option<usize>, bool)], id: usize) -> Vec<usize> {
    let exists = |p: usize| chats.iter().any(|c| c.0 == p);
    let lead = chats.iter().find(|c| c.0 == id).and_then(|c| c.1).filter(|&p| exists(p)).unwrap_or(id);
    let mut children: Vec<usize> = chats.iter().filter(|c| c.1 == Some(lead)).map(|c| c.0).collect();
    children.sort_unstable();
    std::iter::once(lead).chain(children).filter(|&c| c == id || chats.iter().any(|x| x.0 == c && x.2)).collect()
}

#[cfg(test)]
mod related_tests {
    #[test]
    fn a_group_is_its_lead_then_the_open_chats_it_started() {
        // 1 leads 3, 5 (closed) and 7; 7 leads 9; 2 is alone.
        let chats = [(1, None, true), (2, None, true), (3, Some(1), true), (5, Some(1), false), (7, Some(1), true), (9, Some(7), true)];
        let group = |id| super::related_group(&chats, id);
        assert_eq!(group(1), [1, 3, 7]);
        assert_eq!(group(3), [1, 3, 7]);
        assert_eq!(group(5), [1, 3, 5, 7]);
        assert_eq!(group(9), [7, 9]);
        assert_eq!(group(2), [2]);
        // A parent deleted since: the chat leads its own group.
        assert_eq!(super::related_group(&[(4, Some(99), true)], 4), [4]);
    }
}
