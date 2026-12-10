//! A conversation: its messages, the prompt being written, and what the
//! Claude Code session answering it (agent.rs) reports, turned into
//! messages and meta here.

use std::{ops::Range, path::PathBuf, time::SystemTime};

use gpui::{ScrollHandle, SharedString};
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
        /// The agent asking to run it, while it waits on the user.
        #[serde(skip)]
        approval: Option<Approval>,
    },
    /// Something went wrong: the agent could not start, or a turn failed.
    Error(SharedString),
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
    #[serde(skip)]
    pub scroll: ScrollHandle,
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
            settings: Vec::new(),
            busy: false,
            unread: false,
            fork_of: None,
            scroll: ScrollHandle::new(),
        }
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
        self.scroll.scroll_to_bottom();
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
            Plan(entries) => {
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
        let below = f32::from(self.scroll.max_offset().height) + f32::from(self.scroll.offset().y);
        if below < 48. {
            self.scroll.scroll_to_bottom();
        }
    }

    /// No turn running: nothing is waiting on the user any more.
    fn end_turn(&mut self) {
        self.busy = false;
        for message in &mut self.messages {
            if let Message::Tool { approval, .. } = message {
                *approval = None;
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
        self.busy = false;
        self.touch();
        cursor
    }

    pub fn waiting(&self) -> bool {
        self.messages.iter().any(|m| matches!(m, Message::Tool { approval: Some(_), .. }))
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
        let plan = |status: &str| agent::PlanEntry { content: "Read".into(), status: status.into() };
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
        assert_eq!(chat.cut(3), Some("before:u2".into()));
        assert_eq!(chat.messages.len(), 3);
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
