//! The chat on screen: its messages, each mapped onto a ui component.

use std::collections::HashMap;

use gpui::{AnyElement, ClipboardItem, Context, SharedString, div, prelude::*, px};

use super::footer::notes;
use super::*;

impl Drawer {
    pub(super) fn conversation(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let chat = self.active_chat();
        let id = chat.id;
        let this = cx.weak_entity();
        let selection = self.selection.clone();
        // A subagent's tool calls are listed in its Task card, not on their own.
        let mut steps: HashMap<&str, Vec<(&'static str, SharedString, bool)>> = HashMap::new();
        for m in &chat.messages {
            if let Message::Tool { parent: Some(parent), title, kind, status, .. } = m {
                let title = chat::tool_title(title, kind);
                steps.entry(parent.as_str()).or_default().push((tool_glyph(kind), title, status == "failed"));
            }
        }
        let bookmarked = notes(chat);
        let on_link: ui::OnLink = Self::on_value(&this, |d, url: String, cx| match chat_link(&url) {
            Some(chat) => d.dispatch(Action::Open { chat }, cx),
            None => cx.open_url(&url),
        });
        let messages = chat.shown().into_iter().map(|i| (i, &chat.messages[i]));
        let messages = messages.map(|(i, m)| {
            // A block of text the mouse can select: a press starts a selection, a drag extends it.
            let selectable = |block: usize, text: SharedString, styles, links| -> AnyElement {
                let pressed = text.clone();
                let on_press = Self::on_value(&this, move |d, at, cx| {
                    let text = pressed.clone();
                    d.selection = Some(Selection { message: i, block, anchor: at, head: at, text });
                    d.context = None;
                    cx.notify();
                });
                let on_drag = Self::on_value(&this, move |d, at, cx| {
                    if let Some(s) = d.selection.as_mut().filter(|s| (s.message, s.block) == (i, block)) {
                        s.head = at;
                        cx.notify();
                    }
                });
                let selected = selection.as_ref().filter(|s| (s.message, s.block) == (i, block)).map(Selection::range);
                ui::SelectableText::new(("text", i * 1000 + block), text, on_press, on_drag)
                    .styles(styles)
                    .links(links)
                    .on_link(on_link.clone())
                    .selected(selected)
                    .into_any_element()
            };
            let plain = |text: &SharedString| selectable(0, text.clone(), Vec::new(), Vec::new());
            let rich = |text: &SharedString| {
                let blocks = self.markdown.get(text, || markdown::parse(text));
                let copy_code = |code: String| -> ui::OnClick {
                    Rc::new(move |_, cx: &mut App| cx.write_to_clipboard(ClipboardItem::new_string(code.clone())))
                };
                ui::markdown(&blocks, &selectable, &copy_code).into_any_element()
            };
            let choices = match m {
                Message::Tool { approval: Some(approval), .. } => approval
                    .choices
                    .iter()
                    .enumerate()
                    .map(|(n, c)| {
                        let choice = Some(action::Choice::Id(c.id.clone()));
                        let answer = Self::act(cx, Action::Answer { chat: Some(id), message: Some(i), choice });
                        // The number answers it from the keyboard.
                        (format!("{}  {}", n + 1, c.name), c.kind == "allow_once", answer)
                    })
                    .collect(),
                _ => Vec::new(),
            };
            let found = self.search.as_ref().map_or(None, |s| {
                s.matches.contains(&i).then_some(s.matches.get(s.current) == Some(&i))
            });
            let on_menu = Self::on_value(&this, move |d, at, cx| {
                d.context = Some((at, MenuFor::Message(i)));
                cx.notify();
            });
            let colors = |diff: &agent::Diff, lines: &[String]| {
                self.diff_colors.get((&diff.path, lines), || {
                    let ext = std::path::Path::new(&diff.path).extension().and_then(|e| e.to_str()).unwrap_or("");
                    split_colors(&ui::highlight::highlight(ext, &lines.join("\n")), lines)
                })
            };
            let play = |path: &std::path::Path| self.player(path, cx);
            let select = |block: usize, text: &SharedString| selectable(block, text.clone(), Vec::new(), Vec::new());
            let expanded = self.expanded.contains(&(id, i));
            let view = MessageView {
                choices,
                rich: &rich,
                plain: &plain,
                select: &select,
                expanded,
                toggle: Self::act(cx, Action::Expand { chat: Some(id), message: i, expanded: !expanded }),
                steps: match m {
                    Message::Tool { id, .. } => steps.get(id.as_str()).cloned().unwrap_or_default(),
                    _ => Vec::new(),
                },
                colors: &colors,
                play: &play,
            };
            let body = match m {
                Message::Question { .. } => self.question(i, m, cx),
                _ => message(i, m, view),
            };
            let copy = Self::act(cx, Action::CopyMessage { chat: Some(id), message: i });
            // Tinted when it matches the search, more so when it is the one on screen.
            // shortcut: the whole message is tinted, not the words that match.
            div()
                .mx(px(-8.))
                .px(px(8.))
                .py(px(4.))
                .my(px(-4.))
                .rounded_2xl()
                .when_some(found, |d, current| d.bg(iris(if current { 0x30 } else { 0x12 })))
                // Picked with j and k: outlined, as Neovim's cursor would be; a note faintly.
                .border_1()
                .border_color(match (self.focused == Some(i), bookmarked.contains(&i)) {
                    (true, _) => rgb(IRIS),
                    (false, true) => iris(0x40),
                    _ => gpui::transparent_black().into(),
                })
                .child(ui::copyable(("message", i), body, self.copied == Some(i), copy, on_menu))
                .into_any_element()
        });
        let mut messages: Vec<AnyElement> = messages.collect();
        self.markdown.sweep();
        self.diff_colors.sweep();
        // Until the first words of the answer arrive, unless it is waiting on the user.
        if chat.busy && !chat.waiting() && !matches!(chat.messages.last(), Some(Message::Agent(_) | Message::Thought(_))) {
            messages.push(ui::thinking().into_any_element());
        }
        // The list with its scrollbar over it; a scroll redraws the bar.
        div()
            .relative()
            .flex_1()
            .min_h_0()
            .flex()
            .flex_col()
            .on_scroll_wheel(cx.listener(|_, _, _, cx| cx.notify()))
            .child(ui::scroll_list(
                ("messages", chat.id),
                &chat.scroll,
                messages,
                ui::empty_state("Ask anything").into_any_element(),
            ))
            .children(ui::scrollbar("messages-scrollbar", &chat.scroll, Self::on(cx, |_, cx| cx.notify())))
    }

    /// Question `index` of the chat on screen, with its options to pick.
    fn question(&self, index: usize, message: &Message, cx: &Context<Self>) -> AnyElement {
        let Message::Question { form, picked, answer, request } = message else { return div().into_any_element() };
        let id = self.active;
        let fields = form
            .fields
            .iter()
            .enumerate()
            .map(|(f, field)| {
                let picks = picked.get(f);
                let options = field
                    .options
                    .iter()
                    .map(|(value, about)| {
                        let on = picks.is_some_and(|p| p.contains(value));
                        let pick = Action::Pick { chat: Some(id), message: Some(index), field: f, option: value.clone() };
                        let pick = Self::act(cx, pick);
                        (SharedString::from(value.clone()), SharedString::from(about.clone()), on, pick)
                    })
                    .collect();
                // A single question's text is the card's message.
                let text = if form.fields.len() <= 2 { String::new() } else { field.description.clone() };
                ui::QuestionField { title: field.title.clone().into(), text: text.into(), options, multi: field.multi }
            })
            // The free-text field after a select one is its "Other": the prompt.
            .filter(|f| !f.options.is_empty() || form.fields.iter().all(|x| x.options.is_empty()))
            .collect();
        ui::QuestionCard::new(form.message.clone(), fields)
            .answered(answer.clone().map(SharedString::from))
            .when(request.is_some(), |card| {
                card.on_answer(
                    Self::act(cx, Action::AnswerQuestion { chat: Some(id), message: Some(index), text: None }),
                    Self::act(cx, Action::SkipQuestion { chat: Some(id), message: Some(index) }),
                )
            })
            .into_any_element()
    }
}

/// A tool's kind, as an icon.
fn tool_glyph(kind: &str) -> &'static str {
    match kind {
        "execute" => "󰆍",
        "edit" | "delete" | "move" => "󰏫",
        "read" => "󰈙",
        "search" => "󰍉",
        "fetch" => "󰖟",
        "think" => "󰋗",
        _ => "󰒓",
    }
}

/// What a message is drawn with, beyond the message itself: the agent's
/// text as markdown (`rich`), the user's as typed (`plain`).
struct MessageView<'a> {
    /// A tool's permission choices: label, primary, handler.
    choices: Vec<(String, bool, ui::OnClick)>,
    rich: &'a dyn Fn(&SharedString) -> AnyElement,
    plain: &'a dyn Fn(&SharedString) -> AnyElement,
    /// Selectable text as block `n` of the message.
    select: &'a dyn Fn(usize, &SharedString) -> AnyElement,
    /// A tool card or thought shown whole, and what toggles it.
    expanded: bool,
    toggle: ui::OnClick,
    /// A subagent's tool calls, for its Task card.
    steps: Vec<(&'static str, SharedString, bool)>,
    /// A diff's colours, line by line.
    colors: &'a dyn Fn(&agent::Diff, &[String]) -> Rc<Vec<Vec<(std::ops::Range<usize>, u32)>>>,
    /// Whether a sound is playing, and what plays or stops it.
    play: &'a dyn Fn(&std::path::Path) -> (bool, ui::OnClick),
}

fn message(index: usize, message: &Message, view: MessageView) -> AnyElement {
    let MessageView { choices, rich, plain, select, expanded, toggle, steps, colors, play } = view;
    match message {
        Message::User { text, files, .. } => {
            let files = files
                .iter()
                .enumerate()
                .map(|(i, f)| attachment(("sent", index * 1000 + i), f, px(120.), None, play(f)))
                .collect();
            ui::user_bubble((!text.is_empty()).then(|| plain(text)), files).into_any_element()
        }
        Message::Agent(text) => ui::agent_text(rich(text)).into_any_element(),
        Message::Tool { title, kind, input, output, status, diff, plan, .. } => {
            let diff = diff.as_ref().map_or_else(Vec::new, |diff| {
                let lines: Vec<(ui::Change, String)> = chat::diff_lines(diff)
                    .into_iter()
                    .map(|line| match line {
                        chat::DiffLine::Removed(l) => (ui::Change::Removed, l),
                        chat::DiffLine::Added(l) => (ui::Change::Added, l),
                        chat::DiffLine::Same(l) => (ui::Change::Same, l),
                    })
                    .collect();
                let text: Vec<String> = lines.iter().map(|(_, l)| l.clone()).collect();
                let colors = colors(diff, &text);
                lines.into_iter().zip(colors.iter()).map(|((change, line), c)| (change, line.into(), c.clone())).collect()
            });
            let title = chat::tool_title(title, kind);
            let waiting = !choices.is_empty();
            // A plan shows as itself, not as its tool's input.
            let input = if plan.is_some() { SharedString::default() } else { input.clone() };
            let input_view = (waiting && !input.is_empty()).then(|| select(1, &input));
            let output_view = (expanded && !waiting && !output.is_empty()).then(|| select(2, output));
            let card = ui::ToolCard::new(tool_glyph(kind), title, input)
                .views(input_view, output_view)
                .when_some(plan.as_ref(), |card, plan| card.body(rich(&plan.clone().into())))
                .output(output.clone(), status == "failed")
                .running(matches!(status.as_str(), "pending" | "in_progress"))
                .diff(diff)
                .steps(steps)
                .expanded(expanded, toggle);
            choices.into_iter().fold(card, |card, (label, primary, handler)| card.choice(label, primary, handler)).into_any_element()
        }
        Message::Thought(text) => ui::thought(text.clone(), expanded, toggle).into_any_element(),
        // Drawn by Drawer::question, which can answer it.
        Message::Question { .. } => div().into_any_element(),
        Message::Plan(entries) => {
            let entries: Vec<_> = entries
                .iter()
                .map(|e| {
                    let status = match e.status.as_str() {
                        "completed" => ui::PlanStatus::Completed,
                        "in_progress" => ui::PlanStatus::InProgress,
                        _ => ui::PlanStatus::Pending,
                    };
                    (SharedString::from(e.content.clone()), status)
                })
                .collect();
            ui::plan(&entries).into_any_element()
        }
        Message::Error(text) => ui::error_text(text.clone()).into_any_element(),
    }
}

/// Colours over lines joined by newlines, cut into each line's own.
fn split_colors(colors: &[(std::ops::Range<usize>, u32)], lines: &[String]) -> Vec<Vec<(std::ops::Range<usize>, u32)>> {
    let mut start = 0;
    lines
        .iter()
        .map(|line| {
            let end = start + line.len();
            let own = colors
                .iter()
                .filter(|(r, _)| r.start < end && r.end > start)
                .map(|(r, c)| (r.start.max(start) - start..r.end.min(end) - start, *c))
                .filter(|(r, _)| !r.is_empty())
                .collect();
            start = end + 1;
            own
        })
        .collect()
}

/// The chat a `drawer://chat/N` link names, as Claude writes them to point
/// at a tab.
fn chat_link(url: &str) -> Option<usize> {
    url.strip_prefix("drawer://chat/")?.parse().ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn diff_colors_are_cut_per_line() {
        let lines = vec!["let a".to_string(), "".to_string(), "fn b".to_string()];
        // "let a\n\nfn b": "let" 0..3, "a" 4..5, "fn" 7..9, and one span across the gap.
        let colors = vec![(0..3, 1), (4..8, 2), (7..9, 3)];
        let split = split_colors(&colors, &lines);
        assert_eq!(split, vec![vec![(0..3, 1), (4..5, 2)], vec![], vec![(0..1, 2), (0..2, 3)]]);
    }

    #[test]
    fn only_drawer_chat_links_name_a_chat() {
        assert_eq!(chat_link("drawer://chat/84"), Some(84));
        assert_eq!(chat_link("drawer://chat/x"), None);
        assert_eq!(chat_link("https://chat/84"), None);
    }
}
