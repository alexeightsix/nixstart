//! The chat on screen: its messages, each mapped onto a ui component.

use gpui::{AnyElement, ClipboardItem, Context, SharedString, div, prelude::*, px};

use super::*;

/// What a click on filter `kind` leaves picked of `now`: it alone, or with
/// Shift the rest too, less it if it was picked.
pub(super) fn picked(now: &[String], kind: &str, shift: bool) -> Vec<String> {
    if !shift {
        return vec![kind.to_string()];
    }
    let mut kinds: Vec<String> = now.iter().filter(|k| *k != kind).cloned().collect();
    if kinds.len() == now.len() {
        kinds.push(kind.to_string());
    }
    kinds
}

impl Drawer {
    /// Chat `id`'s messages: the focused pane's, or another pane's, which
    /// shows no selection, search or picked message of its own. A virtual
    /// list: only the messages in view are built, each frame.
    pub(super) fn conversation(&self, id: usize, cx: &mut Context<Self>) -> impl IntoElement {
        let chat = self.chat(id).unwrap_or_else(|| self.active_chat());
        let id = chat.id;
        // The messages shown, and the thinking line while the answer has no words yet.
        let shown = chat.shown().len();
        let count = shown + usize::from(thinking(chat));
        // Those that came while the user was scrolled up are new to them.
        if !chat.scrolled_up() {
            chat.seen.set(shown);
        }
        let new = shown.saturating_sub(chat.seen.get());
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
            .children(ui::scrollbar(format!("messages-scrollbar-{id}"), &chat.scroll, Self::on(cx, |_, cx| cx.notify())))
            // Scrolled up: a button back down to the newest output, saying how many came since.
            .when(chat.scrolled_up(), |d| {
                let down = cx.listener(move |d: &mut Self, _: &gpui::ClickEvent, _, cx| {
                    if let Some(chat) = d.chat(id) {
                        chat.scroll_to_bottom();
                    }
                    cx.notify();
                });
                let button = div().absolute().bottom_3().right_5().rounded_full().bg(rgb(OVERLAY)).border_1().shadow_md();
                d.child(if new > 0 {
                    button
                        .id("new-messages")
                        .border_color(iris(0x66))
                        .flex()
                        .items_center()
                        .gap_1p5()
                        .px_3()
                        .py_1()
                        .text_xs()
                        .text_color(rgb(IRIS))
                        .cursor_pointer()
                        .hover(|s| s.bg(rgb(HIGHLIGHT)))
                        .on_click(down)
                        .child(div().font_family(MONO).child("󰁅"))
                        .child(format!("{new} new message{}", if new == 1 { "" } else { "s" }))
                        .into_any_element()
                } else {
                    button.border_color(white(0x14)).child(ui::icon_button("scroll-down", "󰁅").tip("Scroll to the bottom").on_click(down)).into_any_element()
                })
            })
    }

    /// The filters at the top of the chat: "All" and a chip per
    /// kind of message the chat has, each with its icon and count. A click
    /// shows that kind alone, Shift+click adds it to those shown or takes it
    /// away; "All" shows every one.
    pub(super) fn filter_bar(&self, cx: &mut Context<Self>) -> Option<impl IntoElement> {
        let chat = self.active_chat();
        // Each kind its own shape and colour, so they tell apart at a glance.
        let named = |kind: &str| match kind {
            "user" => Some(("󰀄", "You", ROSE)),
            "agent" => Some(("󰚩", chat.agent.name(), IRIS)),
            "thought" => Some(("󰧑", "Thinking", GOLD)),
            "question" => Some(("󱜺", "Questions", FOAM)),
            "tool" => Some(("󰖷", "Tools", PINE)),
            "error" => Some(("󰀨", "Errors", LOVE)),
            "changes" => Some(("󰷈", "Changes", CHANGES)),
            "hidden" => Some(("󰘓", "Hidden", HIDDEN)),
            "saved" => Some(("󰃀", "Saved", IRIS)),
            _ => None,
        };
        let mut counts = HashMap::new();
        for m in chat.messages.iter().filter(|m| !matches!(m, Message::Tool { parent: Some(_), .. })) {
            *counts.entry(m.kind()).or_insert(0usize) += 1;
        }
        let changes = chat.messages.iter().filter(|m| m.is_change()).count();
        if changes > 0 {
            counts.insert("changes", changes);
        }
        if !chat.hidden.is_empty() {
            counts.insert("hidden", chat.hidden.len());
        }
        if !chat.bookmarks.is_empty() {
            counts.insert("saved", chat.bookmarks.len());
        }
        // A chip per tag, and for one picked that no message has any more.
        let mut tags = chat.tag_counts();
        for tag in chat.filter.iter().filter_map(|k| k.strip_prefix("tag:")) {
            tags.entry(tag).or_insert(0);
        }
        // Kinds the chat has, and any picked that it has none of, in the user's order.
        let kinds: Vec<&str> = filter_order(&self.filter_order)
            .into_iter()
            .filter(|k| named(k).is_some() && (counts.contains_key(k) || chat.filter.iter().any(|f| f == k)))
            .collect();
        if kinds.len() < 2 && tags.is_empty() && chat.filter.is_empty() {
            return None;
        }
        let id = chat.id;
        // `kind`: what it shows, all when none.
        let chip = |key: usize, icon: &'static str, color: u32, label: String, on: bool, kind: Option<String>| {
            ui::icon_chip(("filter", key), ui::chip_glyph(icon).text_color(rgb(color)), label, on).on_click(cx.listener(
                move |d, e: &gpui::ClickEvent, _, cx| {
                    let now = d.chat(id).map_or(&[][..], |c| &c.filter);
                    let kinds = kind.as_ref().map_or_else(Vec::new, |k| picked(now, k, e.modifiers().shift));
                    d.dispatch(Action::Filter { chat: Some(id), kinds }, cx);
                },
            ))
        };
        let all_on = chat.filter.is_empty();
        let all = chip(0, "󰈲", if all_on { TEXT } else { MUTED }, "All".into(), all_on, None);
        let is_on = |kind: &str| chat.filter.iter().any(|f| f == kind);
        let tag_chips: Vec<_> = tags
            .into_iter()
            .enumerate()
            .map(|(i, (tag, count))| {
                let kind = format!("tag:{tag}");
                chip(Message::KINDS.len() + 1 + i, TAG, GOLD, format!("{tag} {count}"), is_on(&kind), Some(kind))
            })
            .collect();
        let this = cx.weak_entity();
        let chips = kinds.into_iter().enumerate().map(|(i, kind)| {
            let (icon, label, color) = named(kind).expect("filtered");
            // Dragged onto another chip, it takes that one's place, as tabs do.
            let at = Message::KINDS.iter().position(|k| *k == kind).unwrap_or(0);
            let on_drop = Self::on_value(&this, move |d, dragged: usize, cx| {
                let kind = Message::KINDS[dragged].to_string();
                d.dispatch(Action::MoveFilter { kind, to: Message::KINDS[at].to_string() }, cx);
            });
            chip(i + 1, icon, color, format!("{label} {}", counts.get(kind).copied().unwrap_or(0)), is_on(kind), Some(kind.to_string()))
                .on_drag(ui::DraggedTab { key: at, whole: true, title: label.into() }, |dragged, _, _, cx| cx.new(|_| dragged.clone()))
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
                .child(all)
                .children(chips)
                .children(tag_chips),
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
        // The changes filter shows each diff whole, to read through.
        let reviewing = m.is_change() && chat.filter.iter().any(|k| k == "changes");
        let expanded = self.expanded.contains(&(id, i)) || reviewing;
        // A click on a diff line quotes it in the prompt, to comment or ask on.
        let quote = match m {
            Message::Tool { diff: Some(diff), .. } => {
                let path = diff.path.clone();
                Some(Self::on_value(&this, move |d: &mut Self, line: SharedString, cx| {
                    let Some(chat) = d.chat(id) else { return };
                    let text = quote_line(&chat.prompt.text, &path, &line);
                    d.set_prompt(id, text, cx);
                }))
            }
            _ => None,
        };
        let view = MessageView {
            quote,
            split: self.diff_split,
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
        let read = matches!(m, Message::Agent(_)).then(|| {
            let playing = self.playing(id, i);
            (playing, Self::act(cx, if playing { Action::Hush } else { Action::ReadMessage { chat: Some(id), message: i } }))
        });
        // Tinted when it matches the search, more so when it is the one on screen.
        // shortcut: the whole message is tinted, not the words that match.
        div()
            .mx(px(-8.))
            .px(px(8.))
            .py(px(4.))
            .my(px(-4.))
            .rounded_2xl()
            .when_some(found, |d, current| d.bg(iris(if current { 0x30 } else { 0x12 })))
            // Shown under the Hidden filter: faded, as hidden.
            .when(chat.hidden.contains(&i), |d| d.opacity(0.6))
            // Picked with j and k: outlined, as Neovim's cursor would be; a note faintly.
            .border_1()
            .border_color(match (focused && self.focused == Some(i), chat.bookmarks.contains(&i)) {
                (true, _) => rgb(IRIS),
                (false, true) => iris(0x40),
                _ => gpui::transparent_black().into(),
            })
            .child(ui::copyable(("message", i), body, focused && self.copied == Some(i), copy, on_menu, read))
            .children(self.tags_line(chat, i, cx))
            .children(self.answer_card(chat, i, cx))
            .into_any_element()
    }

    /// Under message `i`: its tags, each a click from showing all that have
    /// it, or the field they are typed in.
    fn tags_line(&self, chat: &Chat, i: usize, cx: &Context<Self>) -> Option<AnyElement> {
        let line = div().pt_1().flex().flex_wrap().gap_1();
        if let Some((_, prompt)) = self.renaming.as_ref().filter(|(id, _)| *id == chat.id && self.tagging == Some(i)) {
            let field = div()
                .w(px(280.))
                .px_2()
                .py_1()
                .rounded_lg()
                .border_1()
                .border_color(gpui::rgba(mode_color(&prompt.mode) << 8 | 0x99))
                .text_sm()
                .child(text_field(prompt).placeholder("tags, with commas between"));
            return Some(line.child(field).into_any_element());
        }
        let tags = chat.tags_of(i);
        (!tags.is_empty()).then(|| {
            line.children(tags.into_iter().enumerate().map(|(n, tag)| {
                let show = Self::act(cx, Action::Filter { chat: Some(chat.id), kinds: vec![format!("tag:{tag}")] });
                ui::icon_chip(("tag", i * 1000 + n), ui::chip_glyph(TAG).text_color(rgb(GOLD)), tag.to_string(), false)
                    .on_click(move |_, window, cx| show(window, cx))
            }))
            .into_any_element()
        })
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
    /// Quotes a diff line ("-old" or "+new") in the prompt.
    quote: Option<Rc<dyn Fn(SharedString, &mut gpui::Window, &mut App)>>,
    /// Diffs show side by side.
    split: bool,
}

fn message(index: usize, message: &Message, view: MessageView) -> AnyElement {
    let MessageView { choices, rich, plain, select, expanded, toggle, steps, colors, play, quote, split } = view;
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
                .split(split)
                .when_some(quote, |card, quote| card.on_line(quote))
                .steps(steps)
                .expanded(expanded, toggle);
            choices.into_iter().fold(card, |card, (label, primary, handler)| card.choice(label, primary, handler)).into_any_element()
        }
        Message::Thought(text) => ui::thought(text.clone(), expanded, toggle).into_any_element(),
        // Drawn by Drawer::question, which can answer it.
        Message::Question { .. } => div().into_any_element(),
        // Shown in the todo sidebar, never in the conversation.
        Message::Plan(_) => div().into_any_element(),
        Message::Error(text) => ui::error_text(text.clone()).into_any_element(),
    }
}

/// A tag's icon.
const TAG: &str = "󰓹";
/// The Changes chip's colour: a diff's green, which the palette lacks.
const CHANGES: u32 = 0xa3be8c;
/// The Hidden chip's: a dusk orange, apart from the rest.
const HIDDEN: u32 = 0xd7827e;

/// `prompt` with a diff line quoted at its end, under its file's name unless
/// the last quote was from the same file, so a few clicks make one review.
fn quote_line(prompt: &str, path: &str, line: &str) -> String {
    let head = format!("> {path}\n");
    let mut text = prompt.trim_end().to_string();
    if !text.rsplit("\n\n").next().unwrap_or("").starts_with(&head) {
        if !text.is_empty() {
            text.push_str("\n\n");
        }
        text.push_str(&head);
    } else {
        text.push('\n');
    }
    text.push_str(&format!("> `{line}`\n\n"));
    text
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
    fn quoted_lines_group_by_file() {
        let one = quote_line("", "/a.rs", "-x");
        assert_eq!(one, "> /a.rs\n> `-x`\n\n");
        let two = quote_line(&one, "/a.rs", "+y");
        assert_eq!(two, "> /a.rs\n> `-x`\n> `+y`\n\n");
        let three = quote_line(&format!("{two}why?"), "/b.rs", "+z");
        assert_eq!(three, "> /a.rs\n> `-x`\n> `+y`\n\nwhy?\n\n> /b.rs\n> `+z`\n\n");
    }

    #[test]
    fn only_drawer_chat_links_name_a_chat() {
        assert_eq!(chat_link("drawer://chat/84"), Some(84));
        assert_eq!(chat_link("drawer://chat/x"), None);
        assert_eq!(chat_link("https://chat/84"), None);
    }
}
