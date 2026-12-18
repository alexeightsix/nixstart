//! The chat list in the side tab bar ("organize my chats in folders"; "chat
//! history should be in left sidebar not its own pane"): the open tabs, the
//! folders with their chats open or not, the scheduled chats, then the
//! history, closed chats and the agents' sessions from a terminal.

use std::collections::HashSet;

use gpui::{AnyElement, Context, div, prelude::*, rgb};

use super::*;

/// shortcut: the history lists this many closed chats, newest first; page it if more are wanted.
const HISTORY_ROWS: usize = 150;

impl Drawer {
    /// The folders there are, by name: those some chat is in.
    pub(super) fn folders(&self) -> Vec<String> {
        let mut names: Vec<String> = self.chats.iter().filter_map(|c| c.in_folder.clone()).collect();
        names.sort_by_key(|n| n.to_lowercase());
        names.dedup();
        names
    }

    /// Puts chat `id` (with `tab`, every chat of its tab) in `folder`, or out of any.
    pub(super) fn file_chat(&mut self, id: usize, folder: Option<String>, tab: bool, cx: &mut Context<Self>) {
        let folder = folder.map(|f| f.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|f| !f.is_empty());
        for id in if tab { self.tab_chats(id) } else { vec![id] } {
            if let Some(chat) = self.chat_mut(id) {
                chat.in_folder = folder.clone();
            }
        }
        cx.notify();
    }

    /// Renames, empties (`to` blank) or folds a folder.
    pub(super) fn edit_folder(&mut self, folder: &str, to: Option<String>, folded: Option<bool>, cx: &mut Context<Self>) -> Result<(), String> {
        if !self.folders().iter().any(|f| f == folder) {
            return Err(format!("no folder {folder:?}; there are {:?}", self.folders()));
        }
        let mut name = folder.to_string();
        if let Some(to) = to {
            let to = to.split_whitespace().collect::<Vec<_>>().join(" ");
            for chat in self.chats.iter_mut().filter(|c| c.in_folder.as_deref() == Some(folder)) {
                chat.in_folder = Some(to.clone()).filter(|t| !t.is_empty());
            }
            self.folded_folders.retain(|f| f != folder);
            name = to;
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
        // The list it is in shows.
        if self.tab_side.vertical() {
            self.tabs_collapsed = false;
        } else {
            self.history_open = true;
        }
        self.folded_folders.retain(|f| *f != folder);
        self.open_field(Field::Folder(folder.clone()), folder, cx);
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

    pub(super) fn toggle_history(&mut self, cx: &mut Context<Self>) {
        self.history_open = !self.history_open;
        if self.history_open {
            self.load_stored(cx);
            self.tabs_collapsed = false;
            self.view = View::Chat;
        }
        cx.notify();
    }

    /// The rows of the chat list: the folders; then the projects, the open
    /// tabs (with `tabs`) by the folder they work in, and their closed
    /// chats while the history is shown; the scheduled chats; the history.
    pub(super) fn chat_list(&self, tabs: bool, cx: &Context<Self>) -> Vec<AnyElement> {
        let order = self.tab_order();
        // A tab goes where its first chat does.
        let first = |tab: usize| self.tab_chats(tab).first().and_then(|&c| self.chat(c));
        let tab_row = |id: usize| self.tab_entry(id, true, true, cx).map(|t| t.style(ui::TabStyle::Row).into_any_element());
        let mut rows: Vec<AnyElement> = Vec::new();
        let mut closed: Vec<&Chat> = self.chats.iter().filter(|c| !c.open).collect();
        closed.sort_by_key(|c| (!c.pinned, std::cmp::Reverse(c.updated)));
        for (i, folder) in self.folders().into_iter().enumerate() {
            let inside = |c: &Chat| c.in_folder.as_deref() == Some(folder.as_str());
            let open: Vec<usize> = order.iter().copied().filter(|&t| tabs && first(t).is_some_and(inside)).collect();
            let shut: Vec<&Chat> = closed.iter().copied().filter(|c| inside(c)).collect();
            let folded = self.folded_folders.contains(&folder);
            rows.push(self.folder_row(i, &folder, open.len() + shut.len(), folded, cx));
            if !folded {
                let children = open.into_iter().filter_map(tab_row).chain(shut.into_iter().map(|c| self.closed_row(c, cx)));
                rows.push(div().pl_3().flex().flex_col().gap_0p5().children(children).into_any_element());
            }
        }
        // Projects, as Codex and T3 Code group threads: by working folder, in tab order.
        let loose = |c: &Chat| c.in_folder.is_none() && c.schedule.is_none();
        let open: Vec<usize> = order.iter().copied().filter(|&t| tabs && first(t).is_some_and(loose)).collect();
        let shut: Vec<&Chat> = if self.history_open { closed.iter().copied().filter(|c| loose(c)).take(HISTORY_ROWS).collect() } else { Vec::new() };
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
                let children = open.into_iter().filter_map(tab_row).chain(shut.into_iter().map(|c| self.closed_row(c, cx)));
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
        let toggle = cx.listener(|d, _, _, cx| d.dispatch(Action::ToggleHistory, cx));
        rows.push(section("History", Some(self.history_open)).cursor_pointer().on_click(toggle).into_any_element());
        if !self.history_open {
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

    /// A folder's row: fold it with a click, drop tabs on it to put them in.
    fn folder_row(&self, at: usize, folder: &str, count: usize, folded: bool, cx: &Context<Self>) -> AnyElement {
        let name = match (&self.field, &self.renaming) {
            (Some(Field::Folder(editing)), Some((_, prompt))) if editing == folder => text_field(prompt).into_any_element(),
            _ => folder.to_string().into_any_element(),
        };
        let this = cx.weak_entity();
        let (fold, drop_into, menu) = (folder.to_string(), folder.to_string(), this.clone());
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
            .into_any_element()
    }

    /// A project's row: its folder's name, the full path on hover; a click
    /// folds it, + starts a chat working there.
    fn project_row(&self, at: usize, path: &std::path::Path, count: usize, folded: bool, cx: &Context<Self>) -> AnyElement {
        let home = std::env::var_os("HOME").is_some_and(|h| *path == *h);
        let name = if home { "Home".to_string() } else { path.file_name().map_or_else(|| tilde(path), |n| n.to_string_lossy().into_owned()) };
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
                    .size(px(22.))
                    .invisible()
                    .group_hover("project", |s| s.visible())
                    .on_click(cx.listener(move |d, _, _, cx| {
                        cx.stop_propagation();
                        d.dispatch(Action::NewChat { here: false, folder: Some(new.clone()), background: false }, cx);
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
