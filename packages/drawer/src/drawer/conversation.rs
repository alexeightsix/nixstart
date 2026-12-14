//! The chat on screen: its messages, each mapped onto a ui component.

use gpui::{AnyElement, ClipboardItem, Context, SharedString, div, prelude::*, px};

use super::*;

impl Drawer {
    /// Chat `id`'s messages: the focused pane's, or another pane's, which
    /// shows no selection, search or picked message of its own. A virtual
    /// list: only the messages in view are built, each frame.
    pub(super) fn conversation(&self, id: usize, cx: &mut Context<Self>) -> impl IntoElement {
        let chat = self.chat(id).unwrap_or_else(|| self.active_chat());
        let id = chat.id;
        // The messages shown, and the thinking line while the answer has no words yet.
        let count = chat.shown().len() + usize::from(thinking(chat));
        let old = chat.scroll.item_count();
        if count != old {
            let kept = count.min(old);
            chat.scroll.splice(kept..old, count - kept);
        }
        let messages = if count == 0 {
            ui::empty_state("Ask anything").into_any_element()
        } else {
            let item = cx.processor(move |d: &mut Self, ix: usize, _, cx| d.message_item(id, ix, cx));
            gpui::list(chat.scroll.clone(), item).flex_1().min_h_0().py_3().into_any_element()
        };
        // The list with its scrollbar over it; a scroll redraws the bar.
        div()
            .relative()
            .flex_1()
            .min_h_0()
            .min_w_0()
            .flex()
            .flex_col()
            .on_scroll_wheel(cx.listener(|_, _, _, cx| cx.notify()))
            .child(messages)
            .children(ui::scrollbar("messages-scrollbar", &chat.scroll, Self::on(cx, |_, cx| cx.notify())))
            // Scrolled up: a button back down to the newest output.
            .when(chat.scrolled_up(), |d| {
                d.child(
                    div().absolute().bottom_3().right_5().rounded_full().bg(rgb(OVERLAY)).border_1().border_color(white(0x14)).shadow_md().child(
                        ui::icon_button("scroll-down", "󰁅").on_click(cx.listener(move |d, _, _, cx| {
                            if let Some(chat) = d.chat(id) {
                                chat.scroll_to_bottom();
                            }
                            cx.notify();
                        })),
                    ),
                )
            })
    }

    /// The filters at the top of the chat: "Show", then "All" and a chip per
    /// kind of message the chat has, each with its icon and count. A click
    /// adds the kind to those shown or takes it away; "All" shows every one.
    pub(super) fn filter_bar(&self, cx: &mut Context<Self>) -> Option<impl IntoElement> {
        let chat = self.active_chat();
        let named = |kind: &str| match kind {
            "user" => Some(("󰀄", "You")),
            "agent" => Some(("󰚩", "Claude")),
            "thought" => Some(("󰛨", "Thinking")),
            "question" => Some(("󰋗", "Questions")),
            "tool" => Some(("󰒓", "Tools")),
            "error" => Some(("󰅚", "Errors")),
            _ => None,
        };
        let mut counts = HashMap::new();
        for m in chat.messages.iter().filter(|m| !matches!(m, Message::Tool { parent: Some(_), .. })) {
            *counts.entry(m.kind()).or_insert(0usize) += 1;
        }
        // Kinds the chat has, and any picked that it has none of, in the user's order.
        let kinds: Vec<&str> = filter_order(&self.filter_order)
            .into_iter()
            .filter(|k| named(k).is_some() && (counts.contains_key(k) || chat.filter.iter().any(|f| f == k)))
            .collect();
        if kinds.len() < 2 && chat.filter.is_empty() {
            return None;
        }
        let id = chat.id;
        let chip = |key: usize, icon: &'static str, label: String, on: bool, kinds: Vec<String>| {
            let set = Self::act(cx, Action::Filter { chat: Some(id), kinds });
            ui::chip(("filter", key), "", on)
                .flex()
                .items_center()
                .gap_1()
                .child(div().font_family(MONO).text_color(rgb(if on { IRIS } else { MUTED })).child(icon))
                .child(label)
                .on_click(move |_, window, cx| set(window, cx))
        };
        let all = chip(0, "󰈲", "All".into(), chat.filter.is_empty(), Vec::new());
        let this = cx.weak_entity();
        let chips = kinds.into_iter().enumerate().map(|(i, kind)| {
            let (icon, label) = named(kind).expect("filtered");
            let on = chat.filter.iter().any(|f| f == kind);
            let mut kinds: Vec<String> = chat.filter.iter().filter(|f| *f != kind).cloned().collect();
            if !on {
                kinds.push(kind.to_string());
            }
            // Dragged onto another chip, it takes that one's place, as tabs do.
            let at = Message::KINDS.iter().position(|k| *k == kind).unwrap_or(0);
            let on_drop = Self::on_value(&this, move |d, dragged: usize, cx| {
                let kind = Message::KINDS[dragged].to_string();
                d.dispatch(Action::MoveFilter { kind, to: Message::KINDS[at].to_string() }, cx);
            });
            chip(i + 1, icon, format!("{label} {}", counts.get(kind).copied().unwrap_or(0)), on, kinds)
                .on_drag(ui::DraggedTab { key: at, title: label.into() }, |dragged, _, _, cx| cx.new(|_| dragged.clone()))
                .drag_over::<ui::DraggedTab>(|s, _, _, _| s.bg(iris(0x33)))
                .on_drop(move |dragged: &ui::DraggedTab, window, cx| on_drop(dragged.key, window, cx))
        });
        Some(
            div()
                .flex()
                .flex_wrap()
                .items_center()
                .gap_1()
                .px_4()
                .pt_2()
                // Room, and a line, between the filters and the conversation.
                .pb_2()
                .mb_1()
                .border_b_1()
                .border_color(white(0x0a))
                .child(div().pr_1().text_xs().text_color(rgb(MUTED)).child("Show"))
                .child(all)
                .children(chips),
        )
    }

    /// Item `ix` of chat `id`'s list: a message, or the thinking line after them.
    fn message_item(&self, id: usize, ix: usize, cx: &mut Context<Self>) -> AnyElement {
        let Some(chat) = self.chat(id) else { return div().into_any_element() };
        let item = match chat.shown().get(ix) {
            Some(&i) => self.message_view(chat, i, cx),
            None => ui::thinking().into_any_element(),
        };
        // The room the gap between messages gave, which holds each one's copy badge.
        div().px_5().py_2p5().child(item).into_any_element()
    }

    /// Message `i` of `chat`, as its card or bubble.
    fn message_view(&self, chat: &Chat, i: usize, cx: &mut Context<Self>) -> AnyElement {
        let id = chat.id;
        let m = &chat.messages[i];
        let focused = id == self.active;
        let this = cx.weak_entity();
        let selection = self.selection.clone().filter(|_| focused);
        let on_link: ui::OnLink = Self::on_value(&this, |d, url: String, cx| match chat_link(&url) {
            Some(chat) => d.dispatch(Action::Open { chat }, cx),
            None => cx.open_url(&url),
        });
        // A block of text the mouse can select: a press starts a selection, a drag extends it.
        let selectable = |block: usize, text: SharedString, styles, links| -> AnyElement {
            let pressed = text.clone();
            let on_press = Self::on_value(&this, move |d, at, cx| {
                d.focus_chat(id, cx);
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
        let found = self.search.as_ref().filter(|_| focused).map_or(None, |s| {
            s.matches.contains(&i).then_some(s.matches.get(s.current) == Some(&i))
        });
        let on_menu = Self::on_value(&this, move |d, at, cx| {
            d.focus_chat(id, cx);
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
                Message::Tool { id: tool, .. } => steps(chat, tool),
                _ => Vec::new(),
            },
            colors: &colors,
            play: &play,
        };
        let body = match m {
            Message::Question { .. } => self.question(id, i, m, cx),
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
            .border_color(match (focused && self.focused == Some(i), chat.bookmarks.contains(&i)) {
                (true, _) => rgb(IRIS),
                (false, true) => iris(0x40),
                _ => gpui::transparent_black().into(),
            })
            .child(ui::copyable(("message", i), body, focused && self.copied == Some(i), copy, on_menu))
            .into_any_element()
    }

    /// Question `index` of chat `id`, with its options to pick.
    fn question(&self, id: usize, index: usize, message: &Message, cx: &Context<Self>) -> AnyElement {
        let Message::Question { form, picked, answer, request } = message else { return div().into_any_element() };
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
        Message::Plan(entries) => plan_card(entries),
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

/// Claude's todo list as the ui's plan card.
fn plan_card(entries: &[agent::PlanEntry]) -> AnyElement {
    let entries: Vec<_> = entries
        .iter()
        .map(|e| {
            let status = match e.status.as_str() {
                "completed" => ui::PlanStatus::Completed,
                "in_progress" => ui::PlanStatus::InProgress,
                _ => ui::PlanStatus::Pending,
            };
            let ago = (e.updated > 0).then(|| SharedString::from(super::format::ago(std::time::UNIX_EPOCH + std::time::Duration::from_secs(e.updated))));
            (SharedString::from(e.content.clone()), status, ago)
        })
        .collect();
    ui::plan(&entries).into_any_element()
}

impl Drawer {
    /// `main` (the conversation, with its prompt or draft under it) with chat
    /// `id`'s todo list beside it, on the left or right, the whole height,
    /// while any of the list is left to do.
    pub(super) fn with_todo(&self, id: usize, main: AnyElement, cx: &mut Context<Self>) -> AnyElement {
        let conversation = main;
        let row = div().flex_1().min_h_0().min_w_0().flex();
        match self.todo_sidebar(id, cx) {
            Some(side) if self.todo_left => row.child(side).child(conversation),
            Some(side) => row.child(conversation).child(side),
            None => row.child(conversation),
        }
        .into_any_element()
    }

    /// The todo list as a sidebar: whole, or collapsed to a strip that shows
    /// how far along it is. Darker than the agent's bubbles, with an iris
    /// edge, so it reads apart from them.
    fn todo_sidebar(&self, id: usize, cx: &mut Context<Self>) -> Option<AnyElement> {
        let editing = self.todo_edit.as_ref().filter(|(chat, _)| *chat == id).map(|(_, prompt)| prompt);
        let entries = self.chat(id)?.todo().unwrap_or_default();
        let count = |status: &str| entries.iter().filter(|e| e.status == status).count();
        let (done, running) = (count("completed"), count("in_progress"));
        if done == entries.len() && editing.is_none() {
            return None;
        }
        let (left, collapsed) = (self.todo_left, self.todo_collapsed);
        let set = |collapsed: Option<bool>, left: Option<bool>| Self::act(cx, Action::TodoSidebar { collapsed, left, width: None });
        let side = div()
            .id(("todo", id))
            .flex_none()
            .h_full()
            .flex()
            .flex_col()
            .bg(rgb(BASE))
            .when(left, |d| d.border_r_1())
            .when(!left, |d| d.border_l_1())
            .border_color(iris(0x88));
        let toggle = set(Some(!collapsed), None);
        Some(if collapsed && editing.is_none() {
            let fraction = done as f32 / entries.len() as f32;
            side.w(px(36.))
                .py_2()
                .items_center()
                .gap_2()
                .cursor_pointer()
                .on_click(move |_, window, cx| toggle(window, cx))
                .child(div().font_family(MONO).text_color(rgb(IRIS)).child("󰄵"))
                .child(div().text_xs().text_color(rgb(SUBTLE)).child(format!("{done}/{}", entries.len())))
                // Steps at work at once, when Claude runs several.
                .when(running > 0, |d| d.child(div().text_xs().text_color(rgb(GOLD)).child(format!("󰝦{running}"))))
                // How far along, filling from the bottom.
                .child(
                    div()
                        .w(px(4.))
                        .h(px(96.))
                        .rounded_full()
                        .bg(white(0x14))
                        .flex()
                        .flex_col()
                        .justify_end()
                        .child(div().w_full().h(gpui::relative(fraction)).rounded_full().bg(rgb(FOAM))),
                )
                .into_any_element()
        } else {
            let swap = set(None, Some(!left));
            let edit = Self::act(cx, Action::StartTodoEdit { chat: Some(id) });
            let list = side
                .w(px(self.todo_width))
                .overflow_y_scroll()
                .child(
                    div()
                        .flex()
                        .justify_between()
                        .px_2()
                        .pt_2()
                        .child(ui::icon_button(("todo-collapse", id), if left { "󰁍" } else { "󰁔" }).on_click(move |_, window, cx| toggle(window, cx)))
                        .child(
                            div()
                                .flex()
                                .child(ui::icon_button(("todo-edit", id), "󰏫").on_click(move |_, window, cx| edit(window, cx)))
                                .child(ui::icon_button(("todo-side", id), "󰯍").on_click(move |_, window, cx| swap(window, cx))),
                        ),
                )
                .child(match editing {
                    // The list as checkbox lines, in Neovim.
                    Some(prompt) => div()
                        .p_2()
                        .flex()
                        .flex_col()
                        .gap_2()
                        .child(
                            div()
                                .p_2()
                                .rounded_lg()
                                .border_1()
                                .border_color(gpui::rgba(mode_color(&prompt.mode) << 8 | 0x99))
                                .font_family(MONO)
                                .text_sm()
                                .child(text_field(prompt).placeholder("- [ ] a step")),
                        )
                        .child(div().text_xs().text_color(rgb(MUTED)).child("[ ] to do · [~] doing · [x] done. Ctrl+Enter saves and tells Claude what changed; Esc in normal mode cancels.")),
                    None => div().p_2().child(plan_card(entries)),
                });
            // Its inner edge, dragged to make it wider or narrower.
            let edge = div()
                .id(("todo-edge", id))
                .flex_none()
                .w(px(4.))
                .h_full()
                .cursor(gpui::CursorStyle::ResizeLeftRight)
                .hover(|s| s.bg(iris(0x44)))
                .on_drag(TodoEdge(id), |_, _, _, cx| cx.new(|_| gpui::EmptyView));
            let (first, second) = if left { (list.into_any_element(), edge.into_any_element()) } else { (edge.into_any_element(), list.into_any_element()) };
            div()
                .flex_none()
                .h_full()
                .flex()
                .on_drag_move(cx.listener(move |d, e: &gpui::DragMoveEvent<TodoEdge>, _, cx| {
                    if e.drag(cx).0 != id {
                        return;
                    }
                    let (x, b) = (e.event.position.x, e.bounds);
                    let width = f32::from(if left { x - b.left() } else { b.right() - x });
                    d.dispatch(Action::TodoSidebar { collapsed: None, left: None, width: Some(width) }, cx);
                }))
                .child(first)
                .child(second)
                .into_any_element()
        })
    }
}

/// What is dragged while the todo sidebar's edge is held: its chat.
#[derive(Clone, Copy)]
struct TodoEdge(usize);

/// Every kind of message in the filters' order: the user's (`order`, which
/// drags change), then any kind it leaves out, in `Message::KINDS` order.
pub(super) fn filter_order(order: &[String]) -> Vec<&'static str> {
    let mut kinds: Vec<&'static str> = order.iter().filter_map(|k| Message::KINDS.iter().copied().find(|m| m == k)).collect();
    kinds.dedup();
    kinds.extend(Message::KINDS.iter().filter(|k| !order.iter().any(|o| o == *k)));
    kinds
}

/// The answer has no words yet and nothing waits on the user: the thinking line shows.
fn thinking(chat: &Chat) -> bool {
    chat.busy && !chat.waiting() && !matches!(chat.messages.last(), Some(Message::Agent(_) | Message::Thought(_)))
}

/// A subagent's tool calls, listed in its Task card `tool` rather than on their own.
fn steps(chat: &Chat, tool: &str) -> Vec<(&'static str, SharedString, bool)> {
    chat.messages
        .iter()
        .filter_map(|m| match m {
            Message::Tool { parent: Some(parent), title, kind, status, .. } if parent == tool => {
                Some((tool_glyph(kind), chat::tool_title(title, kind), status == "failed"))
            }
            _ => None,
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
    #[test]
    fn filters_keep_the_users_order_then_the_rest() {
        let order = super::filter_order(&["tool".into(), "nonsense".into(), "user".into()]);
        assert_eq!(&order[..3], ["tool", "user", "agent"]);
        assert_eq!(order.len(), crate::chat::Message::KINDS.len());
    }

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
