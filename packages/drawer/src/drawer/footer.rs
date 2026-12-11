//! The quiet lines under the composer: context and token use, and what runs
//! besides the conversation, MCP servers included.

use std::{collections::HashSet, time::Duration};

use gpui::{AnyElement, Context, Div, div, prelude::*, rgb};

use super::*;

impl Drawer {
    /// How full the context is, the tokens used, and the plan's limits, in
    /// a quiet line under the composer.
    pub(super) fn usage_line(&self) -> Option<AnyElement> {
        let m = &self.active_chat().meta;
        if m.context_size == 0 {
            return None;
        }
        let fraction = m.context as f32 / m.context_size as f32;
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
        let limits = m.limits.map(|l| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .gap_2()
                .child(ui::meter(l.five_hour as f32, format!("5h {:.0}%", l.five_hour * 100.)))
                .child(ui::meter(l.seven_day as f32, format!("7d {:.0}%", l.seven_day * 100.)))
        });
        Some(
            line()
                .justify_between()
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap_2()
                        .child(context)
                        .child(dot())
                        .child(stat("󰁝", tokens(m.input)))
                        .child(stat("󰁅", tokens(m.output))),
                )
                .children(limits)
                .into_any_element(),
        )
    }

    /// What runs besides the conversation, as Claude Code's status line
    /// shows it: the mode when it is not the default, shells and subagents
    /// at work, and the MCP servers.
    pub(super) fn activity_line(&self) -> Option<AnyElement> {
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
        let mut items: Vec<gpui::Div> = Vec::new();
        if let Some(mode) = mode {
            items.push(item("󰕥", GOLD, format!("{mode} mode on")));
        }
        if shells > 0 {
            items.push(item("󰆍", GOLD, count(shells, "shell")));
        }
        if !subagents.is_empty() {
            items.push(item("󰚩", IRIS, format!("{}: {}", count(subagents.len(), "subagent"), subagents.join(", "))));
        }
        if !self.mcp.is_empty() {
            let connected: Vec<&str> =
                self.mcp.iter().filter(|(_, s)| s.contains("Connected")).map(|(n, _)| mcp_name(n)).collect();
            items.push(item("󰒍", FOAM, connected.join(", ")));
            for (name, status) in self.mcp.iter().filter(|(_, s)| !s.contains("Connected")) {
                let status = if status.contains("auth") { "sign in with /mcp in a terminal" } else { status.as_str() };
                items.push(item("󰒍", GOLD, format!("{}: {status}", mcp_name(name))));
            }
        }
        (!items.is_empty()).then(|| line().children(items).into_any_element())
    }

    /// Checks Claude Code's MCP servers now and every few minutes, for the footer.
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

/// One of the lines, its parts wrapping onto more on a narrow drawer.
fn line() -> Div {
    div().flex().flex_wrap().items_center().gap_x_3().gap_y_1().px_5().pb_2().text_xs()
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
