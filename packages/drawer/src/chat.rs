//! A conversation: its messages and the prompt being written. No agent behind
//! it yet; what is sent is only added to the list.

use std::{ops::Range, path::PathBuf, time::SystemTime};

use gpui::{ScrollHandle, SharedString};
use serde::{Deserialize, Serialize};

/// Titles taken from the first message are cut to this many chars.
const TITLE_CHARS: usize = 32;

#[derive(Serialize, Deserialize)]
pub enum Message {
    User { text: SharedString, files: Vec<PathBuf> },
    Agent(SharedString),
    /// A tool the agent ran.
    Tool { name: SharedString, input: SharedString, result: SharedString },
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
            scroll: ScrollHandle::new(),
        }
    }

    pub fn rename(&mut self, title: String) {
        self.title = title.into();
        self.named = true;
    }

    /// Sends the text with the files waiting in `files`. False if there was
    /// nothing to send.
    pub fn send(&mut self, text: String) -> bool {
        let text = text.trim().to_string();
        let files = std::mem::take(&mut self.files);
        if text.is_empty() && files.is_empty() {
            return false;
        }
        if !self.named {
            let first = if text.is_empty() { file_name(&files[0]) } else { text.clone() };
            let line = first.lines().next().unwrap_or("");
            let mut title: String = line.chars().take(TITLE_CHARS).collect();
            if line.chars().count() > TITLE_CHARS {
                title.push('…');
            }
            self.rename(title);
        }
        self.messages.push(Message::User { text: text.into(), files });
        self.updated = SystemTime::now();
        self.scroll.scroll_to_bottom();
        true
    }

    pub fn user_messages(&self) -> usize {
        self.messages.iter().filter(|m| matches!(m, Message::User { .. })).count()
    }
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
        assert!(!chat.send("  ".into()));
        assert!(chat.send("Why is the fan loud\nsecond line".into()));
        assert_eq!(chat.title, "Why is the fan loud");
        chat.send("later".into());
        assert_eq!(chat.title, "Why is the fan loud");
    }

    #[test]
    fn files_alone_can_be_sent() {
        let mut chat = Chat::new(1);
        chat.files.push("/tmp/shot.png".into());
        assert!(chat.send(String::new()));
        assert_eq!(chat.title, "shot.png");
        assert!(chat.files.is_empty());
    }
}
