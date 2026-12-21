//! Linear tickets as shared widgets (`linear {ticket}`): `linear:<KEY>`, shown
//! in the chat and filled by a background chat, since only an agent has the
//! Linear MCP tools. One such chat does every refresh; nothing refreshes by
//! itself, only the list's pinned Refresh row (linear.md is what it is told).

use gpui::Context;
use serde_json::{Value, json};

use super::*;

/// What the background chat is sent, each refresh.
const PROMPT: &str = include_str!("linear.md");

/// The title of the background chat that does the refreshes.
const WORKER: &str = "Linear refresh";

impl Drawer {
    /// Shows ticket `ticket` (a key or its URL) in chat `chat` and has it
    /// refreshed; answers the background chat doing it as `chat`.
    pub(super) fn linear(&mut self, chat: usize, ticket: &str, cx: &mut Context<Self>) -> Result<Value, String> {
        let key = ticket_key(ticket).ok_or_else(|| format!("{ticket:?} is not a Linear ticket: give a key like ENG-123, or its URL"))?;
        let id = format!("linear:{key}");
        // The Refresh row says it is on its way; the rest stays until the agent writes it anew.
        let refresh = format!("[~] Refresh | refreshing… | > linear {key} | pinned");
        // Shared, it is made or reused and shown in this chat too.
        self.run(
            Action::widget(chat, &id, |w| {
                w.shared = Some(true);
                w.patch = Some(refresh);
                w.hooks = Some([("add".to_string(), String::new())].into());
            }),
            cx,
        )?;
        // shortcut: found again by its title; renamed, a new one is made. Keep its id in prefs if that bites.
        let worker = match self.chats.iter().find(|c| c.title == WORKER) {
            Some(c) => c.id,
            None => {
                let worker = self.new_chat_behind(false, None);
                self.retitle(worker, WORKER, false);
                worker
            }
        };
        let brief = PROMPT.replace("{key}", &key).replace("{id}", &id);
        self.run(Action::Send { chat: Some(worker), text: Some(brief), files: Vec::new() }, cx)?;
        Ok(json!({ "chat": worker }))
    }
}

/// The key of Linear ticket `ticket`, upper case: `ENG-123` itself, or from its
/// URL (`…/issue/ENG-123/slug`). Only letters, digits and one `-`, as it goes
/// into a prompt and a shell command.
fn ticket_key(ticket: &str) -> Option<String> {
    let ticket = ticket.trim();
    let parts: Vec<&str> = ticket.split(['/', '?', '#']).collect();
    let key = parts.iter().position(|p| *p == "issue").and_then(|i| parts.get(i + 1)).copied().unwrap_or(ticket);
    let (team, number) = key.split_once('-')?;
    let team_ok = team.starts_with(|c: char| c.is_ascii_alphabetic()) && team.chars().all(|c| c.is_ascii_alphanumeric());
    let number_ok = !number.is_empty() && number.chars().all(|c| c.is_ascii_digit());
    (team_ok && number_ok).then(|| key.to_ascii_uppercase())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_ticket_is_its_key_or_its_url() {
        assert_eq!(ticket_key("ENG-123").as_deref(), Some("ENG-123"));
        assert_eq!(ticket_key(" eng-7 ").as_deref(), Some("ENG-7"));
        assert_eq!(ticket_key("https://linear.app/acme-2/issue/ENG-123/fix-the-login").as_deref(), Some("ENG-123"));
        assert_eq!(ticket_key("https://linear.app/acme/issue/OPS2-9?x=1").as_deref(), Some("OPS2-9"));
        for bad in ["", "ENG", "ENG-", "123-4", "ENG-12a", "ENG-1; rm -rf ~", "https://linear.app/acme/project/x"] {
            assert_eq!(ticket_key(bad), None, "{bad}");
        }
    }

    #[test]
    fn the_brief_names_every_blank_it_fills() {
        for blank in ["{key}", "{id}", "> linear {key} | pinned"] {
            assert!(PROMPT.contains(blank), "{blank}");
        }
    }

    #[test]
    fn the_refresh_row_clicks_through_to_linear() {
        let (request, _) = crate::instance::ctl_request(&["linear".into(), "ENG-1".into()]).expect("a lone word is the ticket");
        let linear = Action::Linear { chat: None, ticket: "ENG-1".into() };
        assert_eq!(Request::parse(&request.to_string()), Ok(Request::Action(linear)));
    }
}
