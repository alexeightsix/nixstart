//! The chat list in the side tab bar ("organize my chats in folders"): the
//! open tabs by folder and project, and the scheduled chats; and the history
//! page ("it should just be its own page", "grouped by project … not flat"):
//! the closed chats by the same folders and projects, and the agents'
//! sessions from a terminal.

use std::collections::HashSet;

use gpui::{AnyElement, Context, div, prelude::*, rgb};

use super::*;

/// shortcut: the history lists this many closed chats, newest first; page it if more are wanted.
const HISTORY_ROWS: usize = 150;

impl Drawer {
    /// Puts chat `id` (with `tab`, every chat of its tab) in folder path `folder`, or out of any.
    pub(super) fn file_chat(&mut self, id: usize, folder: Option<String>, tab: bool, cx: &mut Context<Self>) {
        let folder = folder.map(|f| folders::normalize(&f)).filter(|f| !f.is_empty());
        for id in if tab { self.tab_chats(id) } else { vec![id] } {
            if let Some(chat) = self.chat_mut(id) {
                chat.in_folder = folder.clone();
            }
        }
        cx.notify();
    }

    /// Moves folder path `folder` to path `to`, its sub-folders and their
    /// folds with it (blank removes it: what was in it goes up one level), or folds it.
    pub(super) fn edit_folder(&mut self, folder: &str, to: Option<String>, folded: Option<bool>, cx: &mut Context<Self>) -> Result<(), String> {
        if !self.folders().iter().any(|f| f == folder) {
            return Err(format!("no folder {folder:?}; there are {:?}", self.folders()));
        }
        let mut name = folder.to_string();
        if let Some(to) = to {
            let to = folders::normalize(&to);
            if to != folder && folders::within(&to, folder) {
                return Err(format!("folder {folder:?} cannot go inside itself, at {to:?}"));
            }
            for chat in &mut self.chats {
                if let Some(path) = chat.in_folder.take() {
                    chat.in_folder = folders::moved(&path, folder, &to);
                }
            }
            // A removed folder's fold goes with it. Project paths start with "/": never under a folder.
            let kept = self.folded_folders.iter().filter(|f| !(to.is_empty() && *f == folder));
            self.folded_folders = kept.filter_map(|f| folders::moved(f, folder, &to)).collect();
            self.folded_folders.sort();
            self.folded_folders.dedup();
            name = folders::moved(folder, folder, &to).unwrap_or_default();
        }
        match folded {
            Some(true) if !name.is_empty() && !self.folded_folders.contains(&name) => self.folded_folders.push(name),
            Some(false) => self.folded_folders.retain(|f| *f != name),
            _ => {}
        }
        cx.notify();
        Ok(())
    }

    /// Edits a folder's name in place, in the chat list.
    pub(super) fn start_rename_folder(&mut self, folder: String, cx: &mut Context<Self>) -> Result<(), String> {
        if !self.folders().contains(&folder) {
            return Err(format!("no folder {folder:?}"));
        }
        // The list it is in shows, and it in the list. Only its own name is edited.
        self.reveal_folder(&folder, cx);
        let name = folders::name(&folder).to_string();
        self.open_field(Field::Folder(folder), name, cx);
        Ok(())
    }

    /// Opens the one-line field on `text`, for `field`.
    pub(super) fn open_field(&mut self, field: Field, text: String, cx: &mut Context<Self>) {
        self.nvim.open(RENAME, Some(&text), Editing::field(self.vim(self.active)));
        self.renaming = Some((self.active, Prompt { cursor: text.len(), text, ..Prompt::default() }));
        self.tagging = None;
        self.naming_tab = false;
        self.field = Some(field);
        cx.notify();
    }

    /// Shows or leaves the history page.
    pub(super) fn toggle_history(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::History { View::Chat } else { View::History };
        if self.view == View::History {
            self.load_stored(cx);
        }
        cx.notify();
    }

    /// The history page: the closed chats grouped as the chat list groups
    /// the open ones (folders, then projects), and the terminal's sessions.
    pub(super) fn history_page(&self, cx: &Context<Self>) -> AnyElement {
        let closed = self.chats.iter().filter(|c| !c.open).count();
        let head = div()
            .flex()
            .flex_col()
            .gap_1()
            .child(div().text_lg().text_color(rgb(TEXT)).child("History"))
            .child(div().text_xs().text_color(rgb(MUTED)).child(count(closed, "closed chat")));
        let scroll = self.list_scroll("history");
        let list = div()
            .id("history")
            .size_full()
            .px_5()
            .py_4()
            .flex()
            .flex_col()
            .gap_0p5()
            .overflow_y_scroll()
            .track_scroll(&scroll)
            .child(div().pb_3().child(head))
            .children(self.chat_list(false, true, cx));
        let bar = ui::scrollbar("bar-history", &scroll, Self::on(cx, |_, cx| cx.notify()));
        div().relative().flex_1().min_h_0().child(list).children(bar).into_any_element()
    }

    /// The rows of the chat list: the folders; then the projects, the open
    /// tabs (with `tabs`) by the folder they work in, and their closed
    /// chats (with `history`); the scheduled chats; with `history`, the
    /// terminal's sessions.
    pub(super) fn chat_list(&self, tabs: bool, history: bool, cx: &Context<Self>) -> Vec<AnyElement> {
        let order = self.tab_order();
        // A chat an agent started goes under that one (`section_rows`), not in its own place.
        let listed = |c: &Chat| if c.open { tabs } else { history };
        let nested = |c: &Chat| nested(c, c.parent.and_then(|p| self.chat(p)), &listed, self.tab_chats(c.id).first() == Some(&c.id));
        // A tab goes where its first chat does.
        let first = |tab: usize| self.tab_chats(tab).first().and_then(|&c| self.chat(c)).filter(|c| !nested(c));
        let tab_row = |id: usize| self.tab_entry(id, true, true, cx).map(|t| t.style(ui::TabStyle::Row).into_any_element());
        let mut rows: Vec<AnyElement> = Vec::new();
        let mut closed: Vec<&Chat> = self.chats.iter().filter(|c| !c.open && !nested(c)).collect();
        closed.sort_by_key(|c| (!c.pinned, std::cmp::Reverse(c.updated)));
        // The folder tree: each folder under its parent, its own chats before its sub-folders.
        for (i, folder) in self.folders().into_iter().enumerate() {
            if self.folded_folders.iter().any(|f| *f != folder && folders::within(&folder, f)) {
                continue; // in a folded one
            }
            let inside = |c: &Chat| c.in_folder.as_deref() == Some(folder.as_str());
            let under = |c: &Chat| c.in_folder.as_deref().is_some_and(|f| folders::within(f, &folder));
            let open: Vec<usize> = order.iter().copied().filter(|&t| tabs && first(t).is_some_and(inside)).collect();
            // Closed ones only with the history, as projects have them.
            let shut: Vec<&Chat> = closed.iter().copied().filter(|c| history && inside(c)).collect();
            let count = order.iter().filter(|&&t| tabs && first(t).is_some_and(under)).count() + closed.iter().filter(|c| history && under(c)).count();
            if count == 0 && !history {
                continue;
            }
            let folded = self.folded_folders.contains(&folder);
            let indent = px(12. * folders::depth(&folder) as f32);
            rows.push(div().pl(indent).child(self.folder_row(i, &folder, count, folded, cx)).into_any_element());
            if !folded {
                let children = self.section_rows(open, shut, &nested, cx);
                rows.push(div().pl(indent + px(12.)).flex().flex_col().gap_0p5().children(children).into_any_element());
            }
        }
        // Projects, as Codex and T3 Code group threads: by working folder, in tab order.
        let loose = |c: &Chat| c.in_folder.is_none() && c.schedule.is_none();
        let open: Vec<usize> = order.iter().copied().filter(|&t| tabs && first(t).is_some_and(loose)).collect();
        let shut: Vec<&Chat> = if history { closed.iter().copied().filter(|c| loose(c)).take(HISTORY_ROWS).collect() } else { Vec::new() };
        let mut projects: Vec<PathBuf> = Vec::new();
        for path in open.iter().filter_map(|&t| first(t)).chain(shut.iter().copied()).map(|c| self.folder(c)) {
            if !projects.contains(&path) {
                projects.push(path);
            }
        }
        for (i, path) in projects.iter().enumerate() {
            let inside = |c: &Chat| self.folder(c) == *path;
            let open: Vec<usize> = open.iter().copied().filter(|&t| first(t).is_some_and(inside)).collect();
            let shut: Vec<&Chat> = shut.iter().copied().filter(|c| inside(c)).collect();
            let folded = self.folded_folders.contains(&path.display().to_string());
            rows.push(self.project_row(i, path, open.len() + shut.len(), folded, cx));
            if !folded {
                let children = self.section_rows(open, shut, &nested, cx);
                rows.push(div().pl_3().flex().flex_col().gap_0p5().children(children).into_any_element());
            }
        }
        let scheduled: Vec<AnyElement> = order
            .iter()
            .copied()
            .filter(|&t| tabs && first(t).is_some_and(|c| c.in_folder.is_none() && c.schedule.is_some()))
            .filter_map(tab_row)
            .chain(closed.iter().filter(|c| c.in_folder.is_none() && c.schedule.is_some()).map(|c| self.closed_row(c, cx)))
            .collect();
        if !scheduled.is_empty() {
            rows.push(section("Scheduled", None).into_any_element());
            rows.extend(scheduled);
        }
        if !history {
            return rows;
        }
        if shut.is_empty() {
            rows.push(div().px_2().py_1().text_xs().text_color(rgb(MUTED)).child("No closed chats.").into_any_element());
        }
        // Sessions from a terminal's Claude Code or Codex, not yet chats here.
        let known: HashSet<&str> = self.chats.iter().filter_map(|c| c.session.as_deref()).collect();
        let stored: Vec<AnyElement> = self
            .stored
            .iter()
            .filter(|s| !known.contains(s.id.as_str()))
            .enumerate()
            .map(|(i, s)| {
                let title = if s.title.is_empty() { "Untitled".to_string() } else { s.title.clone() };
                let popup = format!("{title}  ·  {} in {}, {}", s.agent.name(), tilde(&s.cwd), s.updated.get(..10).unwrap_or(""));
                ui::Tab::new(("stored", i), title, false)
                    .style(ui::TabStyle::Row)
                    .dim(true)
                    .status("󰆍", MUTED, false)
                    .on_select(Self::act(cx, Action::Import { session: s.id.clone() }))
                    .on_hover(self.hover_popup(popup, cx))
                    .into_any_element()
            })
            .collect();
        if !stored.is_empty() {
            rows.push(section("From a terminal", None).into_any_element());
            rows.extend(stored);
        }
        rows
    }

    /// A section's rows: each open tab (by the chat it shows) and closed chat, each followed by
    /// the chats it started that sit under it (`nested`), behind a line that folds them.
    fn section_rows(&self, open: Vec<usize>, shut: Vec<&Chat>, nested: &impl Fn(&Chat) -> bool, cx: &Context<Self>) -> Vec<AnyElement> {
        let mut rows = Vec::new();
        let leads = open.into_iter().map(|t| (t, self.tab_chats(t))).chain(shut.into_iter().map(|c| (c.id, vec![c.id])));
        for (id, chats) in leads {
            let Some(row) = self.chat(id).filter(|c| !c.open).map(|c| self.closed_row(c, cx)).or_else(|| self.tab_entry(id, true, true, cx).map(|t| t.style(ui::TabStyle::Row).into_any_element())) else {
                continue;
            };
            rows.push(row);
            let kids: Vec<&Chat> = self.chats.iter().filter(|c| c.parent.is_some_and(|p| chats.contains(&p)) && !chats.contains(&c.id) && nested(c)).collect();
            if kids.is_empty() {
                continue;
            }
            // shortcut: kept with the folders' fold marks, as `#<id>`; a folder named so would share it.
            let key = format!("#{id}");
            let folded = self.folded_folders.contains(&key);
            let fold = Self::act(cx, Action::FoldRelated { chat: id, folded: !folded });
            rows.push(
                div()
                    .id(("related", id))
                    .flex()
                    .items_center()
                    .gap_1()
                    .pl_4()
                    .text_xs()
                    .text_color(rgb(MUTED))
                    .cursor_pointer()
                    .hover(|s| s.text_color(rgb(TEXT)))
                    .child(div().font_family(MONO).child(if folded { "󰅂" } else { "󰅀" }))
                    .child(count(kids.len(), "related chat"))
                    .on_click(move |_, window, cx| fold(window, cx))
                    .into_any_element(),
            );
            if !folded {
                let (open, shut): (Vec<&Chat>, Vec<&Chat>) = kids.into_iter().partition(|c| c.open);
                let children = self.section_rows(open.into_iter().map(|c| c.id).collect(), shut, nested, cx);
                rows.push(div().pl_3().flex().flex_col().gap_0p5().children(children).into_any_element());
            }
        }
        rows
    }

    /// A folder's row: fold it with a click, drop tabs on it to put them in.
    fn folder_row(&self, at: usize, folder: &str, count: usize, folded: bool, cx: &Context<Self>) -> AnyElement {
        let name = match (&self.field, &self.renaming) {
            (Some(Field::Folder(editing)), Some((_, prompt))) if editing == folder => text_field(prompt).into_any_element(),
            _ => folders::name(folder).to_string().into_any_element(),
        };
        let this = cx.weak_entity();
        let (fold, drop_into, menu) = (folder.to_string(), folder.to_string(), this.clone());
        let (nest_into, nest) = (folder.to_string(), this.clone());
        div()
            .id(("folder", at))
            .flex()
            .items_center()
            .gap_2()
            .h(px(28.))
            .pl_2()
            .pr_1()
            .rounded_lg()
            .text_xs()
            .text_color(rgb(SUBTLE))
            .cursor_pointer()
            .hover(|s| s.text_color(rgb(TEXT)).bg(white(0x0a)))
            .child(div().flex_none().font_family(MONO).text_color(rgb(GOLD)).child(if folded { "󰉋" } else { "󰝰" }))
            .child(div().flex_1().min_w_0().truncate().child(name))
            .child(div().flex_none().font_family(MONO).text_color(rgb(MUTED)).child(count.to_string()))
            .on_click(cx.listener(move |d, _, _, cx| {
                let folded = d.folded_folders.contains(&fold);
                d.dispatch(Action::Folder { folder: fold.clone(), to: None, folded: Some(!folded) }, cx);
            }))
            .on_mouse_down(gpui::MouseButton::Right, move |e, _, cx| {
                let at_point = e.position;
                menu.update(cx, |d, cx| {
                    d.context = Some((at_point, MenuFor::Folder(at)));
                    cx.notify();
                })
                .ok();
            })
            .drag_over::<ui::DraggedTab>(|s, _, _, _| s.bg(iris(0x33)))
            .on_drop(move |dragged: &ui::DraggedTab, _, cx| {
                let action = Action::FileChat { chat: Some(dragged.key), folder: Some(drop_into.clone()), tab: dragged.whole };
                this.update(cx, |d, cx| d.dispatch(action, cx)).ok();
            })
            // A folder dragged onto another goes in it, its sub-folders with it.
            .on_drag(folders::DraggedFolder(folder.to_string()), |dragged, _, _, cx| cx.new(|_| dragged.clone()))
            .drag_over::<folders::DraggedFolder>(|s, _, _, _| s.bg(iris(0x33)))
            .on_drop(move |dragged: &folders::DraggedFolder, _, cx| {
                let to = format!("{nest_into}/{}", folders::name(&dragged.0));
                let action = Action::Folder { folder: dragged.0.clone(), to: Some(to), folded: None };
                nest.update(cx, |d, cx| d.dispatch(action, cx)).ok();
            })
            .into_any_element()
    }

    /// A project's row: its folder's name, the full path on hover; a click
    /// folds it, + starts a chat working there.
    fn project_row(&self, at: usize, path: &std::path::Path, count: usize, folded: bool, cx: &Context<Self>) -> AnyElement {
        let name = folders::project_name(path);
        let (fold, new) = (path.to_path_buf(), path.to_path_buf());
        div()
            .id(("project", at))
            .group("project")
            .flex()
            .items_center()
            .gap_2()
            .h(px(28.))
            .pl_2()
            .pr_1()
            .rounded_lg()
            .text_xs()
            .text_color(rgb(SUBTLE))
            .cursor_pointer()
            .hover(|s| s.text_color(rgb(TEXT)).bg(white(0x0a)))
            .child(div().flex_none().font_family(MONO).text_color(rgb(IRIS)).child(if folded { "󰉋" } else { "󰝰" }))
            .child(div().flex_1().min_w_0().truncate().child(name))
            .child(div().flex_none().font_family(MONO).text_color(rgb(MUTED)).child(count.to_string()))
            .child(
                ui::icon_button(("project-new", at), "󰐕")
                    .tip("New chat here")
                    .size(px(22.))
                    .invisible()
                    .group_hover("project", |s| s.visible())
                    .on_click(cx.listener(move |d, _, _, cx| {
                        cx.stop_propagation();
                        d.dispatch(Action::NewChat { here: false, folder: Some(new.clone()), background: false, parent: None }, cx);
                    })),
            )
            .on_hover({
                let popup = self.hover_popup(format!("{}  ·  a new chat here with +", tilde(path)), cx);
                move |hovered: &bool, window: &mut Window, cx: &mut App| popup(*hovered, window, cx)
            })
            .on_click(cx.listener(move |d, _, _, cx| d.dispatch(Action::Project { folder: fold.clone(), folded: !folded }, cx)))
            // A chat dropped here leaves its folder, so it shows under its project.
            .drag_over::<ui::DraggedTab>(|s, _, _, _| s.bg(iris(0x33)))
            .on_drop(cx.listener(|d, dragged: &ui::DraggedTab, _, cx| {
                d.dispatch(Action::FileChat { chat: Some(dragged.key), folder: None, tab: dragged.whole }, cx);
            }))
            // A sub-folder dropped here goes to the top level.
            .drag_over::<folders::DraggedFolder>(|s, _, _, _| s.bg(iris(0x33)))
            .on_drop(cx.listener(|d, dragged: &folders::DraggedFolder, _, cx| {
                let to = folders::name(&dragged.0).to_string();
                d.dispatch(Action::Folder { folder: dragged.0.clone(), to: Some(to), folded: None }, cx);
            }))
            .into_any_element()
    }

    /// A chat not open: a quieter row that opens it, its menu on a right click.
    fn closed_row(&self, chat: &Chat, cx: &Context<Self>) -> AnyElement {
        let id = chat.id;
        let this = cx.weak_entity();
        let (glyph, color) = schedule_mark(chat).unwrap_or(("󰄰", MUTED));
        let popup = format!("{}  ·  chat {id}, {} · {}", chat.title, count(chat.user_messages(), "message"), ago(chat.updated));
        ui::Tab::new(("closed", id), self.title(chat), false)
            .style(ui::TabStyle::Row)
            .dim(true)
            .status(glyph, color, false)
            .pinned(chat.pinned)
            .on_select(Self::act(cx, Action::Open { chat: id }))
            .on_rename(Self::act(cx, Action::StartRename { chat: Some(id), tab: false }))
            .on_pin(Self::act(cx, Action::Pin { chat: Some(id), pinned: !chat.pinned, tab: false }))
            .on_hover(self.hover_popup(popup, cx))
            .on_menu(Self::on_value(&this, move |d, at, cx| {
                d.context = Some((at, MenuFor::Tab(id)));
                cx.notify();
            }))
            // Dragged onto a folder, or a chat in one, it goes in; a chat dropped on it joins its folder.
            .draggable(
                ui::DraggedTab { key: id, whole: false, title: chat.title.clone() },
                Self::on_value(&this, move |d, dragged: ui::DraggedTab, cx| {
                    let folder = d.chat(id).and_then(|c| c.in_folder.clone());
                    d.dispatch(Action::FileChat { chat: Some(dragged.key), folder, tab: dragged.whole }, cx);
                }),
            )
            .into_any_element()
    }

    /// Shows `popup` by the pointer while it is over a row (`tab_popup`).
    pub(super) fn hover_popup(&self, popup: String, cx: &Context<Self>) -> impl Fn(bool, &mut Window, &mut App) + 'static {
        let this = cx.weak_entity();
        move |hovered, window, cx| {
            let at = window.mouse_position();
            this.update(cx, |d, cx| {
                if hovered {
                    d.hovered_tab = Some((popup.clone(), at));
                } else if d.hovered_tab.as_ref().is_some_and(|(t, _)| *t == popup) {
                    d.hovered_tab = None;
                }
                cx.notify();
            })
            .ok();
        }
    }
}

/// Whether `chat` is listed under `parent`, the chat that started it, rather than in its own place
/// in the chat list: both are listed (`listed`: open, or closed with the history shown) in the
/// same chat-list folder (the user's filing wins over the link), the parent the older; an open
/// chat only as the first of its tab (`heads_tab`), a tab being one row. Its project (working
/// folder) does not matter: a worker sits under its lead wherever it works.
pub(super) fn nested(chat: &Chat, parent: Option<&Chat>, listed: &impl Fn(&Chat) -> bool, heads_tab: bool) -> bool {
    parent.is_some_and(|p| p.id < chat.id && p.in_folder == chat.in_folder && listed(p) && listed(chat)) && (heads_tab || !chat.open)
}

/// A scheduled chat's mark: a clock, or paused.
pub(super) fn schedule_mark(chat: &Chat) -> Option<(&'static str, u32)> {
    chat.schedule.as_ref().map(|s| if s.paused { ("󰏤", MUTED) } else { ("󰥔", IRIS) })
}

/// A heading in the chat list; with `open`, a fold mark for one that folds.
fn section(title: &'static str, open: Option<bool>) -> gpui::Stateful<gpui::Div> {
    div()
        .id(title)
        .flex()
        .items_center()
        .gap_1()
        .pt_3()
        .pb_1()
        .pl_2()
        .text_xs()
        .text_color(rgb(MUTED))
        .children(open.map(|open| div().font_family(MONO).child(if open { "󰅀" } else { "󰅂" })))
        .child(title)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_chat_sits_under_its_parent_in_the_same_folder_only() {
        let chat = |id, parent, open, folder: Option<&str>| Chat { parent, open, in_folder: folder.map(String::from), ..Chat::new(id) };
        let lead = chat(1, None, true, None);
        let all = |_: &Chat| true;
        // A worker, open or closed, goes under its lead.
        assert!(nested(&chat(2, Some(1), true, None), Some(&lead), &all, true));
        assert!(nested(&chat(2, Some(1), false, None), Some(&lead), &all, false));
        // Not without a parent, nor one deleted, nor filed elsewhere by the user.
        assert!(!nested(&lead, None, &all, true));
        assert!(!nested(&chat(2, Some(9), true, None), None, &all, true));
        assert!(!nested(&chat(2, Some(1), true, Some("Mine")), Some(&lead), &all, true));
        // Not while its lead is not listed (closed, the history shut), nor the second chat of a tab.
        let open_only = |c: &Chat| c.open;
        assert!(!nested(&chat(3, Some(2), true, None), Some(&chat(2, None, false, None)), &open_only, true));
        assert!(!nested(&chat(2, Some(1), true, None), Some(&lead), &all, false));
        // A parent is older: no loops.
        assert!(!nested(&chat(1, Some(2), true, None), Some(&chat(2, None, true, None)), &all, true));
    }
}
