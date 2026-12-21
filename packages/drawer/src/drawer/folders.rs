//! Folders of the chat list nest ("we can also make SUB folders"): a
//! folder is a path of names joined by "/" in `Chat::in_folder`
//! ("Work/Clients/Acme"), so a name holds no "/" and an old flat name is a
//! top-level folder as it was. A folder exists while a chat is in it or in
//! a folder under it. Also the breadcrumb at the top of the chat on screen.

use gpui::{AnyElement, Context, Render, SharedString, Window, div, prelude::*, rgb};
use serde_json::{Value, json};

use super::*;

/// A folder path as stored: each name's whitespace collapsed, empty names dropped.
pub(super) fn normalize(path: &str) -> String {
    path.split('/').map(|n| n.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|n| !n.is_empty()).collect::<Vec<_>>().join("/")
}

/// The folder `path` is in; none at the top.
pub(super) fn parent(path: &str) -> Option<&str> {
    path.rsplit_once('/').map(|(p, _)| p)
}

/// The last name of `path`, as its row shows it.
pub(super) fn name(path: &str) -> &str {
    path.rsplit_once('/').map_or(path, |(_, n)| n)
}

/// How deep `path` nests: 0 at the top.
pub(super) fn depth(path: &str) -> usize {
    path.matches('/').count()
}

/// `path` is `folder` or a folder under it (by whole names: "Quest 2" is not under "Quest").
pub(super) fn within(path: &str, folder: &str) -> bool {
    path.strip_prefix(folder).is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
}

/// Every folder of `paths` and the ones above them, in tree order: each
/// under its parent, names A to Z regardless of case.
pub(super) fn tree<'a>(paths: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let mut all: Vec<String> = Vec::new();
    for path in paths {
        let mut at = Some(path);
        while let Some(p) = at.filter(|p| !p.is_empty()) {
            all.push(p.to_string());
            at = parent(p);
        }
    }
    all.sort_by_key(|p| p.split('/').map(str::to_lowercase).collect::<Vec<_>>());
    all.dedup();
    all
}

/// Where `path` goes when folder `from` moves to `to`, its sub-folders
/// with it; `to` blank removes `from`, so what was in it goes up one level.
/// None is out of any folder. A path not under `from` stays.
pub(super) fn moved(path: &str, from: &str, to: &str) -> Option<String> {
    if !within(path, from) {
        return Some(path.to_string());
    }
    let rest = &path[from.len()..];
    match (if to.is_empty() { parent(from) } else { Some(to) }, rest) {
        (Some(to), rest) => Some(format!("{to}{rest}")),
        (None, "") => None,
        (None, rest) => Some(rest[1..].to_string()),
    }
}

/// A project's name: its folder's, or Home.
pub(super) fn project_name(path: &std::path::Path) -> String {
    let home = std::env::var_os("HOME").is_some_and(|h| *path == *h);
    if home { "Home".to_string() } else { path.file_name().map_or_else(|| tilde(path), |n| n.to_string_lossy().into_owned()) }
}

/// A folder row being dragged: dropped on another folder it goes in, on a project to the top.
#[derive(Clone)]
pub(super) struct DraggedFolder(pub String);

impl Render for DraggedFolder {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        // As a dragged tab looks.
        div()
            .px_3()
            .py_1()
            .rounded_full()
            .bg(glass())
            .border_1()
            .border_color(white(0x24))
            .font_family(FONT)
            .text_xs()
            .text_color(rgb(TEXT))
            .child(SharedString::from(format!("󰉋 {}", name(&self.0))))
    }
}

/// A segment of the breadcrumb: what it shows and what a click on it does.
pub(super) enum Crumb {
    Folder(String),
    Project(PathBuf),
    Parent(usize, String),
    Chat(usize, String),
}

impl Drawer {
    /// The folders there are, by path, in tree order: those some chat is in, and the ones above them.
    pub(super) fn folders(&self) -> Vec<String> {
        tree(self.chats.iter().filter_map(|c| c.in_folder.as_deref()))
    }

    /// Unfolds folder `path` and those above it, and shows the chat list.
    pub(super) fn reveal_folder(&mut self, path: &str, cx: &mut Context<Self>) {
        self.folded_folders.retain(|f| !within(path, f));
        self.show_chat_list();
        cx.notify();
    }

    /// Opens the chat list where it is: the side bar, or with a row of tabs the history page.
    pub(super) fn show_chat_list(&mut self) {
        if self.tab_side.vertical() {
            self.tabs_collapsed = false;
        } else {
            self.view = View::History;
        }
    }

    /// Where chat `id` is: its folders, top first (else its project), the
    /// chat that started it, and its title.
    pub(super) fn breadcrumb(&self, id: usize) -> Vec<Crumb> {
        let Some(chat) = self.chat(id) else { return Vec::new() };
        let mut crumbs: Vec<Crumb> = match &chat.in_folder {
            Some(path) => {
                let mut at = Some(path.as_str());
                let mut up = Vec::new();
                while let Some(p) = at {
                    up.push(Crumb::Folder(p.to_string()));
                    at = parent(p);
                }
                up.reverse();
                up
            }
            None => vec![Crumb::Project(self.folder(chat))],
        };
        if let Some(parent) = chat.parent.and_then(|p| self.chat(p)) {
            crumbs.push(Crumb::Parent(parent.id, parent.title.to_string()));
        }
        crumbs.push(Crumb::Chat(id, chat.title.to_string()));
        crumbs
    }

    /// The breadcrumb as `state.chat.breadcrumb` gives it.
    pub(super) fn breadcrumb_json(&self, id: usize) -> Vec<Value> {
        self.breadcrumb(id)
            .into_iter()
            .map(|c| match c {
                Crumb::Folder(path) => json!({ "kind": "folder", "label": name(&path), "folder": path }),
                Crumb::Project(path) => json!({ "kind": "project", "label": project_name(&path), "folder": path }),
                Crumb::Parent(chat, title) => json!({ "kind": "parent", "label": title, "chat": chat }),
                Crumb::Chat(chat, title) => json!({ "kind": "chat", "label": title, "chat": chat }),
            })
            .collect()
    }

    /// The breadcrumb over the chat on screen: a folder shows and unfolds
    /// it in the chat list, a project likewise, the parent chat opens, the
    /// title renames. The middle ones give way first when it is narrow.
    pub(super) fn breadcrumb_bar(&self, cx: &mut Context<Self>) -> AnyElement {
        let crumbs = self.breadcrumb(self.active);
        let last = crumbs.len().saturating_sub(1);
        let mut row = div().id("breadcrumb").flex_none().flex().items_center().gap_1().px_3().py_1().overflow_hidden().text_xs().text_color(rgb(MUTED));
        for (i, crumb) in crumbs.into_iter().enumerate() {
            if i > 0 {
                row = row.child(div().flex_none().font_family(MONO).child("󰅂"));
            }
            let (glyph, color, label): (&str, u32, String) = match &crumb {
                Crumb::Folder(path) => ("󰉋", GOLD, name(path).to_string()),
                Crumb::Project(path) => ("󰉋", IRIS, project_name(path)),
                Crumb::Parent(_, title) => ("󰜴", FOAM, title.clone()),
                Crumb::Chat(_, title) => ("", TEXT, title.clone()),
            };
            // The first and the last keep more room than those between.
            let min = if i == last { 96. } else if i == 0 { 48. } else { 20. };
            let segment = div()
                .id(("crumb", i))
                .min_w(px(min))
                .flex()
                .items_center()
                .gap_1()
                .cursor_pointer()
                .hover(|s| s.text_color(rgb(TEXT)))
                .when(i == last, |s| s.text_color(rgb(TEXT)))
                .when(!glyph.is_empty(), |s| s.child(div().flex_none().font_family(MONO).text_color(rgb(color)).child(glyph)))
                .child(div().min_w_0().truncate().child(label))
                .on_click(cx.listener(move |d, _, _, cx| match &crumb {
                    Crumb::Folder(path) => d.reveal_folder(path, cx),
                    Crumb::Project(path) => {
                        d.show_chat_list();
                        d.dispatch(Action::Project { folder: path.clone(), folded: false }, cx);
                    }
                    Crumb::Parent(chat, _) => d.dispatch(Action::Open { chat: *chat }, cx),
                    Crumb::Chat(chat, _) => d.dispatch(Action::StartRename { chat: Some(*chat), tab: false }, cx),
                }));
            row = row.child(segment);
        }
        row.into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paths_are_names_joined_by_a_slash() {
        assert_eq!(normalize("  Work / Clients//  Acme  Corp /"), "Work/Clients/Acme Corp");
        assert_eq!(normalize(" / "), "");
        // An old flat name is a top-level folder as it was.
        assert_eq!(normalize("Quest 2"), "Quest 2");
        assert_eq!((parent("A/B/C"), name("A/B/C"), depth("A/B/C")), (Some("A/B"), "C", 2));
        assert_eq!((parent("A"), name("A"), depth("A")), (None, "A", 0));
    }

    #[test]
    fn the_tree_lists_parents_before_their_sub_folders() {
        let tree = tree(["b/x", "A/c", "a2", "Quest"]);
        assert_eq!(tree, ["A", "A/c", "a2", "b", "b/x", "Quest"]);
    }

    #[test]
    fn a_rename_carries_the_sub_folders() {
        assert_eq!(moved("Work/Acme/Q1", "Work", "Job").as_deref(), Some("Job/Acme/Q1"));
        assert_eq!(moved("Work/Acme", "Work/Acme", "Clients/Acme").as_deref(), Some("Clients/Acme"));
        // Nested under another, and back to the top.
        assert_eq!(moved("B/x", "B", "A/B").as_deref(), Some("A/B/x"));
        assert_eq!(moved("A/B/x", "A/B", "B").as_deref(), Some("B/x"));
        // Others stay, a name that only starts the same included.
        assert_eq!(moved("Work 2/x", "Work", "Job").as_deref(), Some("Work 2/x"));
    }

    #[test]
    fn removing_a_folder_moves_what_is_in_it_up_one_level() {
        assert_eq!(moved("A/B", "A/B", "").as_deref(), Some("A"));
        assert_eq!(moved("A/B/C", "A/B", "").as_deref(), Some("A/C"));
        assert_eq!(moved("A", "A", ""), None);
        assert_eq!(moved("A/C", "A", "").as_deref(), Some("C"));
    }

    #[test]
    fn a_quest_holds_the_chats_of_its_sub_folders() {
        assert!(within("Quest", "Quest"));
        assert!(within("Quest/Workers/UI", "Quest"));
        assert!(!within("Quest 2", "Quest"));
        assert!(!within("Quest", "Quest/Workers"));
    }
}
