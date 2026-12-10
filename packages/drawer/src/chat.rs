//! A conversation: its messages and the prompt being written. No agent behind
//! it yet; what is sent is only added to the list.

use gpui::{ScrollHandle, SharedString};

use crate::vim::Editor;

pub enum Message {
    User(SharedString),
    Agent(SharedString),
    /// A tool the agent ran.
    Tool { name: SharedString, input: SharedString, result: SharedString },
}

pub struct Chat {
    pub title: SharedString,
    pub messages: Vec<Message>,
    pub editor: Editor,
    pub scroll: ScrollHandle,
}

impl Chat {
    pub fn new(number: usize) -> Self {
        Self {
            title: format!("Chat {number}").into(),
            messages: Vec::new(),
            editor: Editor::default(),
            scroll: ScrollHandle::new(),
        }
    }

    /// A chat with a made-up conversation, to show what one looks like.
    pub fn sample(number: usize) -> Self {
        let mut chat = Self::new(number);
        chat.messages = vec![
            Message::User("Why is my laptop fan so loud right now?".into()),
            Message::Tool {
                name: "bash".into(),
                input: "ps -eo pid,comm,%cpu --sort=-%cpu | head -4".into(),
                result: "3 processes".into(),
            },
            Message::Agent(
                "Two things are busy: nix-daemon is building (a rebuild is running) and \
                 Chrome has a tab using 85% of one core. The rebuild will finish on its \
                 own; want me to find the tab?"
                    .into(),
            ),
            Message::User("Yes, which tab?".into()),
            Message::Agent("It's the YouTube tab on workspace 3. I can close it if you like.".into()),
        ];
        chat
    }

    pub fn send(&mut self, text: String) {
        self.messages.push(Message::User(text.into()));
        self.scroll.scroll_to_bottom();
    }
}
