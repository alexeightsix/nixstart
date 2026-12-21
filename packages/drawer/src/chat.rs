//! A conversation: its messages, the prompt being written, and what the
//! Claude Code session answering it (agent.rs) reports, turned into
//! messages and meta here.

use std::{ops::Range, path::PathBuf, time::SystemTime};

use gpui::{ListAlignment, ListOffset, ListState, SharedString, px};
use ui::ScrollState;
use serde::{Deserialize, Serialize};

use crate::{
    agent,
    widget::{self, Widget},
};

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
    /// Every kind of message, as `kind` names them, `changes` (tool calls
    /// with a diff, a subagent's too), `hidden` (the messages the user hid,
    /// which no other filter shows) and `saved` (`bookmarks`): what the filters
    /// pick from, with `tag:<name>` for each tag.
    pub const KINDS: [&str; 10] = ["user", "agent", "thought", "plan", "question", "tool", "error", "changes", "hidden", "saved"];

    /// A change to a file: a tool call (Edit, Write, or one an agent added
    /// with the `change` action) with a diff.
    pub fn is_change(&self) -> bool {
        matches!(self, Message::Tool { diff: Some(_), .. })
    }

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

/// A quest's stage: its lead asks the user until it understands, then works
/// through its chats, asking nothing, until the spec is met.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Stage {
    Asking,
    Working,
    Done,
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
    /// What the chat has cost at API prices, in USD, and how much of that the
    /// session's own count, which can start over, had at its last turn.
    #[serde(default)]
    pub cost: f64,
    #[serde(default)]
    pub session_cost: f64,
}

/// The session of an agent the chat was switched from, and how many of the
/// chat's messages that agent has seen.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Parked {
    pub agent: agent::Agent,
    pub session: String,
    pub seen: usize,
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
    /// The tab it is in, with others or alone (drawer/layout.rs); 0 for none yet.
    #[serde(default)]
    pub tab: usize,
    #[serde(default)]
    pub pinned: bool,
    pub updated: SystemTime,
    /// Renamed by the user: the agent's own titles no longer apply.
    pub named: bool,
    /// The agent answering it.
    #[serde(default)]
    pub agent: agent::Agent,
    /// The agent's session, to resume after a restart.
    #[serde(default)]
    pub session: Option<String>,
    /// The last line of its agent's host (host.rs) applied here, saved with
    /// the messages it made: where to go on from after a restart.
    #[serde(default)]
    pub host_seq: u64,
    /// The sessions of the agents it was switched from, to go back to.
    #[serde(default)]
    pub parked: Vec<Parked>,
    /// The agent has not seen the messages from here on: they go with the next one.
    #[serde(default)]
    pub unseen: Option<usize>,
    /// The model to start the session on, picked with the agent.
    #[serde(skip)]
    pub model: Option<String>,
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
    /// Its replies are read aloud.
    #[serde(default)]
    pub voice: bool,
    /// Its voice is muted from its tab, until unmuted there.
    #[serde(default)]
    pub muted: bool,
    /// The kinds of message shown (`Message::KINDS`); all of them when empty.
    #[serde(default)]
    pub filter: Vec<String>,
    /// Todo steps the user hid from the sidebar, by their text.
    #[serde(default)]
    pub todo_hidden: Vec<String>,
    /// Messages the user hid, by index: only the Hidden filter shows them.
    #[serde(default)]
    pub hidden: Vec<usize>,
    /// The user's tags on messages: (message index, tag), each pair once.
    #[serde(default)]
    pub tags: Vec<(usize, String)>,
    /// The messages shown when the list was last scrolled to the bottom: those
    /// past it are new to the user ("3 new messages").
    #[serde(skip)]
    pub seen: std::cell::Cell<usize>,
    /// The lists agents put in the sidebar (widget.rs).
    #[serde(default)]
    pub widgets: Vec<Widget>,
    /// The folder it is in, in the chat list; none for most.
    #[serde(default)]
    pub in_folder: Option<String>,
    /// The chat that started it (`new_chat` or `fork` from an agent's `drawer ctl`, which names
    /// its own chat): its related chats, listed under it. None for the user's own chats.
    #[serde(default)]
    pub parent: Option<usize>,
    /// Nothing can be written in it: no prompt, only what its schedule sends.
    #[serde(default)]
    pub read_only: bool,
    /// What it is sent, and when (schedule.rs).
    #[serde(default)]
    pub schedule: Option<crate::schedule::Schedule>,
    /// Each time its schedule sent its message, oldest first (`schedule::RUNS` at most).
    #[serde(default, deserialize_with = "crate::schedule::restored")]
    pub runs: Vec<crate::schedule::Run>,
    /// Where its quest is, if it leads one (drawer/quest.rs).
    #[serde(default)]
    pub quest: Option<Stage>,
    /// Tags for the reply that ends this turn, put on it then.
    #[serde(skip)]
    pub reply_tags: Vec<String>,
    /// The todo list changed since the user's last message: the Stop hook
    /// (`drawer hook stop`) keeps a turn going until it has.
    #[serde(skip)]
    pub todo_turn: bool,
    /// The answer card's state, once the user acted on it (see `card`).
    #[serde(skip)]
    pub answers: Option<crate::answers::Card>,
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
            tab: 0,
            pinned: false,
            updated: SystemTime::now(),
            named: false,
            agent: Default::default(),
            session: None,
            host_seq: 0,
            parked: Vec::new(),
            unseen: None,
            model: None,
            meta: Meta::default(),
            cwd: None,
            commands: Vec::new(),
            load: false,
            shell_context: String::new(),
            bookmarks: Vec::new(),
            vim: true,
            voice: false,
            muted: false,
            quiet: false,
            settings: Vec::new(),
            busy: false,
            unread: false,
            fork_of: None,
            filter: Vec::new(),
            todo_hidden: Vec::new(),
            hidden: Vec::new(),
            tags: Vec::new(),
            seen: Default::default(),
            widgets: Vec::new(),
            in_folder: None,
            parent: None,
            read_only: false,
            schedule: None,
            runs: Vec::new(),
            quest: None,
            reply_tags: Vec::new(),
            todo_turn: false,
            answers: None,
            scroll: new_list(),
        }
    }

    /// The messages drawn as items of the conversation, by index: a
    /// subagent's steps are drawn inside its card instead.
    pub fn shown(&self) -> Vec<usize> {
        let changes = self.filter.iter().any(|k| k == "changes");
        let hidden = self.filter.iter().any(|k| k == "hidden");
        let marked = |i: usize| {
            self.filter.iter().any(|k| match k.strip_prefix("tag:") {
                Some(tag) => self.tags.iter().any(|(at, t)| *at == i && t == tag),
                None => k == "saved" && self.bookmarks.contains(&i),
            })
        };
        let picked = |m: &Message| self.filter.is_empty() || self.filter.iter().any(|k| k == m.kind()) || (changes && m.is_change());
        (0..self.messages.len())
            .filter(|&i| match &self.messages[i] {
                // Hidden ones show under the Hidden filter, and only there.
                _ if self.hidden.contains(&i) => hidden,
                _ if marked(i) => true,
                // The plan shows in the todo sidebar.
                Message::Plan(_) => false,
                // Subagent steps show in their Task card, but their changes with the rest.
                m @ Message::Tool { parent: Some(_), .. } => changes && m.is_change(),
                m => picked(m),
            })
            .collect()
    }

    /// Changes which messages are hidden, saved or tagged (`mark`), keeping
    /// the list's scroll where it is though other messages may show now.
    pub fn remark(&mut self, mark: impl FnOnce(&mut Self)) {
        let old = self.shown();
        mark(self);
        let new = self.shown();
        let head = old.iter().zip(&new).take_while(|(a, b)| a == b).count();
        let tail = old[head..].iter().rev().zip(new[head..].iter().rev()).take_while(|(a, b)| a == b).count();
        // A list not drawn yet has no items to move.
        if self.scroll.item_count() >= old.len() {
            self.scroll.splice(head..old.len() - tail, new.len() - head - tail);
        }
    }

    /// Message `message`'s tags, in the order given.
    pub fn tags_of(&self, message: usize) -> Vec<&str> {
        self.tags.iter().filter(|(at, _)| *at == message).map(|(_, t)| t.as_str()).collect()
    }

    /// Every tag in the chat with how many messages have it, by name.
    pub fn tag_counts(&self) -> std::collections::BTreeMap<&str, usize> {
        let mut counts = std::collections::BTreeMap::new();
        for (_, tag) in &self.tags {
            *counts.entry(tag.as_str()).or_insert(0) += 1;
        }
        counts
    }

    /// Sets message `message`'s tags, the whole of them, from text as typed:
    /// "#bug, follow  up" is "bug" and "follow up".
    pub fn set_tags(&mut self, message: usize, typed: &[String]) {
        self.tags.retain(|(at, _)| *at != message);
        for tag in typed.iter().flat_map(|t| t.split(',')) {
            let tag = tag.split_whitespace().collect::<Vec<_>>().join(" ");
            let pair = (message, tag.trim_start_matches('#').trim().to_string());
            if !pair.1.is_empty() && !self.tags.contains(&pair) {
                self.tags.push(pair);
            }
        }
    }

    /// Adds to message `message`'s tags.
    pub fn add_tags(&mut self, message: usize, typed: &[String]) {
        let own: Vec<String> = self.tags_of(message).into_iter().map(|t| t.to_string()).collect();
        self.set_tags(message, &[own, typed.to_vec()].concat());
    }

    /// The last message Claude wrote, by index.
    pub fn last_reply(&self) -> Option<usize> {
        self.messages.iter().rposition(|m| matches!(m, Message::Agent(_)))
    }

    /// The answer card of the latest reply, when it asks something, its turn
    /// is over and nothing was sent since.
    pub fn card(&self) -> Option<crate::answers::Card> {
        let reply = self.last_reply().filter(|_| !self.busy)?;
        if self.messages[reply..].iter().any(|m| matches!(m, Message::User { .. })) {
            return None;
        }
        match &self.answers {
            Some(card) if card.message == reply => Some(card.clone()),
            _ => match &self.messages[reply] {
                Message::Agent(text) => crate::answers::Card::parse(reply, text),
                _ => None,
            },
        }
    }

    /// The answer card, to change it.
    pub fn card_mut(&mut self) -> Option<&mut crate::answers::Card> {
        self.answers = Some(self.card()?);
        self.answers.as_mut()
    }

    /// The chat's widget `id`.
    pub fn widget(&self, id: &str) -> Option<&Widget> {
        self.widgets.iter().find(|w| w.id == id)
    }

    /// The chat's widget `id`, added if there is none.
    pub fn widget_mut(&mut self, id: &str) -> &mut Widget {
        let at = self.widgets.iter().position(|w| w.id == id).unwrap_or_else(|| {
            // After the plan, unless it says otherwise.
            let order = i32::from(id != widget::PLAN);
            self.widgets.push(Widget { id: id.into(), order, ..Widget::default() });
            self.widgets.len() - 1
        });
        &mut self.widgets[at]
    }

    /// A copy to go another way from, on a copy of the session, to write in
    /// (of a scheduled or read-only chat too): no schedule, so none of its runs.
    pub fn fork(&self) -> Option<Chat> {
        // Chat holds UI handles and so is not Clone; its saved form copies it.
        let mut copy = serde_json::to_value(self).and_then(serde_json::from_value::<Chat>).ok()?;
        copy.rename(format!("{} (fork)", copy.title));
        copy.pinned = false;
        copy.schedule = None;
        copy.read_only = false;
        copy.runs.clear();
        copy.fork_of = copy.session.take();
        copy.updated = SystemTime::now();
        Some(copy)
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
        self.todo_turn = false;
        self.answers = None;
        self.touch();
        self.scroll_to_bottom();
        Some((text, files))
    }

    /// Adds what the agent did to the conversation.
    pub fn apply(&mut self, event: agent::Event) {
        use agent::Event::*;
        match event {
            SessionStarted { id } => {
                // Another session than the one asked for knows nothing of the chat.
                if self.session.as_ref().is_some_and(|asked| *asked != id) && !self.messages.is_empty() {
                    self.unseen = Some(0);
                }
                self.session = Some(id);
                self.load = false;
            }
            Settings(settings) => self.settings = settings,
            // An agent names a chat by its first message, which may be what it was handed (handoff).
            Title(title) if !self.named && !title.starts_with("<conversation") => self.title = title.into(),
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
                self.todo_turn = true;
                widget::keep_ages(&mut entries, self.todo().unwrap_or_default());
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
                // Asked again after a restart (host.rs): the one shown takes its request back.
                let shown = self.messages.iter_mut().rev().find_map(|m| match m {
                    Message::Question { form: f, answer: None, request: r @ None, .. } if *f == form => Some(r),
                    _ => None,
                });
                match shown {
                    Some(slot) => *slot = Some(request),
                    None => {
                        let picked = vec![Vec::new(); form.fields.len()];
                        self.messages.push(Message::Question { form, picked, answer: None, request: Some(request) });
                    }
                }
            }
            Host { seq, events } => {
                for event in events {
                    self.apply(event);
                }
                self.host_seq = seq;
                return;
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
            Cost(so_far) => {
                let before = if so_far < self.meta.session_cost { 0. } else { self.meta.session_cost };
                self.meta.cost += so_far - before;
                self.meta.session_cost = so_far;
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
                    let why = stderr.unwrap_or_else(|| format!("{} stopped.", self.agent.name()));
                    self.messages.push(Message::Error(why.into()));
                }
                self.end_turn();
            }
        }
        self.count_run();
        self.touch();
        self.follow();
    }

    /// Notes a scheduled run, sent (`Running`) or not (`Skipped`, `Failed`).
    pub fn start_run(&mut self, status: crate::schedule::RunStatus) {
        use crate::schedule::{self, Run, RunStatus};
        let now = schedule::now();
        // Sent, yet not working: the agent could not start or take it (the send added the error).
        let status = if status == RunStatus::Running && !self.busy { RunStatus::Failed } else { status };
        // A run is only sent once the last one ended, so one still running was cut off by a restart.
        if !matches!(status, RunStatus::Skipped | RunStatus::NoTokens)
            && let Some(last) = self.current_run().filter(|r| r.status == RunStatus::Running)
        {
            last.status = RunStatus::Lost;
        }
        let from = (self.meta.input, self.meta.output, self.meta.cost);
        // Only a turn ends: one never sent took no time, rather than 0s.
        self.runs.push(Run { at: now, end: None, status, input: 0, output: 0, cost: 0., from, load: Default::default() });
        if self.runs.len() > schedule::RUNS {
            self.runs.remove(0);
        }
    }

    /// The last run owns what the chat used since it was sent: only the
    /// schedule writes to a read-only chat, and the cost can come after the
    /// turn's end.
    // shortcut: a chat made writable again counts what the user sends against its last run.
    fn count_run(&mut self) {
        let (input, output, cost) = (self.meta.input, self.meta.output, self.meta.cost);
        let Some(run) = self.current_run() else { return };
        run.input = input.saturating_sub(run.from.0);
        run.output = output.saturating_sub(run.from.1);
        run.cost = (cost - run.from.2).max(0.);
    }

    /// The last run sent or tried: the skipped ones after it never ran, and it may still be going.
    pub fn current_run(&mut self) -> Option<&mut crate::schedule::Run> {
        use crate::schedule::RunStatus::{NoTokens, Skipped};
        self.runs.iter_mut().rev().find(|r| !matches!(r.status, Skipped | NoTokens))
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
        let failed = matches!(self.messages.last(), Some(Message::Error(_)));
        if let Some(run) = self.current_run().filter(|r| r.status == crate::schedule::RunStatus::Running) {
            run.end = Some(crate::schedule::now());
            run.status = if failed { crate::schedule::RunStatus::Failed } else { crate::schedule::RunStatus::Done };
        }
        let tags = std::mem::take(&mut self.reply_tags);
        if let Some(reply) = self.last_reply() {
            self.add_tags(reply, &tags);
        }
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
            if let Some(more) = call.more {
                *o = format!("{o}{more}").into();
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
        self.answers = None;
        // An agent left earlier that saw what is now gone cannot be gone back to.
        self.parked.retain(|p| p.seen <= index);
        self.unseen = self.unseen.filter(|&from| from < index);
        // Notes are kept by position: the new messages must not inherit them.
        self.bookmarks.retain(|&i| i < index);
        self.hidden.retain(|&i| i < index);
        self.tags.retain(|(i, _)| *i < index);
        self.busy = false;
        self.touch();
        cursor
    }

    /// Hands the chat to `agent`, on `model` if given. Its session so far is
    /// kept, so going back only tells that agent what it missed.
    pub fn switch(&mut self, agent: agent::Agent, model: Option<String>) {
        let seen = self.unseen.unwrap_or(self.messages.len());
        self.parked.retain(|p| p.agent != self.agent);
        if let Some(session) = self.session.take().filter(|_| seen > 0) {
            self.parked.push(Parked { agent: self.agent, session, seen });
        }
        self.agent = agent;
        self.model = model;
        let back = self.parked.iter().position(|p| p.agent == agent).map(|at| self.parked.remove(at));
        let seen = back.as_ref().map_or(0, |p| p.seen);
        self.session = back.map(|p| p.session);
        self.unseen = (seen < self.messages.len()).then_some(seen);
        self.forget_session();
    }

    /// Starts over with a new session that is told the messages kept, for a
    /// session that cannot be rewound to them.
    pub fn restart(&mut self) {
        self.session = None;
        self.unseen = (!self.messages.is_empty()).then_some(0);
        for message in &mut self.messages {
            if let Message::User { cursor, .. } = message {
                *cursor = None;
            }
        }
        self.forget_session();
    }

    /// Drops what the last session said of itself.
    fn forget_session(&mut self) {
        self.settings.clear();
        self.commands.clear();
        self.meta = Meta { input: self.meta.input, output: self.meta.output, cost: self.meta.cost, ..Meta::default() };
    }

    /// The conversation from message `from`, for an agent that was not there:
    /// what was said in full and each tool call on a line, as Pi and the
    /// handoff tools do (an agent's own thinking means nothing to another).
    /// The oldest go first when it is long; `file` has everything.
    pub fn handoff(&self, from: usize, file: &std::path::Path) -> String {
        let lines: Vec<String> = self.messages[from.min(self.messages.len())..]
            .iter()
            .filter_map(|m| match m {
                Message::User { text, files, .. } => {
                    let files: String = files.iter().map(|f| format!("\n[file: {}]", f.display())).collect();
                    Some(format!("User: {text}{files}"))
                }
                Message::Agent(text) => Some(format!("Assistant: {text}")),
                Message::Tool { parent: None, title, kind, input, diff, status, .. } => {
                    let what = match diff {
                        Some(diff) => diff.path.clone(),
                        None => input.lines().next().unwrap_or("").to_string(),
                    };
                    let title = tool_title(title, kind);
                    let what = if what == title { String::new() } else { format!(" {what}") };
                    Some(format!("[tool {title}{what} ({status})]").chars().take(300).collect())
                }
                Message::Question { form, answer: Some(answer), .. } => Some(format!("Assistant asked: {}\nUser answered: {answer}", form.message)),
                _ => None,
            })
            .collect();
        let mut room = HANDOFF_CHARS;
        let kept = lines.iter().rev().take_while(|l| { room = room.saturating_sub(l.len() + 2); room > 0 }).count();
        let cut = lines.len() - kept;
        let cut = if cut > 0 { format!("({cut} earlier entries left out here.)\n\n") } else { String::new() };
        format!(
            "<conversation-so-far>\nThis conversation went on without you, with another agent or in another session. Below is what you \
             missed, oldest first; carry on from it as your own. The files may have changed since: read them before relying on them. \
             The whole conversation, with every tool's output, is in {}.\n\n{cut}{}\n</conversation-so-far>\n",
            file.display(),
            lines[lines.len() - kept..].join("\n\n")
        )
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
                Message::Agent(text) => out.push_str(&format!("## {}\n\n{text}\n", self.agent.name())),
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

    /// The todo list as it stands, for Claude ahead of each message the user
    /// sends, so its idea of the list is never stale (the user edits it too).
    pub fn todo_context(&self) -> String {
        let steps = widget::to_text(self.todo().unwrap_or_default());
        let list = if steps.is_empty() { "(empty)".to_string() } else { steps };
        format!(
            "<drawer-todo>\nYour todo list as it stands now ([x] done, [~] in progress, [ ] to do):\n{list}\n\
             Before anything else, update it with `drawer ctl widget todo --chat {} --patch \"[ ] new step\\n[x] done step\\n[-] dropped step\"`: \
             add what this message asks, mark what is done, drop what no longer applies.\n</drawer-todo>",
            self.id
        )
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

    pub fn touch(&mut self) {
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

/// What changed between `old` and `new`, by line (a longest-common-subsequence
/// diff), with `CONTEXT` unchanged lines around each change and a `⋯` line for
/// those left out between.
pub fn diff_lines(diff: &agent::Diff) -> Vec<DiffLine> {
    const CONTEXT: usize = 1;
    let old: Vec<&str> = diff.old.lines().collect();
    let new: Vec<&str> = diff.new.lines().collect();
    let prefix = old.iter().zip(&new).take_while(|(a, b)| a == b).count();
    let suffix = old[prefix..].iter().rev().zip(new[prefix..].iter().rev()).take_while(|(a, b)| a == b).count();
    let (a, b) = (&old[prefix..old.len() - suffix], &new[prefix..new.len() - suffix]);
    let mut all: Vec<DiffLine> = old[..prefix].iter().map(|l| DiffLine::Same(l.to_string())).collect();
    // shortcut: past ~4M cells the middle shows as one removed-then-added block; use Myers if big rewrites matter.
    if a.len() * b.len() > 4_000_000 {
        all.extend(a.iter().map(|l| DiffLine::Removed(l.to_string())));
        all.extend(b.iter().map(|l| DiffLine::Added(l.to_string())));
    } else {
        // lcs[i][j]: the longest common run of a[i..] and b[j..].
        let mut lcs = vec![vec![0u32; b.len() + 1]; a.len() + 1];
        for i in (0..a.len()).rev() {
            for j in (0..b.len()).rev() {
                lcs[i][j] = if a[i] == b[j] { lcs[i + 1][j + 1] + 1 } else { lcs[i + 1][j].max(lcs[i][j + 1]) };
            }
        }
        let (mut i, mut j) = (0, 0);
        while i < a.len() || j < b.len() {
            if i < a.len() && j < b.len() && a[i] == b[j] {
                all.push(DiffLine::Same(a[i].into()));
                (i, j) = (i + 1, j + 1);
            } else if i < a.len() && (j == b.len() || lcs[i + 1][j] >= lcs[i][j + 1]) {
                all.push(DiffLine::Removed(a[i].into()));
                i += 1;
            } else {
                all.push(DiffLine::Added(b[j].into()));
                j += 1;
            }
        }
    }
    all.extend(old[old.len() - suffix..].iter().map(|l| DiffLine::Same(l.to_string())));
    // Keep the unchanged lines within CONTEXT of a change; a gap between two kept stretches is a ⋯.
    let near = |at: usize| {
        let lo = at.saturating_sub(CONTEXT);
        all[lo..(at + CONTEXT + 1).min(all.len())].iter().any(|l| !matches!(l, DiffLine::Same(_)))
    };
    let keep: Vec<bool> = (0..all.len()).map(|at| !matches!(all[at], DiffLine::Same(_)) || near(at)).collect();
    let mut lines = Vec::new();
    for (at, line) in all.into_iter().enumerate() {
        if keep[at] {
            if at > 0 && !keep[at - 1] && !lines.is_empty() {
                lines.push(DiffLine::Same("⋯".into()));
            }
            lines.push(line);
        }
    }
    lines
}

/// Images get a thumbnail rather than a file chip.
pub fn is_image(path: &std::path::Path) -> bool {
    let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
    matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "gif" | "webp" | "bmp")
}

/// Sounds get a play button.
/// The most of a conversation told to an agent that takes it over, in
/// characters: about 15k tokens.
const HANDOFF_CHARS: usize = 60_000;

/// The most of a `!` command's output passed on to Claude.
const SHELL_CONTEXT_CHARS: usize = 30_000;

/// What the prompt is completing at its caret.
#[derive(Debug, PartialEq)]
pub enum Completing<'a> {
    /// A command or skill: the prompt is "/" and a word.
    Command(&'a str),
    /// A file: the word under the caret starts with "@"; where it starts.
    File { start: usize, query: &'a str },
    /// Another chat, to refer to: the word under the caret starts with the
    /// agent key (">" unless set otherwise); where it starts.
    Agent { start: usize, query: &'a str },
}

/// What the word under the caret asks to complete: a command, a file, or
/// (starting with `agent`) another chat.
pub fn completing(text: &str, cursor: usize, agent: char) -> Option<Completing<'_>> {
    if let Some(query) = text.strip_prefix('/').filter(|q| !q.contains(char::is_whitespace)) {
        return Some(Completing::Command(query));
    }
    let before = text.get(..cursor)?;
    let start = before.rfind(char::is_whitespace).map_or(0, |at| at + before[at..].chars().next().map_or(1, char::len_utf8));
    let word = &before[start..];
    if let Some(query) = word.strip_prefix(agent) {
        return Some(Completing::Agent { start, query });
    }
    let query = word.strip_prefix('@')?;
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

    #[test]
    fn switching_agents_carries_the_conversation() {
        use agent::{Agent, Event::*};
        let file = std::path::Path::new("/tmp/chat.md");
        let mut chat = Chat::new(1);
        chat.send("fix the login".into());
        chat.apply(SessionStarted { id: "c1".into() });
        chat.apply(TextDelta("It is the cookie.".into()));
        chat.switch(Agent::Codex, Some("gpt-6.3-astra".into()));
        // Codex starts with nothing and is told everything.
        assert_eq!((chat.agent, chat.session.clone(), chat.unseen), (Agent::Codex, None, Some(0)));
        let told = chat.handoff(0, file);
        assert!(told.contains("User: fix the login\n\nAssistant: It is the cookie.") && told.contains("/tmp/chat.md"), "{told}");
        // Back before saying anything: Claude missed nothing, Codex keeps no session.
        chat.apply(SessionStarted { id: "x0".into() });
        chat.switch(Agent::Claude, None);
        assert_eq!((chat.session.as_deref(), chat.unseen, chat.parked.len()), (Some("c1"), None, 0));
        // After a turn with Codex, Claude is told only that turn.
        chat.switch(Agent::Codex, None);
        chat.apply(SessionStarted { id: "x1".into() });
        chat.unseen = None;
        chat.send("and the tests?".into());
        chat.switch(Agent::Claude, None);
        assert_eq!((chat.session.as_deref(), chat.unseen), (Some("c1"), Some(2)));
        assert!(!chat.handoff(2, file).contains("fix the login"));
        assert_eq!(chat.parked, [Parked { agent: Agent::Codex, session: "x1".into(), seen: 3 }]);
        // Going back past what Codex saw drops its session.
        chat.cut(2);
        assert!(chat.parked.is_empty() && chat.unseen.is_none());
        // A long one keeps its end.
        chat.apply(TextDelta("x".repeat(HANDOFF_CHARS)));
        chat.send("last".into());
        let told = chat.handoff(0, file);
        assert!(told.contains("User: last") && told.contains("earlier entries left out") && told.len() < HANDOFF_CHARS);
    }

    #[test]
    fn streamed_output_adds_up() {
        let mut chat = Chat::new(1);
        for more in ["a\n", "b\n"] {
            chat.apply(agent::Event::Tool(agent::ToolCall { more: Some(more.into()), ..call("t") }));
        }
        assert!(matches!(&chat.messages[0], Message::Tool { output, .. } if output == "a\nb\n"));
    }

    fn call(id: &str) -> agent::ToolCall {
        agent::ToolCall { id: id.into(), ..Default::default() }
    }

    #[test]
    fn first_message_titles_the_chat_until_the_agent_does() {
        let mut chat = Chat::new(1);
        assert!(chat.send("  ".into()).is_none());
        assert!(chat.send("Why is the fan loud\nsecond line".into()).is_some());
        assert_eq!(chat.title, "Why is the fan loud");
        chat.apply(Title("<conversation-so-far> This conversation went".into()));
        assert!(!chat.title.starts_with('<'));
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
        assert_eq!(completing("/rev", 4, '>'), Some(Completing::Command("rev")));
        assert_eq!(completing("/review now", 4, '>'), None);
        assert_eq!(completing("look at @src/ma", 15, '>'), Some(Completing::File { start: 8, query: "src/ma" }));
        assert_eq!(completing("@", 1, '>'), Some(Completing::File { start: 0, query: "" }));
        // An address is not a mention: the word must start with "@".
        assert_eq!(completing("mail a@b", 8, '>'), None);
        assert_eq!(completing("ask >wor", 8, '>'), Some(Completing::Agent { start: 4, query: "wor" }));
        assert_eq!(completing("ask #wor", 8, '#'), Some(Completing::Agent { start: 4, query: "wor" }));
        assert_eq!(completing("a > b", 5, '>'), None);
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
        // The session counts up, then starts over: both count.
        for so_far in [0.5, 1.25, 0.25] {
            chat.apply(Cost(so_far));
        }
        assert_eq!(chat.meta.cost, 1.5);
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
    fn hidden_messages_show_only_under_their_filter() {
        let mut chat = Chat::new(1);
        for text in ["a", "b", "c"] {
            chat.messages.push(Message::Agent(text.into()));
        }
        chat.hidden = vec![1];
        assert_eq!(chat.shown(), [0, 2]);
        chat.filter = vec!["hidden".into()];
        assert_eq!(chat.shown(), [1]);
        chat.filter = vec!["hidden".into(), "agent".into()];
        assert_eq!(chat.shown(), [0, 1, 2]);
        assert!(chat.todo_context().contains("(empty)"));
    }

    #[test]
    fn saved_and_tagged_messages_have_their_filters() {
        let mut chat = Chat::new(1);
        for text in ["a", "b", "c", "d"] {
            chat.messages.push(Message::Agent(text.into()));
        }
        chat.set_tags(0, &["#bug, follow  up,, bug".into()]);
        chat.set_tags(2, &["bug".into()]);
        assert_eq!(chat.tags_of(0), ["bug", "follow up"]);
        assert_eq!(chat.tag_counts().into_iter().collect::<Vec<_>>(), [("bug", 2), ("follow up", 1)]);
        chat.filter = vec!["tag:bug".into()];
        assert_eq!(chat.shown(), [0, 2]);
        // Filters add up; untagging takes the message out of the list on screen.
        chat.bookmarks = vec![3];
        chat.filter.push("saved".into());
        chat.scroll.reset(3);
        chat.remark(|c| c.set_tags(0, &[]));
        assert_eq!((chat.shown(), chat.scroll.item_count()), (vec![2, 3], 2));
        // Saved with the chat, and dropped with the messages a retry drops.
        let mut back: Chat = serde_json::from_str(&serde_json::to_string(&chat).unwrap()).unwrap();
        assert_eq!(back.tags_of(2), ["bug"]);
        back.cut(2);
        assert!(back.tags.is_empty());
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
        // Two changes far apart in a whole file: each with its context, a ⋯ between.
        let file = agent::Diff { path: "f".into(), old: "a\nb\nc\nd\ne\nf\ng".into(), new: "A\nb\nc\nd\ne\nf\nG".into() };
        let same = |l: &str| DiffLine::Same(l.into());
        assert_eq!(
            diff_lines(&file),
            [DiffLine::Removed("a".into()), DiffLine::Added("A".into()), same("b"), same("⋯"), same("f"), DiffLine::Removed("g".into()), DiffLine::Added("G".into())]
        );
    }

    #[test]
    fn a_scheduled_run_counts_what_its_turn_used() {
        use crate::schedule::RunStatus::*;
        let mut chat = Chat::new(1);
        chat.apply(TurnDone { stop_reason: "end_turn".into(), input: 1_000, output: 100 });
        chat.apply(Cost(2.));
        // Sent (the send makes it busy): it owns what the chat uses from now on, the cost after the turn's end too.
        chat.busy = true;
        chat.start_run(Running);
        // Skipped while it works (twice: a double-click on Run now): the run before still ends, with its tokens.
        chat.start_run(Skipped);
        chat.start_run(Skipped);
        chat.apply(TurnDone { stop_reason: "end_turn".into(), input: 40, output: 4 });
        chat.apply(Cost(2.5));
        let run = &chat.runs[0];
        assert_eq!((run.status, run.input, run.output, run.cost), (Done, 40, 4, 0.5));
        assert!(run.end.is_some_and(|end| end >= run.at));
        assert_eq!((chat.runs[1].status, chat.runs[1].input, chat.runs[1].end, chat.runs[2].status), (Skipped, 0, None, Skipped));
        // One the drawer stopped in the middle of is lost once the next is sent, past a skipped one too.
        chat.busy = true;
        chat.start_run(Running);
        chat.start_run(Skipped);
        chat.start_run(Running);
        assert_eq!(chat.runs[3..].iter().map(|r| r.status).collect::<Vec<_>>(), [Lost, Skipped, Running]);
        // A turn that ends on an error failed.
        chat.apply(Error("overloaded".into()));
        chat.apply(TurnDone { stop_reason: "end_turn".into(), input: 0, output: 0 });
        assert_eq!(chat.runs[5].status, Failed);
        // Sent, but the agent could not start: the send failed it and it is not working, so the run failed.
        chat.start_run(Running);
        assert_eq!((chat.runs[6].status, chat.runs[6].end), (Failed, None));
        // A fork is no scheduled chat: it takes none of the runs, so none of them counts what it uses.
        let mut fork = chat.fork().expect("forks");
        assert!(fork.runs.is_empty());
        fork.apply(TurnDone { stop_reason: "end_turn".into(), input: 9, output: 9 });
        assert!(fork.runs.is_empty());
    }

    #[test]
    fn a_run_going_when_the_drawer_stopped_is_lost_once_restored() {
        use crate::schedule::RunStatus::*;
        let mut chat = Chat::new(1);
        chat.busy = true;
        chat.start_run(Running);
        let restored: Chat = serde_json::from_value(serde_json::to_value(&chat).unwrap()).unwrap();
        assert_eq!(restored.runs[0].status, Lost);
    }
}
