//! A conversation: its messages, the prompt being written, and what the
//! Claude Code session answering it (agent.rs) reports, turned into
//! messages and meta here.

use std::{ops::Range, path::PathBuf, time::SystemTime};

use gpui::{ListAlignment, ListOffset, ListState, SharedString, px};
use ui::ScrollState;
use serde::{Deserialize, Serialize};

use crate::agent;

/// Titles taken from the first message are cut to this many chars.
const TITLE_CHARS: usize = 32;

#[derive(Serialize, Deserialize)]
pub enum Message {
    User {
        text: SharedString,
        files: Vec<PathBuf>,
        /// Where the session rewinds to drop this message and what followed.
        #[serde(default)]
        cursor: Option<String>,
    },
    Agent(SharedString),
    /// The agent's thinking before or between its words.
    Thought(SharedString),
    /// The agent's to-do list as it last stood in this turn.
    Plan(Vec<agent::PlanEntry>),
    /// A form Claude asks the user to fill in.
    Question {
        form: agent::Form,
        /// The options picked so far, by field.
        #[serde(default)]
        picked: Vec<Vec<String>>,
        /// How it was answered, once it was: the answers, or "Skipped".
        #[serde(default)]
        answer: Option<String>,
        /// The request to answer, while Claude waits on it.
        #[serde(skip)]
        request: Option<serde_json::Value>,
    },
    /// A tool the agent ran. Older saves named `title` and `output` `name`
    /// and `result`.
    Tool {
        #[serde(default)]
        id: String,
        #[serde(alias = "name")]
        title: SharedString,
        /// "execute", "edit", "read", "search", "fetch", …
        #[serde(default)]
        kind: String,
        #[serde(default)]
        input: SharedString,
        #[serde(default, alias = "result")]
        output: SharedString,
        /// "pending", "in_progress", "completed", "failed".
        #[serde(default)]
        status: String,
        #[serde(default)]
        diff: Option<agent::Diff>,
        /// The subagent's tool call this one ran under.
        #[serde(default)]
        parent: Option<String>,
        /// The plan it asks to start on (ExitPlanMode).
        #[serde(default)]
        plan: Option<String>,
        /// The agent asking to run it, while it waits on the user.
        #[serde(skip)]
        approval: Option<Approval>,
    },
    /// Something went wrong: the agent could not start, or a turn failed.
    Error(SharedString),
}

impl Message {
    /// Every kind of message, as `kind` names them: what the filters pick from.
    pub const KINDS: [&str; 7] = ["user", "agent", "thought", "plan", "question", "tool", "error"];

    /// What kind of message it is: the API's `kind`, and its filter.
    pub fn kind(&self) -> &'static str {
        match self {
            Message::User { .. } => "user",
            Message::Agent(_) => "agent",
            Message::Thought(_) => "thought",
            Message::Plan(_) => "plan",
            Message::Question { .. } => "question",
            Message::Tool { .. } => "tool",
            Message::Error(_) => "error",
        }
    }
}

/// A pending permission request: what `agent::Session::answer` needs.
pub struct Approval {
    pub request: serde_json::Value,
    pub choices: Vec<agent::Choice>,
}

/// What the session reports about itself, for the composer's footer.
#[derive(Clone, Default, Serialize, Deserialize)]
pub struct Meta {
    pub model: Option<String>,
    /// Tokens in the context, and how many it holds.
    pub context: u64,
    pub context_size: u64,
    /// Tokens read and written by every turn so far.
    pub input: u64,
    pub output: u64,
    /// The subscription's usage windows, as of the last turn.
    pub limits: Option<agent::Limits>,
}

/// The prompt as Neovim last reported it. Only the text is kept across
/// restarts, as a draft.
#[derive(Default, Serialize, Deserialize)]
pub struct Prompt {
    pub text: String,
    /// A byte offset into `text`.
    #[serde(skip)]
    pub cursor: usize,
    /// Neovim's mode: "i", "n", "v", …; empty until it reports.
    #[serde(skip)]
    pub mode: String,
    #[serde(skip)]
    pub selection: Option<Range<usize>>,
}

impl Prompt {
    pub fn inserting(&self) -> bool {
        self.mode.is_empty() || self.mode.starts_with('i')
    }
}

#[derive(Serialize, Deserialize)]
pub struct Chat {
    pub id: usize,
    pub title: SharedString,
    pub messages: Vec<Message>,
    #[serde(default)]
    pub prompt: Prompt,
    /// Files to go with the next message.
    #[serde(default)]
    pub files: Vec<PathBuf>,
    /// Has a tab; closing the tab keeps the chat in history.
    pub open: bool,
    #[serde(default)]
    pub pinned: bool,
    pub updated: SystemTime,
    /// Renamed by the user: the agent's own titles no longer apply.
    pub named: bool,
    /// The Claude Code session, to resume after a restart.
    #[serde(default)]
    pub session: Option<String>,
    #[serde(default)]
    pub meta: Meta,
    /// The folder the agent works in; None for the home folder.
    #[serde(default)]
    pub cwd: Option<PathBuf>,
    /// The slash commands and skills the session takes.
    #[serde(skip)]
    pub commands: Vec<agent::SlashCommand>,
    /// A session started elsewhere, to load with its history replayed.
    #[serde(skip)]
    pub load: bool,
    /// What `!` commands printed since the last message, for the next one.
    #[serde(default)]
    pub shell_context: String,
    /// Its turn was started through the control API, by an agent rather
    /// than the user: it ends without a desktop notification.
    #[serde(skip)]
    pub quiet: bool,
    /// The messages bookmarked with "b", by index: the chat's notes.
    #[serde(default)]
    pub bookmarks: Vec<usize>,
    /// The prompt edits as vim does; off, it stays in insert mode as a plain
    /// text field.
    #[serde(default = "on")]
    pub vim: bool,
    /// The kinds of message shown (`Message::KINDS`); all of them when empty.
    #[serde(default)]
    pub filter: Vec<String>,
    /// The session's settings (model, effort, mode), once it has started.
    #[serde(skip)]
    pub settings: Vec<agent::Setting>,
    /// The agent is answering.
    #[serde(skip)]
    pub busy: bool,
    /// The session this chat was forked from, until its own one starts.
    #[serde(skip)]
    pub fork_of: Option<String>,
    /// A turn ended while the chat was not on screen.
    #[serde(skip)]
    pub unread: bool,
    /// The conversation's scroll: a virtual list, so only the messages in
    /// view are built each frame.
    #[serde(skip, default = "new_list")]
    pub scroll: ListState,
}

/// A conversation's list, from the bottom as a chat log is, drawing a
/// screen's worth beyond the view so a scroll does not show blanks.
fn new_list() -> ListState {
    ListState::new(0, ListAlignment::Bottom, px(800.))
}

fn on() -> bool {
    true
}

impl Chat {
    pub fn new(id: usize) -> Self {
        Self {
            id,
            title: format!("Chat {id}").into(),
            messages: Vec::new(),
            prompt: Prompt::default(),
            files: Vec::new(),
            open: true,
            pinned: false,
            updated: SystemTime::now(),
            named: false,
            session: None,
            meta: Meta::default(),
            cwd: None,
            commands: Vec::new(),
            load: false,
            shell_context: String::new(),
            bookmarks: Vec::new(),
            vim: true,
            quiet: false,
            settings: Vec::new(),
            busy: false,
            unread: false,
            fork_of: None,
            filter: Vec::new(),
            scroll: new_list(),
        }
    }

    /// The messages drawn as items of the conversation, by index: a
    /// subagent's steps are drawn inside its card instead.
    pub fn shown(&self) -> Vec<usize> {
        let picked = |m: &Message| self.filter.is_empty() || self.filter.iter().any(|k| k == m.kind());
        (0..self.messages.len())
            // Subagent steps show in their Task card, and the plan in the todo sidebar.
            .filter(|&i| !matches!(self.messages[i], Message::Tool { parent: Some(_), .. } | Message::Plan(_)) && picked(&self.messages[i]))
            .collect()
    }

    pub fn rename(&mut self, title: String) {
        self.title = title.into();
        self.named = true;
    }

    /// Adds the text, with the files waiting in `files`, as the person's
    /// message, and returns both for the agent. None if there was nothing
    /// to send.
    pub fn send(&mut self, text: String) -> Option<(String, Vec<PathBuf>)> {
        let text = text.trim().to_string();
        if text.is_empty() && self.files.is_empty() {
            return None;
        }
        let files = std::mem::take(&mut self.files);
        // A first title, until the agent gives a better one.
        if !self.named && self.messages.is_empty() {
            let first = if text.is_empty() { file_name(&files[0]) } else { text.clone() };
            let line = first.lines().next().unwrap_or("");
            let mut title: String = line.chars().take(TITLE_CHARS).collect();
            if line.chars().count() > TITLE_CHARS {
                title.push('…');
            }
            self.title = title.into();
        }
        self.messages.push(Message::User { text: text.clone().into(), files: files.clone(), cursor: None });
        self.touch();
        self.scroll_to_bottom();
        Some((text, files))
    }

    /// Adds what the agent did to the conversation.
    pub fn apply(&mut self, event: agent::Event) {
        use agent::Event::*;
        match event {
            SessionStarted { id } => {
                self.session = Some(id);
                self.load = false;
            }
            Settings(settings) => self.settings = settings,
            Title(title) if !self.named => self.title = title.into(),
            Title(_) => {}
            TextDelta(delta) => match self.messages.last_mut() {
                Some(Message::Agent(text)) => *text = format!("{text}{delta}").into(),
                _ => self.messages.push(Message::Agent(delta.into())),
            },
            ThoughtDelta(delta) => match self.messages.last_mut() {
                Some(Message::Thought(text)) => *text = format!("{text}{delta}").into(),
                _ => self.messages.push(Message::Thought(delta.into())),
            },
            Plan(mut entries) => {
                // Each step keeps when it last changed: an unchanged one its old time.
                let now = SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs());
                let old = self.todo().unwrap_or_default();
                for e in &mut entries {
                    e.updated = old.iter().find(|o| o.content == e.content && o.status == e.status).map_or(now, |o| o.updated);
                }
                // One plan card per turn, kept up to date.
                let turn = self.messages.iter().rposition(|m| matches!(m, Message::User { .. })).map_or(0, |i| i + 1);
                match self.messages[turn..].iter_mut().rev().find(|m| matches!(m, Message::Plan(_))) {
                    Some(Message::Plan(plan)) => *plan = entries,
                    _ => self.messages.push(Message::Plan(entries)),
                }
            }
            Commands(commands) => self.commands = commands,
            UserText { text, id } => {
                // A replayed message: its id gives the cursor before it.
                let cursor = id.map(|id| format!("before:{id}"));
                match self.messages.last_mut() {
                    Some(Message::User { text: t, cursor: c, .. }) if cursor.is_some() && *c == cursor => {
                        *t = format!("{t}{text}").into()
                    }
                    _ => self.messages.push(Message::User { text: text.into(), files: Vec::new(), cursor }),
                }
            }
            Cursor(cursor) => {
                // Announced once the user's latest message is stored; a replay's are known already.
                let unmarked = self.messages.iter_mut().rev().find_map(|m| match m {
                    Message::User { cursor: c @ None, .. } => Some(c),
                    _ => None,
                });
                if let Some(slot) = unmarked {
                    *slot = Some(cursor);
                }
            }
            Tool(call) => {
                self.merge_tool(call);
            }
            Question { request, form } => {
                let picked = vec![Vec::new(); form.fields.len()];
                self.messages.push(Message::Question { form, picked, answer: None, request: Some(request) });
            }
            Permission { request, tool, choices } => {
                let index = self.merge_tool(tool);
                if let Some(Message::Tool { approval, .. }) = self.messages.get_mut(index) {
                    *approval = Some(Approval { request, choices });
                }
            }
            Context { used, size, model, limits } => {
                self.meta.context = used;
                self.meta.context_size = size;
                self.meta.model = model.or(self.meta.model.take());
                self.meta.limits = limits.or(self.meta.limits);
            }
            TurnDone { input, output, .. } => {
                self.meta.input += input;
                self.meta.output += output;
                self.end_turn();
            }
            Error(error) => self.messages.push(Message::Error(error.into())),
            Exited { stderr } => {
                // Only worth showing when it died in the middle of something.
                if self.busy {
                    let why = stderr.unwrap_or_else(|| "Claude Code stopped.".into());
                    self.messages.push(Message::Error(why.into()));
                }
                self.end_turn();
            }
        }
        self.touch();
        self.follow();
    }

    /// Keeps the newest output in view, unless the user scrolled up to read.
    fn follow(&mut self) {
        if !self.scrolled_up() {
            self.scroll_to_bottom();
        }
    }

    /// Scrolled up from the newest output, more than a little.
    pub fn scrolled_up(&self) -> bool {
        self.scroll.max() - self.scroll.scrolled() >= 48.
    }

    /// To the newest output.
    pub fn scroll_to_bottom(&self) {
        self.scroll.scroll_to(ListOffset { item_ix: usize::MAX, offset_in_item: px(0.) });
    }

    /// No turn running: nothing is waiting on the user any more.
    fn end_turn(&mut self) {
        self.busy = false;
        for message in &mut self.messages {
            match message {
                Message::Tool { approval, .. } => *approval = None,
                Message::Question { request, answer, .. } => {
                    if request.take().is_some() {
                        *answer = Some("Not answered".into());
                    }
                }
                _ => {}
            }
        }
    }

    /// Adds or updates the tool call's card; its index.
    fn merge_tool(&mut self, call: agent::ToolCall) -> usize {
        let existing = self.messages.iter().rposition(|m| matches!(m, Message::Tool { id, .. } if *id == call.id));
        let index = existing.unwrap_or_else(|| {
            self.messages.push(Message::Tool {
                id: call.id.clone(),
                title: SharedString::default(),
                kind: String::new(),
                input: SharedString::default(),
                output: SharedString::default(),
                status: String::new(),
                diff: None,
                parent: None,
                plan: None,
                approval: None,
            });
            self.messages.len() - 1
        });
        if let Message::Tool { title: t, kind: k, input: i, output: o, status: s, diff: d, .. } = &mut self.messages[index] {
            if let Some(title) = call.title {
                *t = title.into();
            }
            if let Some(kind) = call.kind {
                *k = kind;
            }
            if let Some(input) = call.input {
                *i = input.into();
            }
            if let Some(output) = call.output {
                *o = output.into();
            }
            if let Some(status) = call.status {
                *s = status;
            }
            if call.diff.is_some() {
                *d = call.diff;
            }
        }
        if let (Some(parent), Message::Tool { parent: p, .. }) = (call.parent, &mut self.messages[index]) {
            *p = Some(parent);
        }
        if let (Some(plan), Message::Tool { plan: p, .. }) = (call.plan, &mut self.messages[index]) {
            *p = Some(plan);
        }
        index
    }

    /// Takes the pending approval of message `index`, to answer it.
    pub fn take_approval(&mut self, index: usize) -> Option<Approval> {
        match self.messages.get_mut(index) {
            Some(Message::Tool { approval, .. }) => approval.take(),
            _ => None,
        }
    }

    /// Drops message `index` and everything after it, for a retry or an
    /// edit; the session's cursor before it, if it has one.
    pub fn cut(&mut self, index: usize) -> Option<String> {
        let cursor = match self.messages.get(index) {
            Some(Message::User { cursor, .. }) => cursor.clone(),
            _ => None,
        };
        self.messages.truncate(index);
        // Notes are kept by position: the new messages must not inherit them.
        self.bookmarks.retain(|&i| i < index);
        self.busy = false;
        self.touch();
        cursor
    }

    /// A `!` command, run by the drawer rather than Claude: a card for it.
    pub fn push_shell(&mut self, id: String, command: &str) {
        self.messages.push(Message::Tool {
            id,
            title: command.to_string().into(),
            kind: "execute".into(),
            input: SharedString::default(),
            output: SharedString::default(),
            status: "in_progress".into(),
            diff: None,
            parent: None,
            plan: None,
            approval: None,
        });
        self.touch();
        self.scroll_to_bottom();
    }

    /// A `!` command's result, on its card and kept for Claude to see with
    /// the next message, as Claude Code does.
    pub fn finish_shell(&mut self, id: &str, command: &str, output: String, ok: bool) {
        if let Some(Message::Tool { output: o, status, .. }) =
            self.messages.iter_mut().rev().find(|m| matches!(m, Message::Tool { id: i, .. } if i == id))
        {
            *o = output.clone().into();
            *status = if ok { "completed" } else { "failed" }.into();
        }
        let kept: String = output.chars().take(SHELL_CONTEXT_CHARS).collect();
        self.shell_context.push_str(&format!("<bash-input>{command}</bash-input>\n<bash-stdout>{kept}</bash-stdout>\n"));
        self.touch();
        self.follow();
    }

    /// The chat as markdown, for exporting.
    pub fn to_markdown(&self) -> String {
        let mut out = format!("# {}\n", self.title);
        for message in &self.messages {
            out.push('\n');
            match message {
                Message::User { text, files, .. } => {
                    out.push_str(&format!("## You\n\n{text}\n"));
                    for file in files {
                        out.push_str(&format!("\n- {}\n", file.display()));
                    }
                }
                Message::Agent(text) => out.push_str(&format!("## Claude\n\n{text}\n")),
                Message::Thought(text) => {
                    out.push_str(&format!("<details><summary>Thinking</summary>\n\n{text}\n\n</details>\n"))
                }
                Message::Plan(entries) => {
                    for e in entries {
                        out.push_str(&format!("- [{}] {}\n", if e.status == "completed" { "x" } else { " " }, e.content));
                    }
                }
                Message::Tool { title, kind, input, output, plan, .. } => {
                    let title = tool_title(title, kind);
                    out.push_str(&format!("**{title}**\n"));
                    if let Some(plan) = plan {
                        out.push_str(&format!("\n{plan}\n"));
                    }
                    for block in [input, output].into_iter().filter(|b| !b.is_empty() && **b != title) {
                        out.push_str(&format!("\n```\n{block}\n```\n"));
                    }
                }
                Message::Question { form, answer, .. } => {
                    out.push_str(&format!("> {}\n", form.message));
                    if let Some(answer) = answer {
                        out.push_str(&format!(">\n> {answer}\n"));
                    }
                }
                Message::Error(text) => out.push_str(&format!("> **Error:** {text}\n")),
            }
        }
        out
    }

    /// The todo list: the latest plan, Claude Code's or set with `todo`.
    pub fn todo(&self) -> Option<&[agent::PlanEntry]> {
        self.messages.iter().rev().find_map(|m| match m {
            Message::Plan(entries) => Some(entries.as_slice()),
            _ => None,
        })
    }

    pub fn waiting(&self) -> bool {
        self.messages
            .iter()
            .any(|m| matches!(m, Message::Tool { approval: Some(_), .. } | Message::Question { request: Some(_), .. }))
    }

    /// Picks or unpicks `option` of field `field` of question `index`: one
    /// option per field, unless it takes several.
    pub fn pick(&mut self, index: usize, field: usize, option: String) {
        let Some(Message::Question { form, picked, request: Some(_), .. }) = self.messages.get_mut(index) else { return };
        let (Some(spec), Some(picks)) = (form.fields.get(field), picked.get_mut(field)) else { return };
        match picks.iter().position(|p| *p == option) {
            Some(at) => {
                picks.remove(at);
            }
            None if spec.multi => picks.push(option),
            None => *picks = vec![option],
        }
    }

    /// Closes question `index` with the answers picked, and `typed` for its
    /// first free-text field left empty (or None to skip it); what to reply.
    pub fn answer_question(
        &mut self,
        index: usize,
        typed: Option<&str>,
    ) -> Option<(serde_json::Value, Option<serde_json::Map<String, serde_json::Value>>)> {
        let Some(Message::Question { form, picked, answer, request }) = self.messages.get_mut(index) else { return None };
        let request = request.take()?;
        let Some(typed) = typed else {
            *answer = Some("Skipped".into());
            return Some((request, None));
        };
        let mut content = serde_json::Map::new();
        let mut summary = Vec::new();
        let mut typed = Some(typed.trim()).filter(|t| !t.is_empty());
        for (field, picks) in form.fields.iter().zip(picked.iter()) {
            let value = if field.options.is_empty() {
                // Free text: what was typed in the prompt goes in the first one.
                let Some(text) = typed.take() else { continue };
                serde_json::Value::from(text)
            } else if picks.is_empty() {
                continue;
            } else if field.multi {
                serde_json::Value::from(picks.clone())
            } else {
                serde_json::Value::from(picks[0].clone())
            };
            summary.push(match &value {
                serde_json::Value::Array(a) => a.iter().filter_map(|v| v.as_str()).collect::<Vec<_>>().join(", "),
                v => v.as_str().unwrap_or("").to_string(),
            });
            content.insert(field.key.clone(), value);
        }
        *answer = Some(if summary.is_empty() { "No answer".into() } else { summary.join(" · ") });
        Some((request, Some(content)))
    }

    fn touch(&mut self) {
        self.updated = SystemTime::now();
    }

    /// The agent's last words, for a notification.
    pub fn last_answer(&self) -> Option<&str> {
        self.messages.iter().rev().find_map(|m| match m {
            Message::Agent(text) => Some(text.as_ref()),
            _ => None,
        })
    }

    pub fn user_messages(&self) -> usize {
        self.messages.iter().filter(|m| matches!(m, Message::User { .. })).count()
    }
}

/// A tool's title, or its kind when it has none.
pub fn tool_title(title: &SharedString, kind: &str) -> SharedString {
    if title.is_empty() { kind.to_string().into() } else { title.clone() }
}

/// A line of a diff: removed, added, or around the change.
#[derive(Debug, PartialEq)]
pub enum DiffLine {
    Removed(String),
    Added(String),
    Same(String),
}

/// What changed between `old` and `new`, by line: the changed stretch with
/// a line of context either side. One stretch from the first difference to
/// the last, which suits an edit's single hunk.
pub fn diff_lines(diff: &agent::Diff) -> Vec<DiffLine> {
    let old: Vec<&str> = diff.old.lines().collect();
    let new: Vec<&str> = diff.new.lines().collect();
    let prefix = old.iter().zip(&new).take_while(|(a, b)| a == b).count();
    let suffix = old[prefix..].iter().rev().zip(new[prefix..].iter().rev()).take_while(|(a, b)| a == b).count();
    let mut lines = Vec::new();
    if prefix > 0 {
        lines.push(DiffLine::Same(old[prefix - 1].into()));
    }
    lines.extend(old[prefix..old.len() - suffix].iter().map(|l| DiffLine::Removed(l.to_string())));
    lines.extend(new[prefix..new.len() - suffix].iter().map(|l| DiffLine::Added(l.to_string())));
    if suffix > 0 {
        lines.push(DiffLine::Same(old[old.len() - suffix].into()));
    }
    lines
}

/// Images get a thumbnail rather than a file chip.
pub fn is_image(path: &std::path::Path) -> bool {
    let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
    matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "gif" | "webp" | "bmp")
}

/// Sounds get a play button.
/// The most of a `!` command's output passed on to Claude.
const SHELL_CONTEXT_CHARS: usize = 30_000;

/// What the prompt is completing at its caret.
#[derive(Debug, PartialEq)]
pub enum Completing<'a> {
    /// A command or skill: the prompt is "/" and a word.
    Command(&'a str),
    /// A file: the word under the caret starts with "@"; where it starts.
    File { start: usize, query: &'a str },
}

pub fn completing(text: &str, cursor: usize) -> Option<Completing<'_>> {
    if let Some(query) = text.strip_prefix('/').filter(|q| !q.contains(char::is_whitespace)) {
        return Some(Completing::Command(query));
    }
    let before = text.get(..cursor)?;
    let start = before.rfind(char::is_whitespace).map_or(0, |at| at + before[at..].chars().next().map_or(1, char::len_utf8));
    let query = before[start..].strip_prefix('@')?;
    Some(Completing::File { start, query })
}

/// The files best matching `query`: its text in the file's name first, then
/// anywhere in the path; shorter paths first.
pub fn match_files<'a>(files: &'a [String], query: &str, limit: usize) -> Vec<&'a String> {
    let query = query.to_lowercase();
    let mut found: Vec<(bool, bool, usize, &String)> = files
        .iter()
        .filter_map(|path| {
            let lower = path.to_lowercase();
            lower.contains(&query).then(|| {
                let name = lower.rsplit('/').next().unwrap_or(&lower);
                (!name.starts_with(&query), !name.contains(&query), path.len(), path)
            })
        })
        .collect();
    found.sort();
    found.into_iter().take(limit).map(|(.., path)| path).collect()
}

pub fn is_audio(path: &std::path::Path) -> bool {
    let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
    matches!(ext.as_str(), "wav" | "mp3" | "ogg" | "flac" | "m4a" | "opus")
}

pub fn file_name(path: &std::path::Path) -> String {
    path.file_name().map_or_else(|| path.display().to_string(), |n| n.to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;
    use agent::Event::*;

    fn call(id: &str) -> agent::ToolCall {
        agent::ToolCall { id: id.into(), ..Default::default() }
    }

    #[test]
    fn first_message_titles_the_chat_until_the_agent_does() {
        let mut chat = Chat::new(1);
        assert!(chat.send("  ".into()).is_none());
        assert!(chat.send("Why is the fan loud\nsecond line".into()).is_some());
        assert_eq!(chat.title, "Why is the fan loud");
        chat.apply(Title("Loud fan".into()));
        assert_eq!(chat.title, "Loud fan");
        chat.rename("Mine".into());
        chat.apply(Title("Other".into()));
        assert_eq!(chat.title, "Mine");
    }

    #[test]
    fn cursors_replays_plans_and_cuts() {
        let mut chat = Chat::new(1);
        chat.send("one".into());
        chat.apply(Cursor("before:u1".into()));
        chat.apply(ThoughtDelta("hm".into()));
        chat.apply(ThoughtDelta("m".into()));
        let plan = |status: &str| agent::PlanEntry { content: "Read".into(), status: status.into(), ..Default::default() };
        chat.apply(Plan(vec![plan("pending")]));
        chat.apply(Plan(vec![plan("completed")]));
        // A replayed message comes in pieces, each with its id.
        chat.apply(UserText { text: "tw".into(), id: Some("u2".into()) });
        chat.apply(UserText { text: "o".into(), id: Some("u2".into()) });
        let users: Vec<_> = chat
            .messages
            .iter()
            .filter_map(|m| match m {
                Message::User { text, cursor, .. } => Some((text.to_string(), cursor.clone())),
                _ => None,
            })
            .collect();
        assert_eq!(users, [("one".into(), Some("before:u1".into())), ("two".into(), Some("before:u2".into()))]);
        assert!(matches!(&chat.messages[1], Message::Thought(t) if t == "hmm"));
        assert!(matches!(&chat.messages[2], Message::Plan(p) if p[0].status == "completed"));
        assert_eq!(chat.messages.len(), 4);
        chat.bookmarks = vec![1, 3, 4];
        assert_eq!(chat.cut(3), Some("before:u2".into()));
        assert_eq!(chat.bookmarks, [1]);
        assert_eq!(chat.messages.len(), 3);
    }

    #[test]
    fn questions_are_picked_and_answered() {
        let field = |key: &str, options: &[&str], multi| agent::Field {
            key: key.into(),
            options: options.iter().map(|o| (o.to_string(), String::new())).collect(),
            multi,
            ..Default::default()
        };
        let form = agent::Form {
            message: "Which?".into(),
            fields: vec![field("question_0", &["Rust", "Go"], false), field("question_0_custom", &[], false), field("question_1", &["a", "b"], true)],
        };
        let mut chat = Chat::new(1);
        chat.apply(Question { request: serde_json::json!(7), form });
        assert!(chat.waiting());
        chat.pick(0, 0, "Rust".into());
        chat.pick(0, 0, "Go".into());
        chat.pick(0, 2, "a".into());
        chat.pick(0, 2, "b".into());
        let (request, content) = chat.answer_question(0, Some(" note ")).unwrap();
        assert_eq!(request, serde_json::json!(7));
        assert_eq!(
            serde_json::Value::Object(content.unwrap()),
            serde_json::json!({ "question_0": "Go", "question_0_custom": "note", "question_1": ["a", "b"] })
        );
        assert!(!chat.waiting());
        assert!(chat.answer_question(0, None).is_none());
    }

    #[test]
    fn completions_find_commands_and_files() {
        assert_eq!(completing("/rev", 4), Some(Completing::Command("rev")));
        assert_eq!(completing("/review now", 4), None);
        assert_eq!(completing("look at @src/ma", 15), Some(Completing::File { start: 8, query: "src/ma" }));
        assert_eq!(completing("@", 1), Some(Completing::File { start: 0, query: "" }));
        // An address is not a mention: the word must start with "@".
        assert_eq!(completing("mail a@b", 8), None);
        let files: Vec<String> = ["src/main.rs", "docs/domain.md", "src/ui/main_view.rs", "README"].map(String::from).into();
        let found: Vec<&str> = match_files(&files, "main", 10).into_iter().map(|s| s.as_str()).collect();
        // Names starting with it first, then names containing it ("domain").
        assert_eq!(found, ["src/main.rs", "src/ui/main_view.rs", "docs/domain.md"]);
    }

    #[test]
    fn shell_commands_are_kept_for_claude_and_chats_export() {
        let mut chat = Chat::new(1);
        chat.send("hi".into());
        chat.apply(TextDelta("hello".into()));
        chat.push_shell("shell-1".into(), "ls");
        chat.finish_shell("shell-1", "ls", "a\nb".into(), true);
        assert!(chat.shell_context.contains("<bash-input>ls</bash-input>\n<bash-stdout>a\nb</bash-stdout>"));
        assert!(matches!(chat.messages.last(), Some(Message::Tool { status, .. }) if status == "completed"));
        let md = chat.to_markdown();
        assert!(md.contains("## You\n\nhi") && md.contains("## Claude\n\nhello") && md.contains("**ls**"), "{md}");
    }

    #[test]
    fn images_are_told_by_extension() {
        assert!(is_image(std::path::Path::new("/tmp/Shot.PNG")));
        assert!(!is_image(std::path::Path::new("/tmp/song.mp3")));
    }

    #[test]
    fn files_alone_can_be_sent() {
        let mut chat = Chat::new(1);
        chat.files.push("/tmp/shot.png".into());
        let (_, files) = chat.send(String::new()).unwrap();
        assert_eq!(files, vec![PathBuf::from("/tmp/shot.png")]);
        assert_eq!(chat.title, "shot.png");
    }

    #[test]
    fn agent_events_become_messages_and_meta() {
        let mut chat = Chat::new(1);
        chat.busy = true;
        for event in [
            SessionStarted { id: "s1".into() },
            TextDelta("Let me ".into()),
            TextDelta("look.".into()),
            Tool(agent::ToolCall { kind: Some("execute".into()), status: Some("pending".into()), ..call("t1") }),
            Tool(agent::ToolCall { input: Some("ls".into()), ..call("t1") }),
            Tool(agent::ToolCall { output: Some("3 files".into()), status: Some("completed".into()), ..call("t1") }),
            TextDelta("Done.".into()),
            Context { used: 30_000, size: 1_000_000, model: Some("claude-opus-5-5".into()), limits: None },
            TurnDone { stop_reason: "end_turn".into(), input: 100, output: 5 },
            TurnDone { stop_reason: "end_turn".into(), input: 50, output: 7 },
        ] {
            chat.apply(event);
        }
        assert_eq!(chat.session.as_deref(), Some("s1"));
        assert!(!chat.busy);
        assert_eq!((chat.meta.input, chat.meta.output, chat.meta.context), (150, 12, 30_000));
        let shapes: Vec<String> = chat
            .messages
            .iter()
            .map(|m| match m {
                Message::Agent(t) => format!("agent:{t}"),
                Message::Tool { kind, input, output, status, .. } => format!("{kind}:{input}:{output}:{status}"),
                _ => "other".into(),
            })
            .collect();
        assert_eq!(shapes, ["agent:Let me look.", "execute:ls:3 files:completed", "agent:Done."]);
    }

    #[test]
    fn permission_requests_wait_on_their_tool_card() {
        let mut chat = Chat::new(1);
        chat.busy = true;
        chat.apply(Tool(agent::ToolCall { input: Some("sudo -A ls".into()), ..call("t1") }));
        let ask = |id: &str| Permission { request: serde_json::json!(id), tool: call(id), choices: vec![] };
        chat.apply(ask("t1"));
        // A request for a tool call not seen yet gets a card of its own.
        chat.apply(ask("t2"));
        assert_eq!(chat.messages.len(), 2);
        assert!(chat.waiting());
        assert_eq!(chat.take_approval(0).map(|a| a.request), Some(serde_json::json!("t1")));
        assert!(chat.take_approval(0).is_none());
        chat.apply(TurnDone { stop_reason: "cancelled".into(), input: 0, output: 0 });
        assert!(!chat.waiting());
    }

    #[test]
    fn older_saves_still_load() {
        let saved = r#"{"Tool":{"id":"t","name":"Bash","input":"ls","result":"3 files"}}"#;
        let Message::Tool { title, output, .. } = serde_json::from_str(saved).unwrap() else { panic!() };
        assert_eq!((title.as_ref(), output.as_ref()), ("Bash", "3 files"));
    }

    #[test]
    fn diffs_show_the_changed_stretch() {
        let diff = agent::Diff { path: "f".into(), old: "a\nb\nc\nd".into(), new: "a\nB\nc\nd".into() };
        assert_eq!(
            diff_lines(&diff),
            [DiffLine::Same("a".into()), DiffLine::Removed("b".into()), DiffLine::Added("B".into()), DiffLine::Same("c".into())]
        );
        let new_file = agent::Diff { path: "f".into(), old: String::new(), new: "x\ny".into() };
        assert_eq!(diff_lines(&new_file), [DiffLine::Added("x".into()), DiffLine::Added("y".into())]);
    }
}
