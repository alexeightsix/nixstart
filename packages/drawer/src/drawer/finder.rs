//! The finder (Ctrl+P): every kind of thing the drawer holds (chats, the
//! agents' stored sessions, the chat folder's files, saved and tagged
//! messages, changes, widgets and plans, schedules, folders and projects,
//! and the actions themselves), as items to fuzzy-find, preview and open.
//! This file is the plain data: what each source lists, and how a query
//! ranks it. The picker drawn over the drawer is ui's.

use std::{
    collections::BTreeMap,
    path::Path,
};

use gpui::{AnyElement, Context, px};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use ui::theme::*;

use super::*;
use crate::agent::StoredSession;

/// A kind of thing the finder lists. `find {source}` lists one; without
/// it, every source the settings name, in their order.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Source {
    /// Every chat, open in a tab or in history.
    Chats,
    /// Claude Code's and Codex's sessions from a terminal, not yet chats.
    Sessions,
    /// The files of the folder the chat on screen works in.
    Files,
    /// Messages saved as notes, or tagged.
    Notes,
    /// Every change to a file, in every chat.
    Changes,
    /// Each chat's plan and its sidebar's lists.
    Widgets,
    /// Scheduled chats, with their runs.
    Schedules,
    /// The chat list's folders, and the projects (each folder chats work in).
    Folders,
    /// The drawer's actions, as a command palette.
    Actions,
}

impl Source {
    pub const ALL: [Self; 9] = [
        Self::Chats,
        Self::Files,
        Self::Notes,
        Self::Widgets,
        Self::Schedules,
        Self::Changes,
        Self::Sessions,
        Self::Folders,
        Self::Actions,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::Chats => "Chats",
            Self::Sessions => "Sessions",
            Self::Files => "Files",
            Self::Notes => "Notes",
            Self::Changes => "Changes",
            Self::Widgets => "Lists",
            Self::Schedules => "Schedules",
            Self::Folders => "Folders",
            Self::Actions => "Actions",
        }
    }
}

/// What an item is, and so what opening and previewing it do.
#[derive(Clone, Debug, PartialEq)]
pub enum Target {
    Chat(usize),
    /// A stored session, by its id.
    Session(String),
    /// A file, by its absolute path.
    File(PathBuf),
    /// Message N of chat C: a note, a tagged message or a change.
    Message(usize, usize),
    /// A chat's widget, by its id; `todo` is the plan.
    Widget(usize, String),
    /// A scheduled chat.
    Schedule(usize),
    /// A folder of the chat list, by name.
    Folder(String),
    /// The chats working in a folder.
    Project(PathBuf),
    /// An action, by its name; `fields` are those it must be given.
    Action { name: String, fields: Vec<String> },
}

/// One thing to find.
#[derive(Clone, Debug, PartialEq)]
pub struct Item {
    pub source: Source,
    /// Unique among the items: `chat:5`, `file:/abs/path`, `note:5:12`…
    pub id: String,
    /// What a query is matched against. It starts with `title`, so the
    /// matched characters inside the title can be highlighted.
    pub text: String,
    /// The row's text.
    pub title: String,
    /// Its mark, and the mark's colour.
    pub icon: &'static str,
    pub color: u32,
    /// Dim text after the title: where, who, when.
    pub detail: String,
    pub target: Target,
}

/// What the sources read: the drawer's state, as plain values.
pub struct Inputs<'a> {
    pub chats: &'a [Chat],
    pub stored: &'a [StoredSession],
    /// The folder the chat on screen works in, and its files (relative).
    pub folder: &'a Path,
    pub files: &'a [String],
    /// Every action: its name, its description, the fields it must be given.
    pub actions: &'a [(String, String, Vec<String>)],
}

/// The items of `sources`, in that order; within one, the newest first.
pub fn items(inputs: &Inputs, sources: &[Source]) -> Vec<Item> {
    let mut chats: Vec<&Chat> = inputs.chats.iter().collect();
    chats.sort_by(|a, b| b.updated.cmp(&a.updated));
    let mut out = Vec::new();
    for &source in sources {
        match source {
            Source::Chats => out.extend(chats.iter().map(|c| chat_item(c))),
            Source::Sessions => out.extend(sessions(inputs)),
            Source::Files => out.extend(inputs.files.iter().map(|f| file_item(inputs.folder, f))),
            Source::Notes => out.extend(chats.iter().flat_map(|c| notes(c))),
            Source::Changes => out.extend(chats.iter().flat_map(|c| changes(c))),
            Source::Widgets => out.extend(chats.iter().flat_map(|c| widgets(c))),
            Source::Schedules => out.extend(chats.iter().filter_map(|c| schedule_item(c))),
            Source::Folders => out.extend(folders(&chats)),
            Source::Actions => out.extend(inputs.actions.iter().map(|(name, about, fields)| Item {
                source,
                id: format!("action:{name}"),
                text: format!("{} {name} {about}", name.replace('_', " ")),
                title: name.replace('_', " "),
                icon: "󰘳",
                color: SUBTLE,
                detail: about.clone(),
                target: Target::Action { name: name.clone(), fields: fields.clone() },
            })),
        }
    }
    out
}

/// A chat's mark, as its tab shows it: waiting on the user, working, an
/// answer unread, scheduled; else a plain bubble.
pub fn chat_mark(chat: &Chat) -> (&'static str, u32) {
    if chat.waiting() {
        ("󰝥", LOVE)
    } else if chat.busy {
        ("󰝦", GOLD)
    } else if chat.unread {
        ("󰝥", FOAM)
    } else {
        super::history::schedule_mark(chat).unwrap_or(("󰭹", if chat.open { TEXT } else { MUTED }))
    }
}

fn chat_item(chat: &Chat) -> Item {
    let (icon, color) = chat_mark(chat);
    let tags: Vec<&str> = chat.tags.iter().map(|(_, t)| t.as_str()).collect();
    let folder = chat.cwd.as_deref().map(super::format::tilde).unwrap_or_else(|| "~".into());
    // What it is about: its first message.
    let first = chat.messages.iter().find_map(|m| match m {
        Message::User { text, .. } => Some(excerpt(text, 120)),
        _ => None,
    });
    Item {
        source: Source::Chats,
        id: format!("chat:{}", chat.id),
        text: [chat.title.to_string(), folder.clone(), chat.in_folder.clone().unwrap_or_default(), tags.join(" "), first.unwrap_or_default()].join(" "),
        title: chat.title.to_string(),
        icon,
        color,
        detail: format!("{folder} · {} · {}", chat.agent.name(), super::format::age(chat.updated)),
        target: Target::Chat(chat.id),
    }
}

/// The stored sessions no chat holds already.
fn sessions<'a>(inputs: &'a Inputs) -> impl Iterator<Item = Item> + 'a {
    inputs.stored.iter().filter(|s| !inputs.chats.iter().any(|c| c.session.as_deref() == Some(&s.id))).map(|s| {
        let folder = super::format::tilde(&s.cwd);
        Item {
            source: Source::Sessions,
            id: format!("session:{}", s.id),
            text: format!("{} {folder} {}", s.title, s.agent.name()),
            title: s.title.clone(),
            icon: "󰆍",
            color: SUBTLE,
            detail: format!("{folder} · {} · {}", s.agent.name(), s.updated.get(..10).unwrap_or(&s.updated)),
            target: Target::Session(s.id.clone()),
        }
    })
}

fn file_item(folder: &Path, file: &str) -> Item {
    let path = folder.join(file);
    Item {
        source: Source::Files,
        id: format!("file:{}", path.display()),
        text: file.to_string(),
        title: file.to_string(),
        icon: if crate::chat::is_image(&path) { "󰋩" } else { "󰈔" },
        color: SUBTLE,
        detail: String::new(),
        target: Target::File(path),
    }
}

/// Its notes and tagged messages, each once with all its tags.
fn notes(chat: &Chat) -> Vec<Item> {
    let mut marked: BTreeMap<usize, Vec<&str>> = chat.bookmarks.iter().map(|&i| (i, Vec::new())).collect();
    for (i, tag) in &chat.tags {
        marked.entry(*i).or_default().push(tag);
    }
    marked
        .into_iter()
        .filter_map(|(i, tags)| {
            let message = chat.messages.get(i)?;
            let title = excerpt(&super::search::copy_text(message), 100);
            let tags: Vec<String> = tags.iter().map(|t| format!("#{t}")).collect();
            let saved = chat.bookmarks.contains(&i);
            Some(Item {
                source: Source::Notes,
                id: format!("note:{}:{i}", chat.id),
                text: format!("{title} {} {}", tags.join(" "), chat.title),
                title,
                icon: if saved { "󰃀" } else { "󰓹" },
                color: if saved { GOLD } else { IRIS },
                detail: [chat.title.to_string(), tags.join(" ")].join(" ").trim().to_string(),
                target: Target::Message(chat.id, i),
            })
        })
        .collect()
}

/// Its changes to files, the newest first.
fn changes(chat: &Chat) -> Vec<Item> {
    let folder = chat.cwd.clone().unwrap_or_default();
    let mut out: Vec<Item> = chat
        .messages
        .iter()
        .enumerate()
        .filter_map(|(i, m)| match m {
            Message::Tool { diff: Some(diff), title, .. } => {
                let path = Path::new(&diff.path);
                let shown = path.strip_prefix(&folder).map_or_else(|_| super::format::tilde(path), |p| p.display().to_string());
                Some(Item {
                    source: Source::Changes,
                    id: format!("change:{}:{i}", chat.id),
                    text: format!("{shown} {title} {}", chat.title),
                    title: shown,
                    icon: "󰷈",
                    color: PINE,
                    detail: format!("{} · {title}", chat.title),
                    target: Target::Message(chat.id, i),
                })
            }
            _ => None,
        })
        .collect();
    out.reverse();
    out
}

/// Its plan, then its sidebar's lists.
fn widgets(chat: &Chat) -> Vec<Item> {
    let plan = chat.todo().map(|steps| ("todo", "Plan", steps));
    let lists = chat.widgets.iter().map(|w| (w.id.as_str(), if w.title.is_empty() { w.id.as_str() } else { w.title.as_str() }, w.items.as_slice()));
    plan.into_iter()
        .chain(lists)
        .map(|(id, title, steps)| {
            let left = steps.iter().filter(|e| matches!(e.status.as_str(), "pending" | "in_progress")).count();
            let contents: Vec<&str> = steps.iter().map(|e| e.content.as_str()).collect();
            Item {
                source: Source::Widgets,
                id: format!("widget:{}:{id}", chat.id),
                text: format!("{title} {} {}", chat.title, contents.join(" ")),
                title: title.to_string(),
                icon: if id == "todo" { "󰄲" } else { "󰉹" },
                color: if left > 0 { GOLD } else { FOAM },
                detail: format!("{} · {left} of {} left", chat.title, steps.len()),
                target: Target::Widget(chat.id, id.to_string()),
            }
        })
        .collect()
}

fn schedule_item(chat: &Chat) -> Option<Item> {
    let s = chat.schedule.as_ref()?;
    let (icon, color) = super::history::schedule_mark(chat)?;
    let state = if s.paused { "paused" } else { "on" };
    Some(Item {
        source: Source::Schedules,
        id: format!("schedule:{}", chat.id),
        text: format!("{} {} {}", chat.title, s.cron, s.text),
        title: chat.title.to_string(),
        icon,
        color,
        detail: format!("{} · {state} · {} runs", s.cron, chat.runs.len()),
        target: Target::Schedule(chat.id),
    })
}

/// The chat list's folders, then the projects, each with its chats' count.
fn folders(chats: &[&Chat]) -> Vec<Item> {
    let mut named: BTreeMap<&str, usize> = BTreeMap::new();
    let mut projects: BTreeMap<PathBuf, usize> = BTreeMap::new();
    for chat in chats {
        if let Some(f) = &chat.in_folder {
            *named.entry(f).or_default() += 1;
        }
        let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
        *projects.entry(chat.cwd.clone().unwrap_or(home)).or_default() += 1;
    }
    let folders = named.into_iter().map(|(name, n)| Item {
        source: Source::Folders,
        id: format!("folder:{name}"),
        text: name.to_string(),
        title: name.to_string(),
        icon: "󰉋",
        color: IRIS,
        detail: super::format::count(n, "chat"),
        target: Target::Folder(name.to_string()),
    });
    let projects = projects.into_iter().map(|(path, n)| {
        let shown = super::format::tilde(&path);
        Item {
            source: Source::Folders,
            id: format!("project:{}", path.display()),
            text: shown.clone(),
            title: shown,
            icon: "󰉖",
            color: FOAM,
            detail: format!("project · {}", super::format::count(n, "chat")),
            target: Target::Project(path),
        }
    });
    folders.chain(projects).collect()
}

/// `text`'s first line, cut to `max` characters.
fn excerpt(text: &str, max: usize) -> String {
    let line = text.trim().lines().next().unwrap_or("");
    match line.char_indices().nth(max) {
        Some((at, _)) => format!("{}…", &line[..at]),
        None => line.to_string(),
    }
}

/// The finder while it is open: the source it lists (every one when none),
/// the items it listed, and the picker's state over them (the query, the
/// matches, the pick), item N of one being item N of the other.
pub struct Finder {
    pub source: Option<Source>,
    pub items: Vec<Item>,
    pub picker: ui::PickerState,
}

impl Finder {
    pub fn new(source: Option<Source>, items: Vec<Item>) -> Self {
        let picker = ui::PickerState::new(items.iter().map(picker_item).collect());
        Self { source, items, picker }
    }

    /// The items again (a source filled in late, as files are), keeping the
    /// query and the pick.
    pub fn set_items(&mut self, items: Vec<Item>) {
        self.picker.set_items(items.iter().map(picker_item).collect());
        self.items = items;
    }

    pub fn picked(&self) -> Option<&Item> {
        self.picker.results().get(self.picker.selected_index()).map(|m| &self.items[m.index])
    }

    /// What `state` shows of it: the first 50 results.
    pub fn state(&self) -> Value {
        let results: Vec<Value> = self.picker.results().iter().take(50).enumerate().map(|(index, m)| {
            let item = &self.items[m.index];
            serde_json::json!({ "index": index, "id": item.id, "source": item.source, "title": item.title, "detail": item.detail })
        }).collect();
        serde_json::json!({
            "source": self.source,
            "query": self.picker.query(),
            "total": self.items.len(),
            "matches": self.picker.results().len(),
            "selected": self.picker.selected_index(),
            "results": results,
        })
    }
}

/// An item as the picker takes it: matched on its `text`, shown as its title.
fn picker_item(item: &Item) -> ui::PickerItem {
    ui::PickerItem::new(item.id.clone(), item.text.clone())
        .display(item.title.clone())
        .icon(item.icon, item.color)
        .detail(item.detail.clone())
}

/// Draws a result as the picker does, lighting only the matched characters
/// that fall in its title (`text` goes on past it, into what is only matched).
pub fn row(row: &ui::Row<'_>, style: &ui::PickerStyle) -> gpui::AnyElement {
    let title = row.item.display.clone().unwrap_or_else(|| row.item.text.clone());
    let n = title.chars().count();
    let positions: Vec<usize> = row.positions.iter().copied().filter(|&p| p < n).collect();
    let item = ui::PickerItem { text: title, display: None, ..row.item.clone() };
    ui::result_row(&ui::Row { item: &item, positions: &positions, ..*row }, style)
}

/// The finder's look, from the settings file's `finder` (SPEC 3.22): every
/// field optional, the picker's default when left out.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct FinderSettings {
    /// `horizontal` (the preview on the right), `vertical` (the preview on top), or `flex`
    /// (horizontal when the drawer is at least 800 px wide, else vertical; the default).
    pub layout: Option<FinderLayout>,
    /// Shows the preview pane (default true).
    pub preview: Option<bool>,
    /// The preview's share of the width (horizontal) or height (vertical): 0.1 to 0.9 (0.55).
    pub preview_ratio: Option<f32>,
    /// The finder's share of the drawer's width and height: 0.3 to 1 (0.94 and 0.9).
    pub width: Option<f32>,
    pub height: Option<f32>,
    /// Where the prompt line is: `top` or `bottom` (the default), of the results.
    pub prompt_position: Option<PromptAt>,
    /// The sources listed when none is named, in this order (all, `Source::ALL`'s order,
    /// when left out): `chats`, `files`, `notes`, `widgets`, `schedules`, `changes`,
    /// `sessions`, `folders`, `actions`.
    pub sources: Option<Vec<Source>>,
    /// How many of a chat's last messages its preview shows (30).
    pub transcript: Option<usize>,
    /// Long lines in a file's preview wrap (default false: cut at the edge).
    pub wrap: Option<bool>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum FinderLayout {
    Horizontal,
    Vertical,
    Flex,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum PromptAt {
    Top,
    Bottom,
}

/// The longest file a preview reads.
const PREVIEW_BYTES: u64 = 256 * 1024;

impl Drawer {
    /// What the sources read, from the drawer's state, and the items of `source`
    /// (or of every source the settings name).
    fn finder_items(&self, source: Option<Source>) -> Vec<Item> {
        let folder = self.folder(self.active_chat());
        let files = self.file_lists.get(&folder).cloned().unwrap_or_default();
        let actions = super::api::actions();
        let inputs = Inputs { chats: &self.chats, stored: &self.stored, folder: &folder, files: &files, actions: &actions };
        let sources = match source {
            Some(s) => vec![s],
            None => self.finder_settings.sources.clone().unwrap_or_else(|| Source::ALL.to_vec()),
        };
        items(&inputs, &sources)
    }

    /// Opens the finder over `source` (every one when none) with `query`
    /// typed in; open already, it lists anew.
    pub(super) fn start_find(&mut self, source: Option<Source>, query: Option<String>, cx: &mut Context<Self>) {
        // Files and terminal sessions are read off the UI thread; they join the list when in.
        if source.is_none_or(|s| s == Source::Files) {
            self.list_files(cx);
        }
        if source.is_none_or(|s| s == Source::Sessions) && self.stored.is_empty() {
            self.load_stored(cx);
        }
        let query = query.unwrap_or_else(|| self.finder.as_ref().map(|f| f.picker.query().to_string()).unwrap_or_default());
        let mut finder = Finder::new(source, self.finder_items(source));
        finder.picker.set_query(query.clone());
        self.finder = Some(finder);
        self.context = None;
        self.nvim.open(FIND, Some(&query), Editing::field(self.active_chat().vim));
        cx.notify();
    }

    /// Lists the finder's items again, keeping its query and pick: a source
    /// read off the UI thread has come in.
    pub(super) fn refresh_finder(&mut self) {
        if let Some(source) = self.finder.as_ref().map(|f| f.source) {
            let items = self.finder_items(source);
            if let Some(f) = &mut self.finder {
                f.set_items(items);
            }
        }
    }

    pub(super) fn close_find(&mut self, cx: &mut Context<Self>) {
        if self.finder.take().is_some() {
            self.inserting = true;
            self.show_buffer(self.active);
            cx.notify();
        }
    }

    /// What Neovim says the query is now.
    pub(super) fn find_typed(&mut self, prompt: Prompt) {
        if let Some(f) = &mut self.finder {
            if f.picker.query() != prompt.text {
                f.picker.set_query(prompt.text.clone());
            }
            f.picker.set_cursor(prompt.cursor);
            self.find_mode = prompt.mode;
        }
    }

    /// Opens result `index` (else the pick): Enter, or with `alt` its other
    /// way (Ctrl+Enter). The finder closes first.
    pub(super) fn find_open(&mut self, index: Option<usize>, alt: bool, cx: &mut Context<Self>) -> Result<Value, String> {
        let finder = self.finder.as_mut().ok_or("the finder is not open")?;
        if let Some(index) = index {
            if index >= finder.picker.results().len() {
                return Err(format!("no result {index}"));
            }
            finder.picker.select(index);
        }
        let item = finder.picked().cloned().ok_or("nothing matches")?;
        self.close_find(cx);
        let newest = |d: &Self, keep: &dyn Fn(&Chat) -> bool| d.chats.iter().filter(|c| keep(c)).max_by_key(|c| c.updated).map(|c| c.id);
        let actions: Vec<Action> = match item.target {
            Target::Chat(chat) if alt => vec![Action::Split { down: false, with: Some(chat) }],
            Target::Chat(chat) => vec![Action::Open { chat }],
            Target::Widget(chat, _) | Target::Schedule(chat) if !alt => vec![Action::Open { chat }],
            Target::Widget(..) => vec![Action::ToggleTodos],
            Target::Schedule(_) => vec![Action::ToggleSchedules],
            Target::Session(session) => vec![Action::Import { session }],
            Target::File(path) if alt => {
                std::process::Command::new("xdg-open").arg(&path).spawn().map_err(|e| format!("xdg-open: {e}"))?;
                vec![]
            }
            Target::File(path) => vec![Action::Attach { chat: None, files: vec![path] }],
            Target::Message(chat, message) => {
                self.run(Action::Open { chat }, cx)?;
                vec![Action::Focus { message: Some(message) }]
            }
            Target::Folder(folder) => {
                let chat = newest(self, &|c| c.in_folder.as_deref() == Some(folder.as_str()));
                std::iter::once(Action::Folder { folder, to: None, folded: Some(false) }).chain(chat.map(|chat| Action::Open { chat })).collect()
            }
            Target::Project(folder) if alt => vec![Action::NewChat { here: false, folder: Some(folder), background: false, parent: None }],
            Target::Project(folder) => {
                let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
                let chat = newest(self, &|c| c.cwd.as_ref().unwrap_or(&home) == &folder);
                chat.map(|chat| Action::Open { chat }).into_iter().collect()
            }
            Target::Action { name, fields } if fields.is_empty() => {
                vec![serde_json::from_value(serde_json::json!({ "action": name })).map_err(|e| e.to_string())?]
            }
            // One that must be given fields: a `!` command in the prompt, to fill in and send.
            Target::Action { name, fields } => {
                let fields: String = fields.iter().map(|f| format!(" --{f} ")).collect();
                vec![Action::SetPrompt { chat: None, text: format!("!drawer ctl {name}{fields}") }]
            }
        };
        let mut answer = Value::Null;
        for action in actions {
            answer = self.run(action, cx)?;
        }
        Ok(answer)
    }

    /// The preview of the picked item, as ui's kinds draw it.
    fn preview(&self, item: &Item) -> ui::Preview {
        use ui::Preview;
        let chat_title = |id: usize| self.chat(id).map(|c| c.title.to_string()).unwrap_or_default();
        match &item.target {
            Target::Chat(id) => {
                let Some(chat) = self.chat(*id) else { return Preview::empty("No such chat") };
                let n = self.finder_settings.transcript.unwrap_or(30);
                let start = chat.messages.len().saturating_sub(n);
                let messages = chat.messages[start..]
                    .iter()
                    .filter_map(|m| match m {
                        Message::User { text, .. } => Some((ui::Speaker::User, text.clone())),
                        Message::Agent(text) => Some((ui::Speaker::Agent, text.clone())),
                        Message::Error(text) => Some((ui::Speaker::Error, text.clone())),
                        _ => None,
                    })
                    .collect();
                let rows = vec![
                    ("Folder".into(), tilde(&self.folder(chat)).into()),
                    ("Agent".into(), chat.model.clone().map_or_else(|| chat.agent.name().to_string(), |m| format!("{} · {m}", chat.agent.name())).into()),
                    ("Updated".into(), ago(chat.updated).into()),
                    ("Messages".into(), chat.messages.len().to_string().into()),
                    ("Chat".into(), chat.id.to_string().into()),
                ];
                Preview::stack(vec![Preview::table(rows), Preview::transcript(messages)]).title(chat.title.clone())
            }
            Target::Session(id) => {
                let Some(s) = self.stored.iter().find(|s| &s.id == id) else { return Preview::empty("No such session") };
                Preview::table(vec![
                    ("Agent".into(), s.agent.name().into()),
                    ("Folder".into(), tilde(&s.cwd).into()),
                    ("Updated".into(), s.updated.clone().into()),
                    ("Session".into(), s.id.clone().into()),
                    ("Enter".into(), "opens it as a chat".into()),
                ])
                .title(s.title.clone())
            }
            Target::File(path) => file_preview(path, self.finder_settings.wrap.unwrap_or(false)).title(item.title.clone()),
            Target::Message(id, index) => {
                let Some(message) = self.chat(*id).and_then(|c| c.messages.get(*index)) else { return Preview::empty("No such message") };
                let preview = match message {
                    Message::Tool { diff: Some(diff), .. } => {
                        let lines = chat::diff_lines(diff)
                            .into_iter()
                            .map(|line| match line {
                                chat::DiffLine::Removed(l) => (ui::Change::Removed, l.into(), vec![]),
                                chat::DiffLine::Added(l) => (ui::Change::Added, l.into(), vec![]),
                                chat::DiffLine::Same(l) => (ui::Change::Same, l.into(), vec![]),
                            })
                            .collect();
                        Preview::diff(tilde(std::path::Path::new(&diff.path)), lines).split(self.diff_split)
                    }
                    m => Preview::markdown(super::search::copy_text(m)),
                };
                preview.title(format!("{} · message {index}", chat_title(*id)))
            }
            Target::Widget(id, widget) => {
                let Some(chat) = self.chat(*id) else { return Preview::empty("No such chat") };
                let steps = if widget == crate::widget::PLAN { chat.todo() } else { chat.widgets.iter().find(|w| &w.id == widget).map(|w| w.items.as_slice()) };
                let rows = steps.unwrap_or_default().iter().map(list_item).collect();
                Preview::list(rows).title(format!("{} · {}", item.title, chat.title))
            }
            Target::Schedule(id) => {
                let Some(chat) = self.chat(*id) else { return Preview::empty("No such chat") };
                let Some(s) = &chat.schedule else { return Preview::empty("Not scheduled") };
                let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs());
                let when = |at| crate::schedule::when(at, now, self.utc_offset);
                let mut rows: Vec<(SharedString, SharedString)> = vec![
                    ("When".into(), s.cron.clone().into()),
                    ("Next".into(), if s.paused { "paused".into() } else { s.next(now, self.utc_offset).map_or_else(|| "—".to_string(), when).into() }),
                    ("Sends".into(), s.text.clone().into()),
                    ("Runs".into(), chat.runs.len().to_string().into()),
                ];
                rows.extend(chat.runs.iter().rev().take(10).map(|r| {
                    let cost = if r.cost > 0. { format!(" · ${:.2}", r.cost) } else { String::new() };
                    (when(r.at).into(), format!("{:?} · {} in, {} out{cost}", r.status, tokens(r.input), tokens(r.output)).into())
                }));
                Preview::table(rows).title(chat.title.clone())
            }
            Target::Folder(_) | Target::Project(_) => {
                let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
                let mut chats: Vec<&Chat> = self
                    .chats
                    .iter()
                    .filter(|c| match &item.target {
                        Target::Folder(f) => c.in_folder.as_ref() == Some(f),
                        Target::Project(p) => c.cwd.as_ref().unwrap_or(&home) == p,
                        _ => false,
                    })
                    .collect();
                chats.sort_by(|a, b| b.updated.cmp(&a.updated));
                Preview::table(chats.iter().map(|c| (c.title.clone(), format!("{} · chat {}", age(c.updated), c.id).into())).collect()).title(item.title.clone())
            }
            Target::Action { name, fields } => {
                let fields: String = fields.iter().map(|f| format!(" --{f} …")).collect();
                let how = if fields.is_empty() { "Enter runs it." } else { "Enter writes it in the prompt as a `!` command, to fill in and send." };
                Preview::markdown(format!("{}\n\n```sh\ndrawer ctl {name}{fields}\n```\n\n{how}", item.detail)).title(item.title.clone())
            }
        }
    }

    /// The finder, over the drawer, while it is open.
    pub(super) fn finder_view(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let finder = self.finder.as_ref()?;
        let s = &self.finder_settings;
        let title = finder.source.map_or("Find".to_string(), |s| format!("Find {}", s.label().to_lowercase()));
        // Worked out now, for the picked item only: the previewer only hands it over.
        let shown = s.preview.unwrap_or(true);
        let preview = RefCell::new(finder.picked().filter(|_| shown).map(|item| self.preview(item)));
        let previewer: ui::Previewer = Rc::new(move |_, _, _| preview.borrow_mut().take().unwrap_or_else(|| ui::Preview::empty("")));
        let picker = ui::Picker::new(&finder.picker)
            .title(Some(title.into()))
            .layout(match s.layout {
                Some(FinderLayout::Horizontal) => ui::PickerLayout::Horizontal,
                Some(FinderLayout::Vertical) => ui::PickerLayout::Vertical,
                _ => ui::PickerLayout::Flex(px(800.)),
            })
            .prompt_position(if s.prompt_position == Some(PromptAt::Top) { ui::PromptPosition::Top } else { ui::PromptPosition::Bottom })
            .preview_ratio(s.preview_ratio.unwrap_or(0.55).clamp(0.1, 0.9))
            .preview(shown)
            .previewer(previewer)
            .row(Rc::new(row))
            .placeholder("Chats, files, notes, lists, schedules, actions…")
            .caret(if self.find_mode.is_empty() || self.find_mode.starts_with('i') { ui::Caret::Bar } else { ui::Caret::Block })
            .on_click(Self::on_value(&cx.weak_entity(), |d, index, cx| d.dispatch(Action::FindSelect { by: None, index: Some(index) }, cx)))
            .on_confirm(Self::on_value(&cx.weak_entity(), |d, index, cx| d.dispatch(Action::FindOpen { index: Some(index), alt: false }, cx)));
        let size = |v: Option<f32>, default: f32| v.unwrap_or(default).clamp(0.3, 1.);
        Some(ui::floating(picker, size(s.width, 0.94), size(s.height, 0.9)).into_any_element())
    }

    /// The finder's keys, while it is open: whether it took the key. Esc is
    /// Neovim's, as in the search field: the first leaves insert mode, one in
    /// normal mode closes it.
    pub(super) fn finder_keys(&mut self, key: &str, m: &gpui::Modifiers, cx: &mut Context<Self>) -> bool {
        if self.finder.is_none() || m.alt || m.platform {
            return false;
        }
        let step = |by| Some(Action::FindSelect { by: Some(by), index: None });
        let action = match (key, m.control) {
            ("enter", ctrl) => Some(Action::FindOpen { index: None, alt: ctrl || m.shift }),
            ("up", false) | ("p" | "k", true) => step(-1),
            ("down", false) | ("n" | "j", true) => step(1),
            ("pageup", _) | ("u", true) => {
                self.finder.as_mut().map(|f| f.picker.page(-1));
                cx.notify();
                return true;
            }
            ("pagedown", _) | ("d", true) => {
                self.finder.as_mut().map(|f| f.picker.page(1));
                cx.notify();
                return true;
            }
            _ => None,
        };
        match action {
            Some(action) => {
                self.dispatch(action, cx);
                true
            }
            None => false,
        }
    }
}

/// A file's preview: an image as itself, markdown drawn, other text as code
/// in its language; what is not text says so.
fn file_preview(path: &Path, wrap: bool) -> ui::Preview {
    use std::io::Read;
    if crate::chat::is_image(path) {
        return ui::Preview::image(path);
    }
    let mut bytes = Vec::new();
    match std::fs::File::open(path).and_then(|f| f.take(PREVIEW_BYTES).read_to_end(&mut bytes)) {
        Err(e) => return ui::Preview::empty(e.to_string()),
        Ok(_) if bytes.contains(&0) => return ui::Preview::empty("Binary file"),
        Ok(_) => {}
    }
    let text = String::from_utf8_lossy(&bytes).into_owned();
    match path.extension().and_then(|e| e.to_str()).unwrap_or("") {
        "md" | "markdown" => ui::Preview::markdown(text),
        ext => ui::Preview::code(text, ext.to_string()).wrap(wrap),
    }
}

/// A plan step or a widget's item, as the sidebar marks it.
fn list_item(e: &crate::agent::PlanEntry) -> ui::ListItem {
    ui::ListItem {
        content: e.content.clone().into(),
        note: e.note.clone().into(),
        status: match e.status.as_str() {
            "completed" => ui::ItemStatus::Completed,
            "in_progress" => ui::ItemStatus::InProgress,
            "failed" => ui::ItemStatus::Failed,
            "pending" => ui::ItemStatus::Pending,
            _ => ui::ItemStatus::Plain,
        },
        struck: e.status == "completed",
        ago: None,
        unpin: None,
        on_click: None,
        on_hide: None,
        on_menu: None,
    }
}


#[cfg(test)]
mod tests {
    use super::*;
    use crate::{agent, schedule, widget::Widget};

    fn fixture() -> (Vec<Chat>, Vec<StoredSession>) {
        let mut a = Chat::new(1);
        a.title = "Fix the login".into();
        a.cwd = Some("/tmp/project".into());
        a.in_folder = Some("Work".into());
        a.messages = vec![
            Message::User { text: "The login fails on Safari".into(), files: vec![], cursor: None },
            Message::Agent("Found it: a cookie flag.".into()),
            Message::Tool {
                id: "t".into(),
                title: "Edit src/auth.rs".into(),
                kind: "edit".into(),
                input: "".into(),
                output: "".into(),
                status: "completed".into(),
                diff: Some(agent::Diff { path: "/tmp/project/src/auth.rs".into(), old: "a".into(), new: "b".into() }),
                parent: None,
                plan: None,
                approval: None,
            },
            Message::Plan(vec![agent::PlanEntry { content: "Write a test".into(), status: "pending".into(), ..Default::default() }]),
        ];
        a.bookmarks = vec![1];
        a.tags = vec![(0, "bug".into())];
        a.widgets = vec![Widget { id: "prs".into(), title: "Open PRs".into(), ..Default::default() }];
        let mut b = Chat::new(2);
        b.title = "Morning brief".into();
        b.schedule = Some(schedule::Schedule { cron: "@daily".into(), text: "Brief me".into(), paused: false, since: 0 });
        let stored = vec![
            StoredSession { agent: agent::Agent::Claude, id: "s1".into(), cwd: "/tmp".into(), title: "From a terminal".into(), updated: "2026-12-01T10:00:00Z".into() },
        ];
        (vec![a, b], stored)
    }

    fn inputs<'a>(chats: &'a [Chat], stored: &'a [StoredSession], actions: &'a [(String, String, Vec<String>)]) -> Inputs<'a> {
        Inputs { chats, stored, folder: Path::new("/tmp/project"), files: &[], actions }
    }

    #[test]
    fn every_source_lists_items() {
        let (chats, stored) = fixture();
        let actions = vec![("toggle_todos".to_string(), "Shows the todos page.".to_string(), vec![])];
        let files = vec!["src/auth.rs".to_string(), "README.md".to_string()];
        let inputs = Inputs { files: &files, ..inputs(&chats, &stored, &actions) };
        for source in Source::ALL {
            let found = items(&inputs, &[source]);
            assert!(!found.is_empty(), "{source:?} lists nothing");
            assert!(found.iter().all(|i| i.source == source && i.text.starts_with(&i.title)), "{source:?}: {found:?}");
        }
        let all = items(&inputs, &Source::ALL);
        let mut ids: Vec<&str> = all.iter().map(|i| i.id.as_str()).collect();
        ids.sort();
        ids.dedup();
        assert_eq!(ids.len(), all.len(), "ids are unique");
        let notes = items(&inputs, &[Source::Notes]);
        assert_eq!(notes.len(), 2, "the note and the tagged message");
        assert!(notes.iter().any(|n| n.detail.contains("#bug")));
        let widgets = items(&inputs, &[Source::Widgets]);
        assert_eq!(widgets.iter().map(|w| w.title.as_str()).collect::<Vec<_>>(), ["Plan", "Open PRs"]);
        assert_eq!(items(&inputs, &[Source::Changes])[0].title, "src/auth.rs");
        assert_eq!(items(&inputs, &[Source::Files])[0].target, Target::File("/tmp/project/src/auth.rs".into()));
    }

    #[test]
    fn a_session_held_by_a_chat_is_not_listed_twice() {
        let (mut chats, stored) = fixture();
        chats[0].session = Some("s1".into());
        assert!(items(&inputs(&chats, &stored, &[]), &[Source::Sessions]).is_empty());
    }

    #[test]
    fn a_query_ranks_through_the_fuzzy_matcher() {
        let (chats, stored) = fixture();
        let all = items(&inputs(&chats, &stored, &[]), &[Source::Chats, Source::Schedules]);
        let mut finder = Finder::new(None, all);
        assert_eq!(finder.picker.results().len(), finder.items.len(), "nothing typed lists all");
        finder.picker.set_query("mb");
        assert_eq!(finder.picked().unwrap().title, "Morning brief");
        assert_eq!(finder.picker.results()[0].positions, [0, 8], "the word starts");
        // Matched beyond the title (here its first message) is still found.
        finder.picker.set_query("safari");
        assert_eq!(finder.picked().unwrap().target, Target::Chat(1));
        finder.picker.set_query("fix login");
        assert_eq!(finder.picked().unwrap().target, Target::Chat(1));
        finder.picker.set_query("zzzz");
        assert!(finder.picked().is_none());
    }

    #[test]
    fn the_finder_steps_and_keeps_its_pick() {
        let (chats, stored) = fixture();
        let all = items(&inputs(&chats, &stored, &[]), &Source::ALL);
        let mut finder = Finder::new(None, all.clone());
        finder.picker.move_by(-1);
        assert_eq!(finder.picker.selected_index(), finder.items.len() - 1, "wraps round");
        let picked = finder.picked().unwrap().id.clone();
        finder.set_items(all);
        assert_eq!(finder.picked().unwrap().id, picked);
    }
}
