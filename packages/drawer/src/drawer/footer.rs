//! The quiet lines under the composer: context and token use, and what runs
//! besides the conversation, MCP servers included.

use std::{collections::HashSet, time::Duration};

use gpui::{AnyElement, Context, Div, SharedString, div, prelude::*, rgb};

use super::*;

impl Drawer {
    /// How full the context is, the tokens used, and the plan's limits, in
    /// a quiet line under the composer; at its end the usage page's button,
    /// lit while the page is open (the line stays under it there, to close it).
    pub(super) fn usage_line(&self, cx: &mut Context<Self>) -> AnyElement {
        let m = &self.active_chat().meta;
        let fraction = m.context as f32 / m.context_size.max(1) as f32;
        let dot = || div().text_color(white(0x24)).child("·");
        let stat = |icon: &'static str, value: String| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .gap_1()
                .child(div().font_family(MONO).text_color(rgb(MUTED)).child(icon))
                .child(div().text_color(rgb(SUBTLE)).child(value))
        };
        let context = div()
            .flex()
            .flex_none()
            .items_center()
            .gap_1p5()
            .child(ui::meter(fraction, format!("{:.0}%", fraction * 100.)))
            .child(div().text_color(rgb(MUTED)).child(format!("of {}", tokens(m.context_size))));
        let limits = div()
            .ml_auto()
            .flex()
            .flex_none()
            .items_center()
            .gap_2()
            .when_some(m.limits, |d, l| {
                d.child(ui::meter(l.five_hour as f32, format!("5h {:.0}%", l.five_hour * 100.)))
                    .child(ui::meter(l.seven_day as f32, format!("7d {:.0}%", l.seven_day * 100.)))
            })
            .child(ui::icon_toggle("usage", "󰄨", self.view == View::Usage).tip("Usage").on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::ToggleUsage, cx))));
        // A chat that has not answered yet has no context to show: the limits and the button alone.
        line()
            .when(m.context_size > 0, |l| {
                l.child(
                    div()
                        .flex()
                        .items_center()
                        .gap_2()
                        .child(context)
                        .child(dot())
                        .child(stat("󰁝", tokens(m.input)))
                        .child(stat("󰁅", tokens(m.output)))
                        // What Claude Code counts it at, at API prices: a subscription is not billed it.
                        .when(m.cost > 0., |d| d.child(dot()).child(stat("󰇁", format!("{:.2} API", m.cost)))),
                )
            })
            .child(limits)
            .into_any_element()
    }

    /// What runs besides the conversation, as Claude Code's status line
    /// shows it: the mode when it is not the default, shells and subagents
    /// at work, and the MCP servers.
    pub(super) fn activity_line(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let chat = self.active_chat();
        let running = |status: &str| matches!(status, "pending" | "in_progress");
        let parents: HashSet<&str> = chat
            .messages
            .iter()
            .filter_map(|m| match m {
                Message::Tool { parent: Some(p), .. } => Some(p.as_str()),
                _ => None,
            })
            .collect();
        let mut subagents = Vec::new();
        let mut shells = 0;
        for m in &chat.messages {
            if let Message::Tool { id, title, kind, status, parent: None, .. } = m
                && running(status)
            {
                if kind == "think" || parents.contains(id.as_str()) {
                    subagents.push(title.to_string());
                } else if kind == "execute" {
                    shells += 1;
                }
            }
        }
        let mode = chat
            .settings
            .iter()
            .find(|s| s.id == "mode" && s.current != "default")
            .and_then(|s| s.options.iter().find(|(v, _)| *v == s.current).map(|(_, name)| name.clone()));
        let item = |icon: &'static str, color: u32, text: String| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .gap_1p5()
                .child(div().font_family(MONO).text_color(rgb(color)).child(icon))
                .child(div().text_color(rgb(SUBTLE)).child(text))
        };
        let mut items: Vec<AnyElement> = Vec::new();
        if let Some(mode) = mode {
            items.push(item("󰕥", GOLD, format!("{mode} mode on")).into_any_element());
        }
        if shells > 0 {
            items.push(item("󰆍", GOLD, count(shells, "shell")).into_any_element());
        }
        if !subagents.is_empty() {
            items.push(
                item("󰚩", IRIS, format!("{}: {}", count(subagents.len(), "subagent"), subagents.join(", ")))
                    .into_any_element(),
            );
        }
        // The first server and a count; a click lists them all.
        if let Some((first, _)) = self.mcp.first().filter(|_| chat.agent == agent::Agent::Claude) {
            let more = self.mcp.len() - 1;
            let text = if more == 0 { mcp_name(first).to_string() } else { format!("{}, +{more} more", mcp_name(first)) };
            let trouble = self.mcp.iter().any(|(_, s)| !connected(s));
            items.push(
                item("󰒍", if trouble { GOLD } else { FOAM }, text)
                    .id("mcp")
                    .cursor_pointer()
                    .hover(|d| d.opacity(0.8))
                    .on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::ToggleFooterMenu { menu: FooterMenu::Mcp }, cx)))
                    .into_any_element(),
            );
        }
        // The skills loaded into new chats; a click lists them all, to change.
        items.push(
            item("󱁤", IRIS, count(self.skills.len(), "skill"))
                .id("skills")
                .cursor_pointer()
                .hover(|d| d.opacity(0.8))
                .on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::ToggleFooterMenu { menu: FooterMenu::Skills }, cx)))
                .into_any_element(),
        );
        let notes = notes(chat).len();
        if notes > 0 {
            items.push(
                item("󰃀", IRIS, format!("{notes} saved"))
                    .id("notes")
                    .cursor_pointer()
                    .hover(|d| d.opacity(0.8))
                    .on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::ToggleFooterMenu { menu: FooterMenu::Notes }, cx)))
                    .into_any_element(),
            );
        }
        (!items.is_empty()).then(|| line().children(items).into_any_element())
    }

    /// The footer's open list: every MCP server and how it is, or the
    /// chat's notes, each going to its message.
    pub(super) fn footer_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        match self.footer_menu? {
            FooterMenu::Mcp => {
                let done = Self::act(cx, Action::CloseMenus);
                let items = self
                    .mcp
                    .iter()
                    .map(|(name, status)| {
                        let label = match status.as_str() {
                            s if connected(s) => mcp_name(name).to_string(),
                            s if s.contains("auth") => format!("{}: sign in with /mcp in a terminal", mcp_name(name)),
                            s => format!("{}: {s}", mcp_name(name)),
                        };
                        (SharedString::from(label), connected(status), done.clone())
                    })
                    .collect();
                Some(ui::menu("MCP servers (󰄬 connected)", items).into_any_element())
            }
            FooterMenu::Notes => {
                let chat = self.active_chat();
                let items = notes(chat)
                    .into_iter()
                    .map(|i| {
                        let text = super::search::copy_text(&chat.messages[i]);
                        let first = text.lines().find(|l| !l.trim().is_empty()).unwrap_or("").trim();
                        let label: String = first.chars().take(90).collect();
                        // Picking a message closes the list.
                        let go = Self::act(cx, Action::Focus { message: Some(i) });
                        (SharedString::from(label), false, go)
                    })
                    .collect();
                Some(ui::menu("Notes  ·  b on a message adds or removes one", items).into_any_element())
            }
            FooterMenu::Skills => {
                // shortcut: reads ~/.claude/skills on each render while open; cache it if that shows.
                let items = super::session::skills()
                    .into_iter()
                    .map(|s| {
                        let loaded = self.skills.contains(&s.name);
                        let toggle = Self::act(cx, Action::Skill { name: s.name.clone(), loaded: !loaded });
                        (SharedString::from(s.name), loaded, toggle)
                    })
                    .collect();
                Some(ui::menu("Skills in new chats' prompts (󰄬 loaded)", items).into_any_element())
            }
        }
    }

    pub(super) fn watch_mcp(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            loop {
                let listed = cx
                    .background_executor()
                    .spawn(async {
                        let out = std::process::Command::new("claude")
                            .args(["mcp", "list"])
                            .env_remove("ANTHROPIC_API_KEY")
                            .stdin(std::process::Stdio::null())
                            .output();
                        out.map(|o| mcp_servers(&String::from_utf8_lossy(&o.stdout))).unwrap_or_default()
                    })
                    .await;
                if this
                    .update(cx, |d, cx| {
                        d.mcp = listed;
                        cx.notify();
                    })
                    .is_err()
                {
                    break;
                }
                cx.background_executor().timer(MCP_CHECK).await;
            }
        })
        .detach();
    }
}

/// A chat's bookmarked messages that still exist, in order: its notes.
pub(super) fn notes(chat: &Chat) -> Vec<usize> {
    let mut notes: Vec<usize> = chat.bookmarks.iter().copied().filter(|&i| i < chat.messages.len()).collect();
    notes.sort();
    notes
}

/// One of the lines, its parts wrapping onto more on a narrow drawer.
fn line() -> Div {
    div().flex().flex_wrap().items_center().gap_x_3().gap_y_1().px_5().pb_2().text_xs()
}

fn connected(status: &str) -> bool {
    status.contains("Connected")
}

/// How often the MCP servers' state is checked again.
const MCP_CHECK: Duration = Duration::from_secs(300);

/// `claude mcp list`'s servers: "name: target - ✔ Connected" lines.
fn mcp_servers(listing: &str) -> Vec<(String, String)> {
    listing
        .lines()
        .filter_map(|line| {
            let (server, status) = line.rsplit_once(" - ")?;
            let (name, _) = server.split_once(": ")?;
            let status = status.trim_start_matches(|c: char| !c.is_alphanumeric()).to_string();
            Some((name.to_string(), status))
        })
        .collect()
}

/// A server's name as the footer shows it: "claude.ai Gmail" is "Gmail",
/// "plugin:figma:figma" is "figma".
fn mcp_name(name: &str) -> &str {
    let name = name.strip_prefix("claude.ai ").unwrap_or(name);
    name.rsplit(':').next().unwrap_or(name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mcp_servers_are_read_from_claude() {
        let listing = "Checking MCP server health…\n\nclaude.ai Gmail: https://g/mcp - ✔ Connected\nplugin:figma:figma: https://f/mcp (HTTP) - ! Needs authentication\nchrome-devtools: npx -y chrome-devtools-mcp@latest - ✗ Failed to connect\n";
        let servers = mcp_servers(listing);
        assert_eq!(
            servers,
            [
                ("claude.ai Gmail".to_string(), "Connected".to_string()),
                ("plugin:figma:figma".into(), "Needs authentication".into()),
                ("chrome-devtools".into(), "Failed to connect".into()),
            ]
        );
        assert_eq!(servers.iter().map(|(n, _)| mcp_name(n)).collect::<Vec<_>>(), ["Gmail", "figma", "chrome-devtools"]);
    }
}
