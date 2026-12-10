//! A conversation: its messages and the prompt being written. No agent behind
//! it yet; what is sent is only added to the list.

use std::time::{Duration, Instant};

use gpui::{ScrollHandle, SharedString};

use crate::vim::Editor;

/// Titles taken from the first message are cut to this many chars.
const TITLE_CHARS: usize = 32;

pub enum Message {
    User(SharedString),
    Agent(SharedString),
    /// A tool the agent ran.
    Tool { name: SharedString, input: SharedString, result: SharedString },
}

pub struct Chat {
    pub id: usize,
    pub title: SharedString,
    pub messages: Vec<Message>,
    pub editor: Editor,
    pub scroll: ScrollHandle,
    /// Has a tab; closing the tab keeps the chat in history.
    pub open: bool,
    pub updated: Instant,
    /// Renamed, or titled from its first message; either way, kept.
    named: bool,
}

impl Chat {
    pub fn new(id: usize) -> Self {
        Self {
            id,
            title: format!("Chat {id}").into(),
            messages: Vec::new(),
            editor: Editor::default(),
            scroll: ScrollHandle::new(),
            open: true,
            updated: Instant::now(),
            named: false,
        }
    }

    pub fn rename(&mut self, title: String) {
        self.title = title.into();
        self.named = true;
    }

    pub fn send(&mut self, text: String) {
        if !self.named {
            let mut title: String = text.chars().take(TITLE_CHARS).collect();
            if text.chars().count() > TITLE_CHARS {
                title.push('…');
            }
            self.rename(title);
        }
        self.messages.push(Message::User(text.into()));
        self.updated = Instant::now();
        self.scroll.scroll_to_bottom();
    }

    pub fn user_messages(&self) -> usize {
        self.messages.iter().filter(|m| matches!(m, Message::User(_))).count()
    }
}

/// Made-up chats, to show what the drawer looks like with history in it:
/// one open, two closed.
pub fn samples() -> Vec<Chat> {
    let ago = |minutes: u64| {
        Instant::now().checked_sub(Duration::from_secs(minutes * 60)).unwrap_or_else(Instant::now)
    };
    let mut fan = Chat::new(1);
    fan.send("Why is my laptop fan so loud right now?".into());
    fan.messages.extend([
        Message::Tool {
            name: "bash".into(),
            input: "ps -eo pid,comm,%cpu --sort=-%cpu | head -4".into(),
            result: "3 processes".into(),
        },
        Message::Agent(
            "Two things are busy: nix-daemon is building (a rebuild is running) and Chrome \
             has a tab using 85% of one core. The rebuild will finish on its own; want me \
             to find the tab?"
                .into(),
        ),
        Message::User("Yes, which tab?".into()),
        Message::Agent("It's the YouTube tab on workspace 3. I can close it if you like.".into()),
    ]);

    let mut nvim = Chat::new(2);
    nvim.send("Neovim errors on bash files after the update".into());
    nvim.messages.push(Message::Agent(
        "nvim-treesitter's master branch is archived; moving to main fixes it.".into(),
    ));
    nvim.open = false;
    nvim.updated = ago(95);

    let mut zoom = Chat::new(3);
    zoom.send("Make Zoom always open on workspace 7".into());
    zoom.open = false;
    zoom.updated = ago(60 * 26);

    vec![fan, nvim, zoom]
}
