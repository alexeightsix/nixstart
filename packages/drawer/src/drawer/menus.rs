//! The menus: a setting's choices and the completions above the composer,
//! and the right-click menu.

use gpui::{AnyElement, Context, SharedString, Window, div, prelude::*};

use super::*;
use crate::widget;

impl Drawer {
    /// The completions for "/" or "@": a click, or Tab, writes one in.
    pub(super) fn completion_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let completion = self.completion().filter(|_| self.menu.is_none())?;
        let picked = self.pick.min(completion.items.len() - 1);
        let items = completion
            .items
            .into_iter()
            .enumerate()
            .map(|(i, (label, _))| (SharedString::from(label), i == picked, Self::act(cx, Action::Complete { index: i })))
            .collect();
        Some(ui::menu(completion.title, items).into_any_element())
    }

    /// The open setting's choices, above the composer.
    pub(super) fn settings_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let open = self.menu.as_ref()?;
        let setting = self.active_chat().settings.iter().find(|s| &s.id == open)?;
        if setting.id == "model" {
            return Some(self.model_menu(setting, cx));
        }
        let items = setting
            .options
            .iter()
            .map(|(value, name)| {
                let set = Action::Set { chat: None, setting: setting.id.clone(), value: value.clone() };
                (SharedString::from(name.clone()), *value == setting.current, Self::act(cx, set))
            })
            .collect();
        Some(ui::menu(setting.name.clone(), items).into_any_element())
    }

    /// The models of both agents, without those left out in the settings. One
    /// of the other agent's hands it the chat, with the conversation so far.
    fn model_menu(&self, current: &agent::Setting, cx: &mut Context<Self>) -> AnyElement {
        let chat = self.active_chat();
        let lists = agent::Agent::ALL.map(|agent| {
            let own = agent == chat.agent;
            let known = if own { Some(&current.options) } else { self.models.get(&agent) };
            let pick = |model: Option<String>| Self::act(cx, Action::Agent { chat: None, agent, model });
            let mut items: Vec<_> = known
                .into_iter()
                .flatten()
                .filter(|(value, _)| (own && *value == current.current) || !self.hidden_models.contains(value))
                .map(|(value, name)| (SharedString::from(name.clone()), own && *value == current.current, pick(Some(value.clone()))))
                .collect();
            if items.is_empty() && !own {
                // Its models are known once it has run.
                items.push((format!("Start {}", agent.name()).into(), false, pick(None)));
            }
            let title = match agent {
                _ if own || chat.messages.is_empty() => agent.name().to_string(),
                _ => format!("{}: takes over with the conversation so far", agent.name()),
            };
            // Each its own scroll.
            div().id(agent.name()).child(ui::menu(title, items))
        });
        div().flex().flex_col().children(lists).into_any_element()
    }

    /// A right-click menu, over a backdrop that closes it: rows in groups,
    /// the longer lists (questions, tags, closing tabs) on pages of their own.
    pub(super) fn context_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let (position, target) = self.context?;
        // Every item closes the menu, then does its thing.
        let item = |icon: &'static str, color: u32, label: &str, hint: &'static str, action: Action| {
            let on_click = Self::on(cx, move |d, cx| {
                d.dispatch(Action::CloseMenus, cx);
                d.dispatch(action.clone(), cx);
            });
            ui::MenuItem { icon, color, label: label.to_string().into(), hint, on_click }
        };
        // One that turns to another page of the menu instead, in the same place.
        let page = |icon: &'static str, color: u32, label: &'static str, hint: &'static str, to: MenuFor| {
            let on_click = Self::on(cx, move |d, cx| {
                d.context = Some((position, to));
                cx.notify();
            });
            ui::MenuItem { icon, color, label: label.into(), hint, on_click }
        };
        let back = |to: MenuFor| vec![page("󰅁", MUTED, "Back", "", to)];
        let send = |text: String| Action::Send { chat: None, text: Some(text), files: Vec::new() };
        let chat = self.active_chat();
        // What a message's presets quote: the selection, else the whole message.
        let quoted = |message: usize| {
            quote(&self.selected_text().or_else(|| chat.messages.get(message).map(search::copy_text)).unwrap_or_default())
        };
        // The prompt's draft with `quote` after it, for a question of the user's own.
        let draft = |quote: String| {
            let prompt = chat.prompt.text.trim_end();
            let text = if prompt.is_empty() { format!("{quote}\n\n") } else { format!("{prompt}\n\n{quote}\n\n") };
            Action::SetPrompt { chat: None, text }
        };
        // Keeps an item at the top of its list, or no longer.
        // An item's own hooks, each to stop.
        let unhook = |chat: usize, id: &str, entry: &crate::agent::PlanEntry| {
            let stop = |event: &str| Action::widget(chat, id, |s| s.patch = Some(format!("{} | on {event} >", entry.content)));
            entry.hooks.iter().map(|(event, what)| item("󰓛", GOLD, &format!("Stop on {event}: {}", short(what)), "", stop(event))).collect::<Vec<_>>()
        };
        let pin = |chat: usize, id: &str, w: Option<&widget::Widget>, text: &str| {
            let on = w.is_some_and(|w| w.pinned.iter().any(|p| p == text));
            let action = Action::PinItem { chat: Some(chat), id: id.into(), item: text.into(), pinned: !on };
            if on { item("󰐄", IRIS, "Unpin", "", action) } else { item("󰐃", IRIS, "Pin to top", "", action) }
        };
        let groups = match target {
            MenuFor::Message(message) => {
                let mut copy = Vec::new();
                if self.selected_text().is_some() {
                    copy.push(item("󰆏", FOAM, "Copy", "Ctrl+C", Action::CopySelection));
                }
                copy.push(item("󰆏", FOAM, "Copy message", "", Action::CopyMessage { chat: None, message }));
                if matches!(chat.messages.get(message), Some(Message::Agent(_) | Message::User { .. })) {
                    copy.push(item("󰕾", FOAM, "Read aloud", "", Action::ReadMessage { chat: None, message }));
                }
                let noted = chat.bookmarks.contains(&message);
                let hidden = chat.hidden.contains(&message);
                let (save, hide) = (Action::Note { chat: None, message, noted: !noted }, Action::HideMessage { chat: None, message, hidden: !hidden });
                let keep = vec![
                    if noted { item("󰃁", IRIS, "Unsave", "b", save) } else { item("󰃀", IRIS, "Save", "b", save) },
                    // With no tags to pick from yet, straight to typing one.
                    if chat.tags.is_empty() {
                        item("󰓹", GOLD, "Tag…", "", Action::StartTag { chat: None, message })
                    } else {
                        page("󰓹", GOLD, "Tag", "󰅂", MenuFor::Tags(message))
                    },
                    if hidden { item("󰈈", ROSE, "Show again", "", hide) } else { item("󰈉", ROSE, "Hide", "", hide) },
                ];
                let ask = vec![
                    page("󰠗", FOAM, "Ask", "󰅂", MenuFor::Ask(message)),
                    item("󰉾", FOAM, "Quote in prompt", "", draft(quoted(message))),
                    item("󰧑", GOLD, "Remember this", "", send(format!("{}\n\n{REMEMBER}", quoted(message)))),
                ];
                let mut rewind = Vec::new();
                if matches!(chat.messages.get(message), Some(Message::User { .. })) {
                    rewind.push(item("󰑐", LOVE, "Retry", "", Action::Retry { chat: None, message }));
                    rewind.push(item("󰏫", LOVE, "Edit", "", Action::Edit { chat: None, message }));
                }
                vec![copy, keep, ask, rewind]
            }
            MenuFor::Ask(message) => {
                let quoted = quoted(message);
                let asks = ASK.iter().map(|(label, preset)| item("󰠗", FOAM, label, "", send(format!("{quoted}\n\n{preset}")))).collect();
                vec![back(MenuFor::Message(message)), asks]
            }
            // The chat's tags, each put on or taken off with a click.
            MenuFor::Tags(message) => {
                let own = chat.tags_of(message);
                let toggles = chat
                    .tag_counts()
                    .into_keys()
                    .map(|tag| {
                        let on = own.contains(&tag);
                        let mut tags: Vec<String> = own.iter().filter(|t| **t != tag).map(|t| t.to_string()).collect();
                        if !on {
                            tags.push(tag.to_string());
                        }
                        let (icon, color) = if on { ("󰄬", FOAM) } else { ("󰓹", GOLD) };
                        item(icon, color, tag, "", Action::Tag { chat: None, message: Some(message), reply: false, tags })
                    })
                    .collect();
                let new = vec![item("󰐕", GOLD, "Edit tags…", "", Action::StartTag { chat: None, message })];
                vec![back(MenuFor::Message(message)), toggles, new]
            }
            MenuFor::Todo(step) => {
                let entries = chat.todo().unwrap_or_default();
                let entry = entries.get(step)?;
                let ask = |(icon, label, preset): &(&'static str, &'static str, &'static str), color: u32| {
                    item(icon, color, label, "", send(preset.replace("{step}", &entry.content)))
                };
                // Marked here as the sidebar's editor does: Claude is told what changed.
                let done = entry.status == "completed";
                let mut edited = entries.to_vec();
                edited[step].status = if done { "pending" } else { "completed" }.into();
                let edit = Action::EditTodo { chat: None, items: edited };
                let mut work = vec![if done { item("󰄱", IRIS, "Mark to do", "", edit) } else { item("󰄬", IRIS, "Mark done", "", edit) }];
                work.extend(TODO_WORK.iter().map(|w| ask(w, IRIS)));
                let mut check: Vec<_> = TODO_ASK.iter().map(|a| ask(a, FOAM)).collect();
                check.push(item("󰉾", FOAM, "Ask about it…", "", draft(format!("> Todo: {}", entry.content))));
                let hide = Action::HideTodo { chat: None, widget: None, item: Some(entry.content.clone()), hidden: true };
                let pin = pin(chat.id, widget::PLAN, chat.widget(widget::PLAN), &entry.content);
                vec![work, check, unhook(chat.id, widget::PLAN, entry), vec![pin, item("󰈉", ROSE, "Hide", "", hide)]]
            }
            MenuFor::Item(owner, place, at) => {
                let w = self.shown(self.chat(owner)?.widgets.get(place)?);
                let entry = w.items.get(at)?;
                let mut does = Vec::new();
                if let Some(click) = &entry.click {
                    let action = Action::ClickItem { chat: Some(owner), id: w.id.clone(), item: entry.content.clone() };
                    // What it would run, before it is run.
                    let (icon, label) = if widget::url(click) { ("󰏌", "Open in the browser".into()) } else { ("󰐊", format!("Run: {}", short(click))) };
                    does.push(item(icon, IRIS, &label, "", action));
                }
                let note = if entry.note.is_empty() { String::new() } else { format!(" ({})", entry.note) };
                let about = format!("> {}: {}{note}", if w.title.is_empty() { &w.id } else { &w.title }, entry.content);
                let hide = Action::HideTodo { chat: Some(owner), widget: Some(w.id.clone()), item: Some(entry.content.clone()), hidden: true };
                does.extend(unhook(owner, &w.id, entry));
                vec![does, vec![item("󰉾", FOAM, "Ask about it…", "", draft(about))], vec![pin(owner, &w.id, Some(w), &entry.content), item("󰈉", ROSE, "Hide", "", hide)]]
            }
            MenuFor::Widget(owner, place) => {
                let own = self.chat(owner)?.widgets.get(place)?;
                let w = self.shown(own);
                let set = |set: &dyn Fn(&mut action::WidgetSet)| Action::widget(owner, &w.id, set);
                let hook = |event: &str, hook: &str| set(&|s| s.hooks = Some([(event.to_string(), hook.to_string())].into()));
                let mut live = vec![match w.hooks.get("add").map(String::as_str) {
                    Some("") => item("󰂚", FOAM, "Pop up new items", "", hook("add", widget::ON_ADD)),
                    None | Some(widget::ON_ADD) => item("󰂛", GOLD, "No popup for new items", "", hook("add", "")),
                    Some(other) => item("󰓛", GOLD, &format!("Stop on add: {}", short(other)), "", hook("add", "")),
                }];
                for (event, what) in w.hooks.iter().filter(|(event, _)| *event != "add") {
                    live.push(item("󰓛", GOLD, &format!("Stop on {event}: {}", short(what)), "", hook(event, "")));
                }
                if let Some(command) = &w.command {
                    live.push(item("󰑐", FOAM, "Refresh now", "", set(&|s| s.command = Some(command.clone()))));
                    live.push(item("󰓛", GOLD, &format!("Stop running: {}", short(command)), "", set(&|s| s.command = Some(String::new()))));
                }
                let fold = if own.collapsed { item("󰅀", IRIS, "Unfold", "", set(&|s| s.collapsed = Some(false))) } else { item("󰅂", IRIS, "Fold", "", set(&|s| s.collapsed = Some(true))) };
                let mut place = vec![fold];
                for (glyph, label, by) in [("󰁝", "Move up", -1), ("󰁅", "Move down", 1)] {
                    if let Some(to) = self.list_beside(owner, &w.id, by) {
                        place.push(item(glyph, IRIS, label, "", Action::MoveWidget { chat: Some(owner), id: w.id.clone(), to }));
                    }
                }
                let remove = item("󰅖", LOVE, "Remove", "", Action::RemoveWidget { chat: Some(owner), id: w.id.clone() });
                vec![place, live, if w.id == widget::PLAN { vec![] } else { vec![remove] }]
            }
            MenuFor::Tab(id) => {
                let chat = self.chat(id)?;
                let chat_id = Some(id);
                let alone = !self.grouped(id);
                let pin = Action::Pin { chat: chat_id, pinned: !chat.pinned, tab: false };
                let own = vec![
                    item("󰏫", IRIS, "Rename", "Ctrl+R", Action::StartRename { chat: chat_id, tab: false }),
                    if chat.pinned { item("󰐄", IRIS, "Unpin", "", pin) } else { item("󰐃", IRIS, "Pin", "", pin) },
                    item("󰘬", IRIS, "Fork", "", Action::Fork { chat: chat_id, parent: None }),
                ];
                let mut place = Vec::new();
                if id != self.active {
                    place.push(item("󰤼", GOLD, "Open beside", "", Action::Split { down: false, with: chat_id }));
                    place.push(item("󰤻", GOLD, "Open below", "", Action::Split { down: true, with: chat_id }));
                }
                if chat.open && (!alone || self.tabs.len() > 1) {
                    place.push(page("󰉒", GOLD, "Move to tab", "󰅂", MenuFor::MoveTo(id)));
                }
                place.push(page("󰉋", GOLD, "Move to folder", "󰅂", MenuFor::FileTo(id)));
                // Read-only, and what a schedule sends to it.
                let mut runs = vec![if chat.schedule.is_some() {
                    item("󰥔", FOAM, "Change schedule…", "", Action::StartSchedule { chat: chat_id })
                } else {
                    item("󰥔", FOAM, "Schedule…", "", Action::StartSchedule { chat: chat_id })
                }];
                if let Some(s) = &chat.schedule {
                    runs.push(item("󰐊", FOAM, "Run now", "", Action::RunSchedule { chat: chat_id }));
                    let pause = Action::Schedule { chat: chat_id, cron: None, text: None, paused: Some(!s.paused) };
                    runs.push(if s.paused { item("󰐊", FOAM, "Resume", "", pause) } else { item("󰏤", FOAM, "Pause", "", pause) });
                    runs.push(item("󰅖", FOAM, "Unschedule", "", Action::Schedule { chat: chat_id, cron: Some(String::new()), text: None, paused: None }));
                }
                runs.push(if chat.read_only {
                    item("󰏫", FOAM, "Make writable", "", Action::ReadOnly { chat: chat_id, on: false })
                } else {
                    item("󰌾", FOAM, "Make read-only", "", Action::ReadOnly { chat: chat_id, on: true })
                });
                let out = vec![
                    // For other agents: `drawer ctl … --chat N`.
                    item("󰐣", FOAM, &format!("Copy chat ID ({id})"), "", Action::CopyChatId { chat: id }),
                    item("󰈇", FOAM, "Export as markdown…", "", Action::Export { chat: chat_id, path: None }),
                ];
                let mut close = Vec::new();
                if !chat.open {
                    close.push(item("󰆴", LOVE, "Delete", "", Action::Delete { chat: chat_id }));
                } else if !chat.pinned {
                    close.push(item("󰅖", LOVE, "Close", "Ctrl+W", Action::Close { chat: chat_id, tab: false }));
                }
                if alone && chat.open {
                    close.push(page("󰅖", LOVE, "Close tabs", "󰅂", MenuFor::CloseTabs(id)));
                }
                vec![own, place, runs, out, close]
            }
            MenuFor::Group(id) => {
                let chat_id = Some(id);
                let pinned = self.tab_chats(id).iter().any(|&c| self.chat(c).is_some_and(|c| c.pinned));
                let pin = Action::Pin { chat: chat_id, pinned: !pinned, tab: true };
                let own = vec![
                    item("󰏫", IRIS, "Rename tab", "Ctrl+B r", Action::StartRename { chat: chat_id, tab: true }),
                    if pinned { item("󰐄", IRIS, "Unpin", "", pin) } else { item("󰐃", IRIS, "Pin", "", pin) },
                    page("󰉋", GOLD, "Move to folder", "󰅂", MenuFor::FileTo(id)),
                ];
                let mut close = vec![page("󰅖", LOVE, "Close tabs", "󰅂", MenuFor::CloseTabs(id))];
                if self.tab_chats(id).iter().any(|&c| self.chat(c).is_some_and(|c| !c.pinned)) {
                    close.insert(0, item("󰅖", LOVE, "Close tab", "", Action::Close { chat: chat_id, tab: true }));
                }
                vec![own, close]
            }
            MenuFor::FileTo(id) => {
                let chat = self.chat(id)?;
                // A tab of several goes as a whole.
                let tab = chat.open && self.grouped(id);
                let file = |folder: Option<String>| Action::FileChat { chat: Some(id), folder, tab };
                let mut groups = vec![back(if tab { MenuFor::Group(id) } else { MenuFor::Tab(id) })];
                let folders = self.folders().into_iter().filter(|f| chat.in_folder.as_ref() != Some(f));
                // shortcut: the first dozen folders; drag reaches the rest.
                groups.push(folders.take(12).map(|f| item("󰉋", GOLD, &f, "", file(Some(f.clone())))).collect());
                let mut new = vec![item("󰉗", GOLD, "New folder…", "", Action::NewFolder { chat: Some(id), tab, parent: None })];
                if let Some(parent) = &chat.in_folder {
                    new.push(item("󰉗", GOLD, "New sub-folder…", "", Action::NewFolder { chat: Some(id), tab, parent: Some(parent.clone()) }));
                }
                if chat.in_folder.is_some() {
                    new.push(item("󰉒", GOLD, "Out of the folder", "", file(None)));
                }
                groups.push(new);
                groups
            }
            MenuFor::Folder(at) => {
                let folder = self.folders().get(at)?.clone();
                let folded = self.folded_folders.contains(&folder);
                let fold = Action::Folder { folder: folder.clone(), to: None, folded: Some(!folded) };
                vec![
                    vec![
                        item("󰏫", IRIS, "Rename", "", Action::StartRenameFolder { folder: folder.clone() }),
                        if folded { item("󰅀", IRIS, "Open", "", fold) } else { item("󰅂", IRIS, "Fold", "", fold) },
                        // A folder lives while a chat is in it: the chat on screen starts this one.
                        item("󰉗", GOLD, "New sub-folder, for the chat on screen", "", Action::NewFolder { chat: None, tab: false, parent: Some(folder.clone()) }),
                    ],
                    vec![item("󰅖", LOVE, "Remove the folder (what is in it goes up a level)", "", Action::Folder { folder, to: Some(String::new()), folded: None })],
                ]
            }
            MenuFor::MoveTo(id) => {
                let own = self.tab_chats(id);
                let tabs = self.tab_order().into_iter().filter(|front| !own.contains(front));
                let move_to = |to: Option<usize>| Action::MoveChat { chat: Some(id), to };
                let mut groups = vec![back(MenuFor::Tab(id))];
                if own.len() > 1 {
                    groups.push(vec![item("󰐕", GOLD, "A tab of its own", "", move_to(None))]);
                }
                // shortcut: the first dozen; drag reaches the rest. Scroll the menu if that bites.
                groups.push(tabs.take(12).map(|front| item("󰓩", GOLD, &self.tab_title(front), "", move_to(Some(front)))).collect());
                groups
            }
            MenuFor::CloseTabs(id) => {
                let chat_id = Some(id);
                // Only offered when there is something there to close.
                let order = self.tab_order();
                let own = self.tab_chats(id);
                let at = order.iter().position(|c| own.contains(c)).unwrap_or(0);
                let unpinned =
                    |tabs: &[usize]| tabs.iter().flat_map(|&t| self.tab_chats(t)).any(|c| self.chat(c).is_some_and(|c| !c.pinned));
                let mut close = Vec::new();
                if unpinned(&order[at + 1..]) {
                    close.push(item("󰅖", LOVE, "To the right", "", Action::CloseTabs { chat: chat_id, side: Side::Right }));
                }
                if unpinned(&order[..at]) {
                    close.push(item("󰅖", LOVE, "To the left", "", Action::CloseTabs { chat: chat_id, side: Side::Left }));
                }
                close.push(item("󰅖", LOVE, "All", "", Action::CloseTabs { chat: chat_id, side: Side::All }));
                vec![back(if self.grouped(id) { MenuFor::Group(id) } else { MenuFor::Tab(id) }), close]
            }
        };
        let close = |d: &mut Self, _: &gpui::MouseDownEvent, _: &mut Window, cx: &mut Context<Self>| {
            d.dispatch(Action::CloseMenus, cx);
        };
        Some(
            div()
                .absolute()
                .top_0()
                .left_0()
                .size_full()
                .occlude()
                .on_mouse_down(gpui::MouseButton::Left, cx.listener(close))
                .on_mouse_down(gpui::MouseButton::Right, cx.listener(close))
                .child(gpui::deferred(gpui::anchored().position(position).child(ui::context_menu(groups))))
                .into_any_element(),
        )
    }
}

/// `text` cut to a menu row's length.
fn short(text: &str) -> String {
    if text.chars().count() > 40 { text.chars().take(39).chain(['…']).collect() } else { text.to_string() }
}

/// "Remember this": the agent keeps the point for good, in memory and, when it
/// is about how to work, in the skill it belongs to.
const REMEMBER: &str = "Remember this from now on. Save it to your memory, and if it is about how to work (here or in general), \
add it to the skill it belongs in, or a new skill, so every future chat follows it. Tell me where you put it.";

/// The ready-made questions on a message: menu label, then what is sent under the quote.
const ASK: [(&str, &str); 6] = [
    ("Explain this", "Explain this in plain words: what it does and why."),
    ("Why this way?", "Why this way? What did you weigh, and what would make you choose otherwise?"),
    ("Alternatives?", "What are the alternatives, with their trade-offs? Recommend one."),
    ("What could go wrong?", "What could go wrong with this? Edge cases, risks, and what you did not check."),
    ("How do you know?", "How do you know this is right? Show the evidence, or check it now."),
    ("Make it simpler", "Make this simpler and shorter, keeping what matters."),
];

/// What a todo step's menu tells Claude to do with it: icon, label, then what
/// is sent, `{step}` standing for the step's text.
const TODO_WORK: [(&str, &str, &str); 2] = [
    ("󰐊", "Do this next", "Work on this step next: \"{step}\"."),
    ("󰙅", "Break it down", "Break this step into smaller ones in your todo list: \"{step}\"."),
];

/// The ready-made questions on a todo step, written as `TODO_WORK` is.
const TODO_ASK: [(&str, &str, &str); 3] = [
    ("󰄭", "Was it done?", "Check on this step of your todo list: \"{step}\". Is it really done? Show the evidence: what changed, what you ran and its result. If not, say what is left and fix the list."),
    ("󰅐", "Where does it stand?", "Where does this step stand: \"{step}\"? What is done, what is left, and is anything blocking it?"),
    ("󰋗", "Still needed?", "Is this step still needed: \"{step}\"? If not, drop it from the list and say why."),
];

/// Quoted text longer than this is cut: Claude has the message in its context.
const QUOTE_CHARS: usize = 2000;

/// `text` as a markdown quote, cut at `QUOTE_CHARS`.
fn quote(text: &str) -> String {
    let mut cut: String = text.trim().chars().take(QUOTE_CHARS).collect();
    if text.trim().chars().count() > QUOTE_CHARS {
        cut.push('…');
    }
    cut.lines().map(|l| if l.is_empty() { ">".to_string() } else { format!("> {l}") }).collect::<Vec<_>>().join("\n")
}

#[cfg(test)]
mod tests {
    #[test]
    fn quotes_every_line_and_cut_long_ones() {
        assert_eq!(super::quote("a\n\nb\n"), "> a\n>\n> b");
        let long = "x".repeat(super::QUOTE_CHARS + 5);
        assert!(super::quote(&long).ends_with("x…"));
    }
}
