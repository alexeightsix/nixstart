//! Scheduled and read-only chats ("add scheduled chats (cron)", "scheduled
//! chats are read only", "i should be able to run them, pause, delete,
//! fork"): setting a schedule, running it once a minute and on demand, and
//! what a read-only chat shows in place of its prompt.

use gpui::{AnyElement, Context, div, prelude::*, px, rgb};

use super::*;
use crate::schedule::{self, RunStatus, Schedule};

/// Seconds between samples of a running run's processes.
const SAMPLE: u64 = 5;
/// A due run held for lack of tokens is tried again this often (seconds), this many times in all.
const RETRY: u64 = 600;
const TRIES: u32 = 6;

impl Drawer {
    /// Sets, changes or takes away chat `id`'s schedule (Action::Schedule).
    pub(super) fn set_schedule(
        &mut self,
        id: usize,
        cron: Option<String>,
        text: Option<String>,
        paused: Option<bool>,
        cx: &mut Context<Self>,
    ) -> Result<(), String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        if cron.as_deref().is_some_and(|c| c.trim().is_empty()) {
            self.chat_mut(id).expect("checked").schedule = None;
            cx.notify();
            return Ok(());
        }
        let cron = cron.map(|c| c.split_whitespace().collect::<Vec<_>>().join(" "));
        if let Some(cron) = &cron {
            schedule::check(cron)?;
        }
        let old = chat.schedule.clone();
        let draft = chat.prompt.text.trim().to_string();
        let text = text.filter(|t| !t.trim().is_empty());
        // What it sends: as given, else what it sent, else the draft in its prompt.
        let from_draft = text.is_none() && old.is_none();
        let text = text.or(old.as_ref().map(|s| s.text.clone())).or((!draft.is_empty()).then_some(draft));
        let text = text.ok_or("nothing to send: give `text`, or write the message in the chat's prompt first")?;
        let cron = cron.or(old.as_ref().map(|s| s.cron.clone())).ok_or("say when: `cron`, as `0 9 * * 1-5`")?;
        let was_paused = old.as_ref().is_some_and(|s| s.paused);
        let paused = paused.unwrap_or(was_paused);
        // Set, or back from a pause: only the times from now on run.
        let since = match &old {
            Some(old) if !(was_paused && !paused) => old.since,
            _ => schedule::now(),
        };
        if from_draft {
            self.set_prompt(id, String::new(), cx);
        }
        let chat = self.chat_mut(id).expect("checked");
        chat.schedule = Some(Schedule { cron, text, paused, since });
        chat.read_only = true;
        cx.notify();
        Ok(())
    }

    /// Whether chat `id`'s next run fits in what is left of Claude's windows,
    /// if it takes what its last run did ("check token usage before … look
    /// at the last run and predict"). Codex chats, and windows not known
    /// lately, are not checked.
    fn budget(&self, id: usize) -> Result<(), String> {
        let Some(chat) = self.chat(id).filter(|c| c.agent == agent::Agent::Claude) else { return Ok(()) };
        // shortcut: an hour-old reading is taken as unknown; windows only empty as time goes.
        let Some((_, l)) = self.claude_limits.filter(|(at, _)| schedule::now().saturating_sub(*at) < 3600) else { return Ok(()) };
        schedule::fits((l.five_hour, l.seven_day), chat.runs.iter().rev().find_map(|r| r.load.share))
    }

    /// Sends chat `id`'s scheduled message now; not while it still works on
    /// the last, nor without the tokens it needs.
    pub(super) fn run_schedule(&mut self, id: usize, cx: &mut Context<Self>) -> Result<(), String> {
        self.budget(id).map_err(|why| format!("not enough tokens left: {why}"))?;
        let window = self.claude_limits.map(|(_, l)| (l.five_hour, l.seven_day));
        let chat = self.chat_mut(id).ok_or("no such chat")?;
        let schedule = chat.schedule.as_mut().ok_or("the chat has no schedule")?;
        schedule.since = schedule::now();
        let text = schedule.text.clone();
        if chat.busy {
            chat.start_run(RunStatus::Skipped);
            return Err("it is still working on its last run".into());
        }
        self.scheduled_send = true;
        let sent = self.run(Action::Send { chat: Some(id), text: Some(text), files: Vec::new() }, cx);
        self.scheduled_send = false;
        if let Some(chat) = self.chat_mut(id) {
            let claude = chat.agent == agent::Agent::Claude;
            chat.start_run(if sent.is_ok() { RunStatus::Running } else { RunStatus::Failed });
            if let Some(run) = chat.current_run().filter(|r| r.status == RunStatus::Running) {
                run.load.window = window.filter(|_| claude);
                run.load.sample(&schedule::processes(id), true);
            }
        }
        sent.map(|_| ())
    }

    /// Every few seconds, what the running runs' processes use.
    fn sample_runs(&mut self, now: u64) {
        if now < self.sampled_at + SAMPLE {
            return;
        }
        self.sampled_at = now;
        for chat in &mut self.chats {
            let id = chat.id;
            if let Some(run) = chat.current_run().filter(|r| r.status == RunStatus::Running) {
                // shortcut: reads /proc on the UI thread, a few ms; move it off if runs pile up.
                run.load.sample(&schedule::processes(id), false);
            }
        }
    }

    /// From the tick: samples the running runs; once a minute, sends what is
    /// due. A run without the tokens it needs waits, tried every `RETRY`
    /// seconds; after `TRIES` it is given up, with a red error in its chat.
    pub fn run_schedules(&mut self, cx: &mut Context<Self>) {
        let now = schedule::now();
        self.sample_runs(now);
        if now / 60 == self.scheduled_at {
            return;
        }
        self.scheduled_at = now / 60;
        if !self.chats.iter().any(|c| c.schedule.is_some()) {
            return;
        }
        // Summer time comes and goes.
        self.utc_offset = schedule::offset();
        let offset = self.utc_offset;
        let due: Vec<usize> = self.chats.iter().filter(|c| c.schedule.as_ref().is_some_and(|s| s.due(now, offset))).map(|c| c.id).collect();
        for id in due {
            if let Err(why) = self.budget(id) {
                let (tries, last) = self.held.get(&id).copied().unwrap_or_default();
                if tries > 0 && now < last + RETRY {
                    continue;
                }
                if tries + 1 < TRIES {
                    self.held.insert(id, (tries + 1, now));
                    continue;
                }
                self.held.remove(&id);
                if let Some(chat) = self.chat_mut(id) {
                    if let Some(s) = chat.schedule.as_mut() {
                        s.since = now;
                    }
                    chat.start_run(RunStatus::NoTokens);
                    let text = format!("A scheduled run was stopped: not enough tokens left ({why}). Tried {TRIES} times, {} minutes apart.", RETRY / 60);
                    chat.messages.push(Message::Error(text.into()));
                    cx.notify();
                }
                continue;
            }
            self.held.remove(&id);
            if let Err(e) = self.run_schedule(id, cx)
                && let Some(chat) = self.chat_mut(id)
            {
                chat.messages.push(Message::Error(format!("A scheduled run was skipped: {e}.").into()));
                cx.notify();
            }
        }
    }

    /// The card asking when (Action::StartSchedule): a cron line, ready-made times.
    pub(super) fn start_schedule(&mut self, id: usize, cx: &mut Context<Self>) -> Result<(), String> {
        let chat = self.chat(id).ok_or("no such chat")?;
        if chat.schedule.is_none() && chat.prompt.text.trim().is_empty() {
            return Err("write the message to send in the prompt first, then schedule it".into());
        }
        let cron = chat.schedule.as_ref().map_or(schedule::PRESETS[2].1.to_string(), |s| s.cron.clone());
        self.open_field(Field::Cron(id), cron, cx);
        Ok(())
    }

    /// The schedule card, while its field is open.
    pub(super) fn schedule_card(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let Some(Field::Cron(id)) = self.field else { return None };
        let (_, prompt) = self.renaming.as_ref()?;
        let chat = self.chat(id)?;
        let field = div().w(px(320.)).px_3().py_2().rounded_lg().border_1().border_color(white(0x18)).font_family(MONO).child(text_field(prompt));
        let presets = schedule::PRESETS.iter().enumerate().map(|(i, (label, cron))| {
            let cron = cron.to_string();
            ui::chip(("preset", i), *label, prompt.text.trim() == cron).on_click(cx.listener(move |d, _, _, cx| {
                d.open_field(Field::Cron(id), cron.clone(), cx);
            }))
        });
        let body = div()
            .flex()
            .flex_col()
            .gap_2()
            .child(field)
            .child(div().flex().flex_wrap().gap_1().w(px(320.)).children(presets))
            .into_any_element();
        let text = chat.schedule.as_ref().map_or(chat.prompt.text.trim(), |s| s.text.as_str());
        let first = text.lines().next().unwrap_or("");
        let when = Schedule { cron: prompt.text.clone(), text: String::new(), paused: false, since: 0 };
        let note = match schedule::check(&prompt.text) {
            Err(e) => e,
            Ok(()) => {
                let now = schedule::now();
                let next = when.next(now, self.utc_offset).map_or("not within a week".into(), |at| schedule::when(at, now, self.utc_offset));
                format!("Next: {next}. Sends “{}”. The chat becomes read-only.", short(first, 60))
            }
        };
        let on = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let cancel = ui::chip("schedule-cancel", "Cancel (Esc)", false).on_click(on(Action::CancelRename));
        let save = Action::Schedule { chat: Some(id), cron: Some(prompt.text.clone()), text: None, paused: None };
        let save = ui::chip("schedule-save", "Schedule (Enter)", true).on_click(cx.listener(move |d, _, _, cx| match d.run(save.clone(), cx) {
            Ok(_) => d.finish_rename(None),
            Err(e) => d.show_toast(&e, cx),
        }));
        Some(panes::ask("When should it run?".into(), Some(body), note.into(), cancel, save))
    }

    /// In place of the prompt of a read-only chat: its schedule, and what can be done.
    pub(super) fn read_only_bar(&self, cx: &mut Context<Self>) -> AnyElement {
        let chat = self.active_chat();
        let id = Some(chat.id);
        let on = |action: Action| cx.listener(move |d: &mut Self, _, _, cx| d.dispatch(action.clone(), cx));
        let fork = ui::chip("ro-fork", "󰘬 Fork to write", false).on_click(on(Action::Fork { chat: id, parent: None }));
        let (head, text, chips) = match &chat.schedule {
            Some(s) => {
                let now = schedule::now();
                let next = if s.paused {
                    "paused".to_string()
                } else {
                    s.next(now, self.utc_offset).map_or("next: not within a week".into(), |at| format!("next {}", schedule::when(at, now, self.utc_offset)))
                };
                let (glyph, color) = history::schedule_mark(chat).expect("scheduled");
                let head = div()
                    .flex()
                    .items_center()
                    .gap_2()
                    .child(div().font_family(MONO).text_color(rgb(color)).child(glyph))
                    .child(div().font_family(MONO).text_color(rgb(TEXT)).child(s.cron.clone()))
                    .child(div().text_color(rgb(MUTED)).child(format!("· {next}")));
                let pause = Action::Schedule { chat: id, cron: None, text: None, paused: Some(!s.paused) };
                let chips = vec![
                    ui::chip("ro-run", "󰐊 Run now", false).on_click(on(Action::RunSchedule { chat: id })),
                    ui::chip("ro-pause", if s.paused { "󰐊 Resume" } else { "󰏤 Pause" }, s.paused).on_click(on(pause)),
                    ui::chip("ro-when", "󰥔 Change time", false).on_click(on(Action::StartSchedule { chat: id })),
                    fork,
                    ui::chip("ro-delete", "󰆴 Delete", false).on_click(on(Action::Delete { chat: id })),
                ];
                (head.into_any_element(), Some(s.text.clone()), chips)
            }
            None => {
                let head = div().flex().items_center().gap_2().text_color(rgb(SUBTLE)).child(div().font_family(MONO).child("󰌾")).child("Read-only");
                let writable = ui::chip("ro-writable", "󰏫 Make writable", false).on_click(on(Action::ReadOnly { chat: id, on: false }));
                (head.into_any_element(), None, vec![writable, fork])
            }
        };
        div()
            .flex_none()
            .mx_3()
            .mb_2()
            .px_3()
            .py_2()
            .flex()
            .flex_col()
            .gap_2()
            .rounded_xl()
            .border_1()
            .border_color(white(0x14))
            .text_sm()
            .child(head)
            .children(text.map(|t| div().max_h(px(66.)).overflow_hidden().text_color(rgb(SUBTLE)).child(t)))
            .child(div().flex().flex_wrap().gap_1().children(chips))
            .into_any_element()
    }
}

/// `text` cut to `chars`.
fn short(text: &str, chars: usize) -> String {
    if text.chars().count() > chars { text.chars().take(chars - 1).chain(['…']).collect() } else { text.to_string() }
}
