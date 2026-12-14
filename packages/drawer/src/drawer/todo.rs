//! The todo list as the user edits it ("I can also edit the plan in real
//! time"): written out as checkbox lines in a Neovim buffer, read back, and
//! what changed sent to the chat's Claude as a prompt (the diff only).

use gpui::Context;

use super::*;
use crate::agent::PlanEntry;

/// Each status as a checkbox.
const MARKS: [(&str, &str); 3] = [("[ ]", "pending"), ("[~]", "in_progress"), ("[x]", "completed")];

/// The list as lines to edit: `- [ ] a step`, `- [~] …` in progress, `- [x] …` done.
pub(super) fn to_text(entries: &[PlanEntry]) -> String {
    let line = |e: &PlanEntry| {
        let mark = MARKS.iter().find(|(_, s)| *s == e.status).map_or("[ ]", |(m, _)| m);
        format!("- {mark} {}", e.content)
    };
    entries.iter().map(line).collect::<Vec<_>>().join("\n")
}

/// The lines read back; one without a checkbox is a pending step.
pub(super) fn from_text(text: &str) -> Vec<PlanEntry> {
    text.lines()
        .filter_map(|line| {
            let line = line.trim();
            let line = line.strip_prefix("- ").or_else(|| line.strip_prefix("* ")).unwrap_or(line).trim();
            let (status, content) = MARKS
                .iter()
                .chain(&[("[X]", "completed")])
                .find_map(|(m, s)| line.strip_prefix(m).map(|rest| (*s, rest.trim())))
                .unwrap_or(("pending", line));
            (!content.is_empty()).then(|| PlanEntry { content: content.into(), status: status.into(), ..Default::default() })
        })
        .collect()
}

/// What changed from `old` to `new`, a line each; none if nothing did. A
/// step whose words changed is one removed and one added.
pub(super) fn diff(old: &[PlanEntry], new: &[PlanEntry]) -> Vec<String> {
    let status = |s: &str| s.replace('_', " ");
    let mut changes = Vec::new();
    for e in new {
        match old.iter().find(|o| o.content == e.content) {
            None => changes.push(format!("+ added: {} ({})", e.content, status(&e.status))),
            Some(o) if o.status != e.status => {
                changes.push(format!("~ {}: {} → {}", e.content, status(&o.status), status(&e.status)))
            }
            _ => {}
        }
    }
    for o in old.iter().filter(|o| !new.iter().any(|e| e.content == o.content)) {
        changes.push(format!("- removed: {}", o.content));
    }
    changes
}

impl Drawer {
    /// Opens chat `id`'s todo list for editing, in its sidebar.
    pub(super) fn start_todo_edit(&mut self, id: usize, cx: &mut Context<Self>) {
        self.focus_chat(id, cx);
        let text = self.chat(id).and_then(Chat::todo).map(to_text).unwrap_or_default();
        let how = Editing { insert: true, single_line: false, cancels: true, vim: self.vim(id) };
        self.nvim.open(TODO, Some(&text), how);
        self.todo_edit = Some((id, Prompt { cursor: text.len(), text, ..Prompt::default() }));
        self.todo_collapsed = false;
        cx.notify();
    }

    /// Leaves the editor, saving `text` if given (Ctrl+Enter) or not (Esc).
    pub(super) fn finish_todo_edit(&mut self, text: Option<String>, cx: &mut Context<Self>) {
        let Some((id, _)) = self.todo_edit.take() else { return };
        self.inserting = true;
        self.show_buffer(self.active);
        if let Some(text) = text
            && let Err(e) = self.edit_todo(id, from_text(&text), cx)
        {
            eprintln!("drawer: {e}");
        }
        cx.notify();
    }

    /// Sets chat `id`'s todo list as the user, and sends Claude what changed.
    pub(super) fn edit_todo(&mut self, id: usize, items: Vec<PlanEntry>, cx: &mut Context<Self>) -> Result<(), String> {
        let old = self.chat(id).ok_or(format!("no chat {id}"))?.todo().map(<[_]>::to_vec).unwrap_or_default();
        let changes = diff(&old, &items);
        if changes.is_empty() {
            return Ok(());
        }
        if let Some(chat) = self.chat_mut(id) {
            chat.apply(agent::Event::Plan(items));
        }
        let text = format!(
            "I changed your todo list (only the changes):\n{}\nWork from the list as it is now, and keep these changes when you next set it with `drawer ctl todo`.",
            changes.join("\n")
        );
        self.run(Action::Send { chat: Some(id), text: Some(text), files: Vec::new() }, cx).map(|_| ())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(content: &str, status: &str) -> PlanEntry {
        PlanEntry { content: content.into(), status: status.into(), ..Default::default() }
    }

    #[test]
    fn the_list_round_trips_through_text() {
        let list = vec![entry("Read", "completed"), entry("Write", "in_progress"), entry("Test", "pending")];
        assert_eq!(from_text(&to_text(&list)), list);
        assert_eq!(from_text("Plain step\n\n* [X] Done"), vec![entry("Plain step", "pending"), entry("Done", "completed")]);
    }

    #[test]
    fn only_the_changes_are_told() {
        let old = vec![entry("Read", "pending"), entry("Write", "pending")];
        let new = vec![entry("Read", "completed"), entry("Deploy", "pending")];
        assert_eq!(diff(&old, &new), ["~ Read: pending → completed", "+ added: Deploy (pending)", "- removed: Write"]);
        assert!(diff(&old, &old).is_empty());
    }
}
