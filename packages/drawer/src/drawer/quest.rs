//! Quests: a chat that leads one, in a folder of the chat list of its own,
//! asks the user until it understands, writes a spec, then works through
//! other chats it files in that folder, asking no one, until the spec is met
//! (quest.md is what it is told). The Stop hook (`drawer hook stop`) keeps a
//! working one going.

use std::path::PathBuf;

use gpui::Context;
use serde_json::Value;

use super::*;
use crate::chat::Stage;

/// What a quest's lead is sent first.
const PROMPT: &str = include_str!("quest.md");

impl Drawer {
    /// A new chat leading a quest about `text`, in a new folder of the chat
    /// list, sent its brief; answers its `chat`.
    pub(super) fn start_quest(&mut self, folder: Option<PathBuf>, text: Option<String>, cx: &mut Context<Self>) -> Result<Value, String> {
        let name = (1..).map(|n| if n == 1 { "Quest".to_string() } else { format!("Quest {n}") }).find(|n| !self.folders().contains(n)).expect("endless");
        let id = self.new_chat(false, folder, cx);
        self.file_chat(id, Some(name.clone()), false, cx);
        self.retitle(id, &name, false);
        let chat = self.chat_mut(id).expect("just made");
        chat.quest = Some(Stage::Asking);
        let cwd = chat.cwd.clone().or_else(|| std::env::var_os("HOME").map(PathBuf::from)).unwrap_or_default();
        let quest = text.filter(|t| !t.trim().is_empty()).unwrap_or_else(|| "not given yet: ask the user what it is first.".into());
        let brief = PROMPT
            .replace("{chat}", &id.to_string())
            .replace("{folder}", &name)
            .replace("{cwd}", &cwd.display().to_string())
            .replace("{quest}", &quest);
        self.run(Action::Send { chat: Some(id), text: Some(brief), files: Vec::new() }, cx)
    }

    /// Chat `id` is in a quest that is working: its own, or that of its
    /// folder or a folder above it (workers may sit in sub-folders).
    fn quest_working(&self, id: usize) -> bool {
        let Some(chat) = self.chat(id) else { return false };
        let leads = |folder: &str| {
            self.chats.iter().any(|c| c.quest == Some(Stage::Working) && c.in_folder.as_deref().is_some_and(|q| super::folders::within(folder, q)))
        };
        chat.quest == Some(Stage::Working) || chat.in_folder.as_deref().is_some_and(leads)
    }

    /// In a working quest no one is asked: chat `id`'s permission request is
    /// allowed, its question skipped. Whether it was.
    pub(super) fn quest_answers(&mut self, id: usize, cx: &mut Context<Self>) -> bool {
        if !self.quest_working(id) {
            return false;
        }
        if let Ok((index, choice)) = self.choice(id, None, None) {
            self.answer(id, index, choice, cx);
            return true;
        }
        if let Ok(index) = self.open_question(id, None) {
            self.reply_question(id, index, None, cx);
            return true;
        }
        false
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_brief_names_every_blank_it_fills() {
        for blank in ["{chat}", "{folder}", "{cwd}", "{quest}"] {
            assert!(super::PROMPT.contains(blank), "{blank}");
        }
        assert!(super::PROMPT.contains("quest_stage --chat {chat} --stage working"));
        assert!(super::PROMPT.contains("quest_stage --chat {chat} --stage done"));
    }
}
