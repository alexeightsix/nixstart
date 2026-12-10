//! A conversation: its messages, the prompt being written, and the Claude
//! Code session answering it (agent.rs), whose events become messages here.

use std::{ops::Range, path::PathBuf, time::SystemTime};

use gpui::{ScrollHandle, SharedString};
use serde::{Deserialize, Serialize};

use crate::agent;

/// Titles taken from the first message are cut to this many chars.
const TITLE_CHARS: usize = 32;

#[derive(Serialize, Deserialize)]
pub enum Message {
    User { text: SharedString, files: Vec<PathBuf> },
    Agent(SharedString),
    /// A tool the agent ran; `result` stays empty until it finishes.
    Tool {
        #[serde(default)]
        id: String,
        name: SharedString,
        input: SharedString,
        result: SharedString,
        /// The agent's request to run it, while it waits on the user.
        #[serde(skip)]
        approval: Option<Approval>,
    },
    /// Something went wrong: the agent could not start, or a turn failed.
    Error(SharedString),
}

/// A pending permission request: what `agent::Session::answer` needs.
pub struct Approval {
    pub request_id: String,
    pub input: serde_json::Value,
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
    /// Renamed, or titled from its first message; either way, kept.
    named: bool,
    /// The Claude Code session, to resume after a restart.
    #[serde(default)]
    pub session: Option<String>,
    /// The model, the context as of the last turn, and the tokens used by
    /// every turn so far.
    #[serde(default)]
    pub usage: Option<agent::Usage>,
    /// The agent is answering.
    #[serde(skip)]
    pub busy: bool,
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
            usage: None,
            busy: false,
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
        if !self.named {
            let first = if text.is_empty() { file_name(&files[0]) } else { text.clone() };
            let line = first.lines().next().unwrap_or("");
            let mut title: String = line.chars().take(TITLE_CHARS).collect();
            if line.chars().count() > TITLE_CHARS {
                title.push('…');
            }
            self.rename(title);
        }
        self.messages.push(Message::User { text: text.clone().into(), files: files.clone() });
        self.touch();
        Some((text, files))
    }

    /// Adds what the agent did to the conversation.
    pub fn apply(&mut self, event: agent::Event) {
        use agent::Event::*;
        match event {
            SessionStarted { id } => self.session = Some(id),
            TextDelta(delta) => match self.messages.last_mut() {
                Some(Message::Agent(text)) => *text = format!("{text}{delta}").into(),
                _ => self.messages.push(Message::Agent(delta.into())),
            },
            ToolUse { id, name, input_summary } => self.messages.push(Message::Tool {
                id,
                name: name.into(),
                input: input_summary.into(),
                result: SharedString::default(),
                approval: None,
            }),
            Permission { request_id, tool_use_id, tool, summary, input } => {
                let approval = Some(Approval { request_id, input });
                match self.tool_mut(&tool_use_id) {
                    Some((_, pending)) => *pending = approval,
                    // Asked before its tool call arrived: show it on a card of its own.
                    None => self.messages.push(Message::Tool {
                        id: tool_use_id,
                        name: tool.into(),
                        input: summary.into(),
                        result: SharedString::default(),
                        approval,
                    }),
                }
            }
            ToolResult { id, summary, is_error } => {
                if let Some((result, approval)) = self.tool_mut(&id) {
                    *result = if is_error { format!("✗ {summary}") } else { summary }.into();
                    *approval = None;
                }
            }
            TurnDone { usage, .. } => {
                self.busy = false;
                if let Some(turn) = usage {
                    let (input, output) = self.usage.as_ref().map_or((0, 0), |u| (u.input, u.output));
                    self.usage = Some(agent::Usage { input: input + turn.input, output: output + turn.output, ..turn });
                }
            }
            Error(error) => self.messages.push(Message::Error(error.into())),
            Exited { stderr } => {
                self.busy = false;
                if let Some(stderr) = stderr.filter(|e| !e.trim().is_empty()) {
                    self.messages.push(Message::Error(stderr.trim().to_string().into()));
                }
            }
        }
        self.touch();
    }

    /// The result and pending approval of the tool call `id`.
    fn tool_mut(&mut self, id: &str) -> Option<(&mut SharedString, &mut Option<Approval>)> {
        self.messages.iter_mut().rev().find_map(|m| match m {
            Message::Tool { id: tool, result, approval, .. } if tool == id => Some((result, approval)),
            _ => None,
        })
    }

    /// Takes the pending approval of message `index`, to answer it.
    pub fn take_approval(&mut self, index: usize) -> Option<Approval> {
        match self.messages.get_mut(index) {
            Some(Message::Tool { approval, .. }) => approval.take(),
            _ => None,
        }
    }

    fn touch(&mut self) {
        self.updated = SystemTime::now();
        self.scroll.scroll_to_bottom();
    }

    pub fn user_messages(&self) -> usize {
        self.messages.iter().filter(|m| matches!(m, Message::User { .. })).count()
    }
}

/// Images get a thumbnail rather than a file chip.
pub fn is_image(path: &std::path::Path) -> bool {
    let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
    matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "gif" | "webp" | "bmp")
}

pub fn file_name(path: &std::path::Path) -> String {
    path.file_name().map_or_else(|| path.display().to_string(), |n| n.to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn first_message_titles_the_chat() {
        let mut chat = Chat::new(1);
        assert!(chat.send("  ".into()).is_none());
        assert!(chat.send("Why is the fan loud\nsecond line".into()).is_some());
        assert_eq!(chat.title, "Why is the fan loud");
        chat.send("later".into());
        assert_eq!(chat.title, "Why is the fan loud");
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
        assert!(chat.files.is_empty());
    }

    #[test]
    fn agent_events_become_messages() {
        use agent::Event::*;
        let mut chat = Chat::new(1);
        chat.busy = true;
        for event in [
            SessionStarted { id: "s1".into() },
            TextDelta("Let me ".into()),
            TextDelta("look.".into()),
            ToolUse { id: "t1".into(), name: "Bash".into(), input_summary: "ls".into() },
            ToolResult { id: "t1".into(), summary: "3 files".into(), is_error: false },
            TextDelta("Done.".into()),
            TurnDone { is_error: false, usage: Some(agent::Usage { output: 5, ..Default::default() }) },
            TurnDone { is_error: false, usage: Some(agent::Usage { output: 7, ..Default::default() }) },
        ] {
            chat.apply(event);
        }
        assert_eq!(chat.session.as_deref(), Some("s1"));
        assert!(!chat.busy);
        assert_eq!(chat.usage.as_ref().map(|u| u.output), Some(12));
        let shapes: Vec<String> = chat
            .messages
            .iter()
            .map(|m| match m {
                Message::Agent(t) => format!("agent:{t}"),
                Message::Tool { result, .. } => format!("tool:{result}"),
                _ => "other".into(),
            })
            .collect();
        assert_eq!(shapes, ["agent:Let me look.", "tool:3 files", "agent:Done."]);
    }

    #[test]
    fn permission_requests_wait_on_their_tool_card() {
        use agent::Event::*;
        let mut chat = Chat::new(1);
        chat.apply(ToolUse { id: "t1".into(), name: "Bash".into(), input_summary: "sudo -A ls".into() });
        let ask = |id: &str| Permission {
            request_id: format!("r-{id}"),
            tool_use_id: id.into(),
            tool: "Bash".into(),
            summary: "x".into(),
            input: serde_json::json!({}),
        };
        chat.apply(ask("t1"));
        // A request for a tool call not seen yet gets a card of its own.
        chat.apply(ask("t2"));
        assert_eq!(chat.messages.len(), 2);
        assert_eq!(chat.take_approval(0).map(|a| a.request_id).as_deref(), Some("r-t1"));
        assert!(chat.take_approval(0).is_none());
        chat.apply(ToolResult { id: "t2".into(), summary: "denied".into(), is_error: true });
        assert!(chat.take_approval(1).is_none());
    }
}
