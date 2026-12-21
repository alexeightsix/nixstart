//! What the control socket can ask without changing anything: the drawer's
//! state, a chat's messages, the files "@" would offer, and waiting for a
//! turn to end.

use std::time::{Duration, Instant, UNIX_EPOCH};

use gpui::Context;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::action::{Reply, respond};
use super::footer::notes;
use super::prompt::{COMPLETIONS, browse};
use super::search::copy_text;
use super::*;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(tag = "query", rename_all = "snake_case", deny_unknown_fields)]
pub enum Query {
    /// The window (`visible`, `push`, `width`, `percent`, `text_size`, `view`), `active` (the
    /// focused pane's chat), `panes` (the chats on screen, each with its place as shares of the
    /// whole: `x`, `y`, `width`, `height`), `zoomed`, `tabs` in order (`title`, `chat`: the one it
    /// shows, `chats`: each chat in it with `chat`, `title`, `pinned`, `busy`, `unread`,
    /// `waiting`), every chat in `chats` (open or in
    /// history, with `folder` (where it works), `in_folder`, `read_only`, `scheduled`, `parent`: the
    /// chat that started it, `children`: the chats it started), `folders` (of
    /// the chat list, in tree order: `path` (names joined by `/`), `name`, `parent`, `depth`, `folded`,
    /// `count`: its chats and those of its sub-folders), `history_open` (the history page is shown), `stored` sessions of both agents (after `toggle_history`), `models` (each agent's) and
    /// `hidden_models`, `usage` (tokens by day and model, after `toggle_usage`), `schedules` (each chat
    /// with a schedule or runs: `chat`, `title`, `cron`, `paused`, `next`, `runs` (how many it kept)
    /// and its `last_runs`, the 20 newest, oldest first: the `runs` query has them all),
    /// `talking` (the chat read aloud), `shared_widgets` (each with `id`, `title`, `items` and the
    /// `chats` showing it),
    /// `renaming`, `search`, `finder` (while open: `source`, `query`, `total`, `matches`, `selected`
    /// and the first 50 `results`, each with `index`, `id`, `source`, `title`, `detail`), `focused`, `menu`, `footer_menu`, `completion`, `mcp`, `skills` (each
    /// skill there is: `name`, `description`, `loaded` into new chats' prompts); and `chat`: that
    /// chat's `busy`, `waiting`, `queued` (prompts not answered yet), `prompt` (text, Neovim
    /// mode), `vim` (vim editing on), `files`, `settings` (id, current, options), `permission`,
    /// `question`, `notes` (saved messages), `tags` (each with its count), `todo` (the todo list: `content`, `status`), `widgets` (the
    /// sidebar's other lists, with `items`, `hidden` and `error`: why a command failed; `shared: true` for a shared one), `expanded`, `meta`
    /// (model, context, tokens, limits), `in_folder`, `breadcrumb` (where it is, as the header shows
    /// it: each segment's `kind` (`folder`, `project`, `parent`, `chat`), `label`, and its `folder`
    /// or `chat`), `parent`, `children`, `read_only`, `schedule` (`cron`, `text`,
    /// `paused`, `since`, `next`), `messages` (count), `commands`.
    State { chat: Option<usize> },
    /// `messages` from index `from`: each with `index`, `kind` (user, agent, thought, plan,
    /// question, tool, error) and `text` (what its copy button copies); tools add `title`,
    /// `tool_kind`, `status`, `waiting`, `parent`; questions add `answer`, `waiting`; user
    /// messages `files`; saved ones `noted`; hidden ones `hidden`; tagged ones `tags`.
    Messages { chat: Option<usize>, from: Option<usize> },
    /// `files`: what `@pattern` would offer: the chat folder's files, or any folder's entries for
    /// a path from `/` or `~`.
    Files { chat: Option<usize>, pattern: String, limit: Option<usize> },
    /// Blocks until the chat's turn ends or it needs the user, or `timeout` seconds (600 by
    /// default). `reason`: `done`, `permission`, `question` or `timeout`; `permission`,
    /// `question`; `messages` since the last user message. A chat not working answers at once
    /// with `done` and the last turn's messages.
    Wait { chat: Option<usize>, timeout: Option<f64> },
    /// `notifications`, oldest first: every time a chat asked for the user (`urgent`) or finished
    /// a turn, with `chat`, `title`, `body` and `at` (Unix seconds); only those after `since`
    /// when given. The last 200 are kept, across restarts.
    Notifications { since: Option<u64> },
    /// `runs`: the chat's scheduled runs, oldest first, from index `from`, `limit` of them at
    /// most (all by default), each with `index`, `at` and `end` (Unix seconds), `status`
    /// (`running`, `done`, `failed`, `skipped`, `lost`), `input`, `output` and `cost` (USD);
    /// and `total`, how many it kept (750 at most, the oldest dropped first).
    Runs { chat: Option<usize>, from: Option<usize>, limit: Option<usize> },
}

impl Query {
    /// For `drawer ctl <name>`, which must tell queries from actions.
    pub const NAMES: [&str; 6] = ["state", "messages", "files", "wait", "notifications", "runs"];
}

/// How many of a chat's runs `state` shows, the newest.
const LAST_RUNS: usize = 20;

/// Runs `from` on, `limit` of them at most, for the socket.
fn run_rows(runs: &[crate::schedule::Run], from: usize, limit: usize) -> Vec<Value> {
    let rows = runs.iter().enumerate().skip(from).take(limit);
    rows.map(|(index, r)| json!({ "index": index, "at": r.at, "end": r.end, "status": r.status, "input": r.input, "output": r.output, "cost": r.cost, "cpu": r.load.cpu, "memory": r.load.peak, "window": r.load.window, "share": r.load.share })).collect()
}

/// A `wait` not answered yet.
pub(super) struct Waiter {
    chat: usize,
    until: Instant,
    reply: Reply,
}

impl Drawer {
    pub(super) fn query(&mut self, query: Query, reply: Reply, cx: &mut Context<Self>) {
        let answer = |result| {
            reply.send(respond(result)).ok();
        };
        match query {
            Query::State { chat } => answer(self.chat_id(chat).map(|id| self.state(id))),
            Query::Notifications { since } => answer(Ok(json!({
                "notifications": self.notifications.iter().filter(|n| since.is_none_or(|s| n.at > s)).collect::<Vec<_>>(),
            }))),
            Query::Runs { chat, from, limit } => answer(self.chat_id(chat).map(|id| {
                let runs = &self.chat(id).expect("checked").runs;
                let from = from.unwrap_or(0);
                json!({ "chat": id, "total": runs.len(), "runs": run_rows(runs, from, limit.unwrap_or(usize::MAX)) })
            })),
            Query::Messages { chat, from } => answer(self.chat_id(chat).map(|id| {
                let chat = self.chat(id).expect("checked");
                json!({ "chat": id, "messages": messages(chat, from.unwrap_or(0)) })
            })),
            Query::Files { chat, pattern, limit } => match self.chat_id(chat) {
                Ok(id) => self.files(id, pattern, limit.unwrap_or(COMPLETIONS), reply, cx),
                Err(e) => answer(Err(e)),
            },
            Query::Wait { chat, timeout } => match self.chat_id(chat) {
                Ok(id) => {
                    // Nothing running (or already waiting on the user) answers at once.
                    match wait_reason(self.chat(id).expect("checked")) {
                        Some(reason) => answer(Ok(self.waited(id, reason))),
                        None => {
                            let until = Instant::now() + Duration::from_secs_f64(timeout.unwrap_or(600.).clamp(0., 86_400.));
                            self.waiters.push(Waiter { chat: id, until, reply });
                        }
                    }
                }
                Err(e) => answer(Err(e)),
            },
        }
    }

    /// Answers the waits whose chat stopped or needs the user, or whose
    /// time is up. Called on a timer.
    pub fn check_waiters(&mut self) {
        let now = Instant::now();
        for waiter in std::mem::take(&mut self.waiters) {
            let reason = match self.chat(waiter.chat) {
                None => {
                    waiter.reply.send(respond(Err(format!("chat {} was deleted", waiter.chat)))).ok();
                    continue;
                }
                Some(chat) => wait_reason(chat).or((now >= waiter.until).then_some("timeout")),
            };
            match reason {
                Some(reason) => {
                    waiter.reply.send(respond(Ok(self.waited(waiter.chat, reason)))).ok();
                }
                None => self.waiters.push(waiter),
            }
        }
    }

    /// A wait's answer: why it ended, what waits on the user, and the
    /// messages since the last of the user's.
    fn waited(&self, id: usize, reason: &str) -> Value {
        let chat = self.chat(id).expect("checked");
        let from = chat.messages.iter().rposition(|m| matches!(m, Message::User { .. })).unwrap_or(0);
        json!({
            "chat": id,
            "reason": reason,
            "permission": permission(chat),
            "question": question(chat),
            "messages": messages(chat, from),
        })
    }

    /// The files "@`query`" lists: from / or ~ any folder's, else the
    /// chat's folder's, listed off the UI thread the first time.
    fn files(&mut self, id: usize, query: String, limit: usize, reply: Reply, cx: &mut Context<Self>) {
        let send = move |files: Vec<String>| {
            reply.send(respond(Ok(json!({ "files": files })))).ok();
        };
        if query.starts_with('/') || query.starts_with('~') {
            return send(browse(&query).into_iter().take(limit).collect());
        }
        let folder = self.folder(self.chat(id).expect("checked"));
        if let Some(files) = self.file_lists.get(&folder).filter(|f| !f.is_empty()) {
            return send(chat::match_files(files, &query, limit).into_iter().cloned().collect());
        }
        cx.spawn(async move |this, cx| {
            let listed = {
                let folder = folder.clone();
                cx.background_executor().spawn(async move { files::files_in(&folder) }).await
            };
            send(chat::match_files(&listed, &query, limit).into_iter().cloned().collect());
            this.update(cx, |d, _| d.file_lists.insert(folder, Rc::new(listed))).ok();
        })
        .detach();
    }

    fn state(&self, id: usize) -> Value {
        let chat = self.chat(id).expect("checked");
        let tabs: Vec<Value> = self
            .tab_order()
            .into_iter()
            .map(|id| {
                let chats: Vec<Value> = self
                    .tab_chats(id)
                    .into_iter()
                    .filter_map(|id| self.chat(id))
                    .map(|c| {
                        json!({ "chat": c.id, "title": c.title, "pinned": c.pinned, "busy": c.busy, "unread": c.unread, "waiting": c.waiting() })
                    })
                    .collect();
                json!({ "chat": id, "title": self.tab_title(id), "chats": chats })
            })
            .collect();
        let tab = self.tab();
        let places = if tab.zoomed { vec![(self.active, [0., 0., 1., 1.])] } else { tab.layout.rects() };
        let panes: Vec<Value> =
            places.into_iter().map(|(id, [x, y, w, h])| json!({ "chat": id, "x": x, "y": y, "width": w, "height": h })).collect();
        let chats: Vec<Value> = self
            .chats
            .iter()
            .map(|c| {
                let updated = c.updated.duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
                json!({
                    "chat": c.id, "title": c.title, "agent": c.agent, "open": c.open, "pinned": c.pinned,
                    "folder": self.folder(c), "messages": c.messages.len(), "updated": updated,
                    "in_folder": c.in_folder, "read_only": c.read_only, "scheduled": c.schedule.is_some(),
                    "parent": c.parent, "children": self.children(c.id),
                })
            })
            .collect();
        let stored: Vec<Value> = self
            .stored
            .iter()
            .map(|s| json!({ "session": s.id, "agent": s.agent, "title": s.title, "folder": s.cwd, "updated": s.updated }))
            .collect();
        let settings: Vec<Value> = chat
            .settings
            .iter()
            .map(|s| {
                let options: Vec<Value> = s.options.iter().map(|(value, name)| json!({ "value": value, "name": name })).collect();
                json!({ "id": s.id, "name": s.name, "current": s.current, "options": options })
            })
            .collect();
        let completion = (id == self.active).then(|| self.completion()).flatten().map(|c| {
            let items: Vec<&str> = c.items.iter().map(|(label, _)| label.as_str()).collect();
            json!({ "title": c.title, "items": items, "pick": self.pick.min(c.items.len() - 1) })
        });
        let footer_menu = self.footer_menu.map(|m| serde_json::to_value(m).unwrap_or_default());
        let mcp: Vec<Value> = self.mcp.iter().map(|(name, status)| json!({ "name": name, "status": status })).collect();
        json!({
            "visible": self.visible,
            "push": self.push,
            "width": self.width,
            "percent": self.width as f32 * 100. / self.area.w as f32,
            "text_size": self.text_size,
            "opacity": self.opacity,
            "transparent": self.transparent,
            "filter_order": conversation::filter_order(&self.filter_order),
            "agent_key": self.agent_key,
            "view": match self.view {
                View::Chat => "chat",
                View::Settings => "settings",
                View::Usage => "usage",
                View::Todos => "todos",
                View::Schedules => "schedules",
                View::History => "history",
            },
            "active": self.active,
            "panes": panes,
            "zoomed": tab.zoomed,
            "tab_side": self.tab_side,
            "banner_position": self.banner_position,
            "tabs_collapsed": self.tabs_collapsed,
            "diff_split": self.diff_split,
            "todos_board": self.todos_board,
            "schedules_graph": self.schedules_graph,
            "notifications": self.notifications.len(),
            "shared_widgets": self.shared_widgets.iter().map(|w| {
                let mut shared = serde_json::to_value(w).unwrap_or_default();
                shared["chats"] = json!(super::widgets::users(&self.chats, &w.id));
                shared
            }).collect::<Vec<_>>(),
            "prompt_height": self.prompt_height,
            "todo_sidebar": {
                "left": self.todo_left,
                "collapsed": self.todo_collapsed,
                "width": self.todo_width,
                "filter": self.todo_filter,
                "editing": self.todo_edit.as_ref().map(|(id, p)| json!({ "chat": id, "text": p.text })),
            },
            "voice": self.voice_state(),
            "talking": self.talking(),
            "models": self.models,
            "hidden_models": self.hidden_models,
            "usage": self.usage,
            // Each chat with a schedule or with runs, and its newest runs, oldest first: all of them is up to 750 a chat.
            "schedules": self.chats.iter().filter(|c| c.schedule.is_some() || !c.runs.is_empty()).map(|c| {
                let s = c.schedule.as_ref();
                json!({
                    "chat": c.id,
                    "title": c.title,
                    "cron": s.map(|s| &s.cron),
                    "paused": s.map(|s| s.paused),
                    "next": s.filter(|s| !s.paused).and_then(|s| s.next(crate::schedule::now(), self.utc_offset)),
                    "runs": c.runs.len(),
                    "last_runs": run_rows(&c.runs, c.runs.len().saturating_sub(LAST_RUNS), LAST_RUNS),
                })
            }).collect::<Vec<_>>(),
            "tabs": tabs,
            "chats": chats,
            "folders": self.folders().into_iter().map(|f| json!({
                "path": f,
                "name": super::folders::name(&f),
                "parent": super::folders::parent(&f),
                "depth": super::folders::depth(&f),
                "folded": self.folded_folders.contains(&f),
                "count": self.chats.iter().filter(|c| c.in_folder.as_deref().is_some_and(|p| super::folders::within(p, &f))).count(),
            })).collect::<Vec<_>>(),
            "history_open": self.view == View::History,
            "stored": stored,
            "renaming": self.renaming.as_ref().map(|(id, p)| json!({ "chat": id, "text": p.text, "tags_of": self.tagging })),
            "search": self.search.as_ref().map(|s| json!({ "query": s.prompt.text, "matches": s.matches, "current": s.current })),
            "finder": self.finder.as_ref().map(|f| f.state()),
            "focused": self.focused,
            "menu": self.menu,
            "footer_menu": footer_menu,
            "completion": completion,
            "mcp": mcp,
            "skills": session::skills()
                .iter()
                .map(|s| json!({ "name": s.name, "description": s.description, "loaded": self.skills.contains(&s.name) }))
                .collect::<Vec<_>>(),
            "chat": {
                "chat": id,
                "title": chat.title,
                "folder": self.folder(chat),
                "busy": chat.busy,
                "waiting": chat.waiting(),
                "unread": chat.unread,
                "queued": self.sessions.get(&id).map_or(0, |s| s.queued()),
                "prompt": { "text": chat.prompt.text, "mode": chat.prompt.mode },
                "vim": chat.vim,
                "voice": chat.voice,
                "muted": chat.muted,
                "agent": chat.agent,
                "in_folder": chat.in_folder,
                "breadcrumb": self.breadcrumb_json(chat.id),
                "parent": chat.parent,
                "children": self.children(chat.id),
                "read_only": chat.read_only,
                // With the next time it runs (Unix seconds), within a week and a day.
                "schedule": chat.schedule.as_ref().map(|s| {
                    let mut json = json!(s);
                    json["next"] = json!(s.next(crate::schedule::now(), self.utc_offset));
                    json
                }),
                // What the agent has not been told yet: messages from this one on.
                "unseen": chat.unseen,
                "filter": chat.filter,
                "todo_hidden": chat.todo_hidden,
                "files": chat.files,
                "shell_output_pending": !chat.shell_context.is_empty(),
                "settings": settings,
                "permission": permission(chat),
                "question": question(chat),
                "answers": super::answers::state(chat),
                "notes": notes(chat),
                "tags": chat.tag_counts(),
                "todo": chat.todo(),
                // A shared one as it shows: the shared list, with the chat's place and fold.
                "widgets": chat.widgets.iter().map(|w| match w.shared {
                    true => {
                        let mut shown = serde_json::to_value(self.shown(w)).unwrap_or_default();
                        (shown["shared"], shown["order"], shown["moved"], shown["collapsed"]) = (json!(true), json!(w.order), json!(w.moved), json!(w.collapsed));
                        shown
                    }
                    false => serde_json::to_value(w).unwrap_or_default(),
                }).collect::<Vec<_>>(),
                // The todo list changed since the user's last message.
                "todo_turn": chat.todo_turn,
                "quest": chat.quest,
                "expanded": self.expanded.iter().filter(|(c, _)| *c == id).map(|(_, i)| i).collect::<Vec<_>>(),
                "meta": chat.meta,
                "messages": chat.messages.len(),
                "commands": chat.commands.iter().map(|c| &c.name).collect::<Vec<_>>(),
            },
        })
    }
}

/// Why a wait on `chat` would end now: it needs the user, or it is not working.
pub(super) fn wait_reason(chat: &Chat) -> Option<&'static str> {
    if permission(chat).is_some() {
        Some("permission")
    } else if question(chat).is_some() {
        Some("question")
    } else if !chat.busy {
        Some("done")
    } else {
        None
    }
}

/// Messages from `from` on, as JSON.
pub(super) fn messages(chat: &Chat, from: usize) -> Vec<Value> {
    chat.messages
        .iter()
        .enumerate()
        .skip(from)
        .map(|(i, m)| {
            let mut json = message(i, m, chat.bookmarks.contains(&i));
            if chat.hidden.contains(&i) {
                json["hidden"] = true.into();
            }
            let tags = chat.tags_of(i);
            if !tags.is_empty() {
                json["tags"] = json!(tags);
            }
            json
        })
        .collect()
}

/// A message as JSON: its index, kind and text (what its copy button copies),
/// with what else a reader needs to act on it.
pub(super) fn message(index: usize, m: &Message, noted: bool) -> Value {
    let mut json = json!({ "index": index, "kind": m.kind(), "text": copy_text(m) });
    if noted {
        json["noted"] = true.into();
    }
    match m {
        Message::User { files, .. } if !files.is_empty() => json["files"] = json!(files),
        Message::Tool { title, kind, status, parent, approval, .. } => {
            json["title"] = json!(chat::tool_title(title, kind));
            json["tool_kind"] = json!(kind);
            json["status"] = json!(status);
            if parent.is_some() {
                json["parent"] = json!(parent);
            }
            json["waiting"] = approval.is_some().into();
        }
        Message::Question { answer, request, .. } => {
            json["answer"] = json!(answer);
            json["waiting"] = request.is_some().into();
        }
        _ => {}
    }
    json
}

/// The permission request waiting in `chat`, with its numbered choices.
fn permission(chat: &Chat) -> Option<Value> {
    chat.messages.iter().enumerate().rev().find_map(|(i, m)| match m {
        Message::Tool { approval: Some(a), title, kind, input, .. } => {
            let choices: Vec<Value> = a
                .choices
                .iter()
                .enumerate()
                .map(|(n, c)| json!({ "n": n + 1, "id": c.id, "name": c.name, "kind": c.kind }))
                .collect();
            Some(json!({ "message": i, "title": chat::tool_title(title, kind), "input": input, "choices": choices }))
        }
        _ => None,
    })
}

/// The question waiting in `chat`: its fields, options and picks.
fn question(chat: &Chat) -> Option<Value> {
    chat.messages.iter().enumerate().rev().find_map(|(i, m)| match m {
        Message::Question { form, picked, request: Some(_), .. } => {
            let fields: Vec<Value> = form
                .fields
                .iter()
                .enumerate()
                .map(|(f, field)| {
                    let options: Vec<Value> =
                        field.options.iter().map(|(value, about)| json!({ "value": value, "description": about })).collect();
                    json!({
                        "field": f, "key": field.key, "title": field.title, "description": field.description,
                        "multi": field.multi, "free_text": field.options.is_empty(),
                        "options": options, "picked": picked.get(f),
                    })
                })
                .collect();
            Some(json!({ "message": i, "text": form.message, "fields": fields }))
        }
        _ => None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::agent::{self, Event::*};

    fn examples() -> Vec<Query> {
        vec![
            Query::State { chat: Some(1) },
            Query::Messages { chat: None, from: Some(3) },
            Query::Files { chat: None, pattern: "src/ma".into(), limit: Some(5) },
            Query::Wait { chat: Some(2), timeout: Some(30.) },
            Query::Notifications { since: Some(1) },
            Query::Runs { chat: Some(2), from: Some(10), limit: Some(20) },
        ]
    }

    #[test]
    fn runs_page_from_an_index() {
        let mut chat = Chat::new(1);
        for _ in 0..30 {
            chat.start_run(crate::schedule::RunStatus::Skipped);
        }
        let rows = run_rows(&chat.runs, 30 - LAST_RUNS, LAST_RUNS);
        assert_eq!((rows.len(), &rows[0]["index"], &rows[19]["index"], &rows[0]["status"]), (20, &json!(10), &json!(29), &json!("skipped")));
        assert_eq!(run_rows(&chat.runs, 28, usize::MAX).len(), 2);
        assert!(run_rows(&chat.runs, 40, 5).is_empty());
    }

    #[test]
    fn every_query_round_trips() {
        use super::super::action::Request;
        let examples = examples();
        for query in &examples {
            let json = serde_json::to_string(query).unwrap();
            assert_eq!(Request::parse(&json), Ok(Request::Query(query.clone())), "{json}");
        }
        let named: Vec<String> = examples.iter().map(|q| serde_json::to_value(q).unwrap()["query"].as_str().unwrap().into()).collect();
        let all = super::super::action::tests::variants::<Query>("query");
        assert_eq!(named, all, "every query needs an example, in order");
        assert_eq!(Query::NAMES.map(String::from).to_vec(), all);
    }

    #[test]
    fn waits_end_when_the_turn_does_or_the_user_is_needed() {
        let mut chat = Chat::new(1);
        chat.send("hi".into());
        chat.busy = true;
        assert_eq!(wait_reason(&chat), None);
        let ask = Permission {
            request: json!(1),
            tool: agent::ToolCall { id: "t".into(), title: Some("Bash".into()), ..Default::default() },
            choices: vec![agent::Choice { id: "allow".into(), name: "Yes".into(), kind: "allow_once".into() }],
        };
        chat.apply(ask);
        assert_eq!(wait_reason(&chat), Some("permission"));
        assert_eq!(permission(&chat).unwrap()["choices"][0], json!({ "n": 1, "id": "allow", "name": "Yes", "kind": "allow_once" }));
        chat.apply(TextDelta("Done.".into()));
        chat.apply(TurnDone { stop_reason: "end_turn".into(), input: 1, output: 1 });
        assert_eq!(wait_reason(&chat), Some("done"));
    }

    #[test]
    fn messages_are_json() {
        let mut chat = Chat::new(1);
        chat.send("hi".into());
        chat.apply(Tool(agent::ToolCall {
            id: "t".into(),
            kind: Some("execute".into()),
            input: Some("ls".into()),
            output: Some("a".into()),
            status: Some("completed".into()),
            ..Default::default()
        }));
        chat.bookmarks = vec![0];
        let all = messages(&chat, 0);
        assert_eq!(all[0], json!({ "index": 0, "kind": "user", "text": "hi", "noted": true }));
        assert_eq!(
            all[1],
            json!({ "index": 1, "kind": "tool", "text": "ls\na", "title": "execute", "tool_kind": "execute", "status": "completed", "waiting": false })
        );
        assert_eq!(messages(&chat, 1).len(), 1);
    }
}
