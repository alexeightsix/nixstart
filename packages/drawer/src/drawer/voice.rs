//! Voice in the drawer (voice.rs is the sound and the models): replies read
//! aloud as they are written, dictation into the prompt, and the check of the
//! mic and the speakers in the settings.

use std::time::Duration;

use gpui::{AnyElement, Context, div, prelude::*, px};

use super::*;
use crate::settings::{Language, VoiceHook};
use crate::voice::{self, Audio, Listener, SILENCE, Speaker};

/// How long the check listens to the mic.
const TEST: Duration = Duration::from_secs(4);

#[derive(Default)]
pub(super) struct Voice {
    /// Started by the first thing read.
    speaker: Option<Speaker>,
    /// Each piece handed to the speaker, by its number: its chat, and its
    /// message when read from the play button (or `read_message`).
    said: Vec<(u64, usize, Option<usize>)>,
    /// How far each chat was read: its message, and the byte in it.
    read: HashMap<usize, (usize, usize)>,
    /// The mic, open for this.
    mic: Option<(Listener, Dictation)>,
    /// The mic closed: what was said is being written down.
    writing: bool,
    /// What the last check found, and what it heard.
    pub(super) audio: Option<Audio>,
    heard: Option<String>,
    ticking: bool,
    /// The settings' spoken commands, and the language they and the reading are in.
    pub(super) hooks: Vec<VoiceHook>,
    pub(super) language: Language,
    /// The voice replies are read in: one of `voice::VOICES`. Saved.
    pub(super) name: &'static str,
    /// The commands turned off, by their words: until when (Unix seconds), or with no
    /// end. Saved, so an off outlives a restart.
    pub(super) off: std::collections::BTreeMap<String, Option<u64>>,
}

/// The times a spoken command can be turned off for, in minutes, as the settings offer them.
const HOOK_OFFS: [(u64, &str); 3] = [(15, "15 min"), (60, "1 h"), (480, "8 h")];

/// Now, in Unix seconds.
fn now() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

/// Whether `words` is off in `off` at `now`: with no end, or until when. An end
/// passed counts as on.
fn hook_off_at(off: &std::collections::BTreeMap<String, Option<u64>>, words: &str, now: u64) -> Option<Option<u64>> {
    off.get(words).copied().filter(|until| until.is_none_or(|t| t > now))
}

/// `minutes` as the settings say it: "40 min", "2 h", "7 h 59 min".
fn minutes_left(minutes: u64) -> String {
    match (minutes / 60, minutes % 60) {
        (0, m) => format!("{m} min"),
        (h, 0) => format!("{h} h"),
        (h, m) => format!("{h} h {m} min"),
    }
}

/// What the mic is open for.
#[derive(Clone, Copy, PartialEq)]
enum Dictation {
    /// Chat `chat`'s prompt, sent at once with `send`.
    Prompt { chat: usize, send: bool },
    /// The check in the settings.
    Test,
}

impl Drawer {
    /// Reads chat `id`'s replies aloud from now on, or no longer.
    pub(super) fn set_voice(&mut self, id: usize, on: bool, cx: &mut Context<Self>) {
        let Some(chat) = self.chat_mut(id) else { return };
        chat.voice = on;
        chat.muted = false;
        // From here on, not what was there before.
        let end = (chat.messages.len(), 0);
        self.voice.read.insert(id, end);
        if on {
            self.voice.speaker.get_or_insert_with(|| Speaker::new(self.voice.language.code(), self.voice.name)).say(String::new());
            self.tick_voice(cx);
        } else {
            self.hush(cx);
        }
        cx.notify();
    }

    /// Mutes chat `id`, as a browser's tab: what it is saying stops, and what
    /// it writes while muted is never read.
    pub(super) fn mute(&mut self, id: usize, muted: bool, cx: &mut Context<Self>) {
        if muted && self.talking() == Some(id) {
            self.hush(cx);
        }
        let Some(chat) = self.chat_mut(id) else { return };
        // One only reading a message aloud has nothing more to say.
        chat.muted = muted && chat.voice;
        let end = (chat.messages.len(), 0);
        self.voice.read.insert(id, end);
        cx.notify();
    }

    /// The chat being read aloud.
    pub(super) fn talking(&self) -> Option<usize> {
        self.heard().map(|(chat, _)| chat)
    }

    /// The chat and play-button message of the piece being read now.
    fn heard(&self) -> Option<(usize, Option<usize>)> {
        heard(&self.voice.said, self.voice.speaker.as_ref()?.now()?)
    }

    /// Whether chat `id`'s message `message` is being read aloud from its play
    /// button: only while its own pieces are, not what is said after them.
    pub(super) fn playing(&self, id: usize, message: usize) -> bool {
        self.heard() == Some((id, Some(message)))
    }

    /// Reads chat `id`'s message `message` aloud, alone: what was being read stops.
    pub(super) fn read_message(&mut self, id: usize, message: usize, text: &str, cx: &mut Context<Self>) {
        self.hush(cx);
        self.speak(id, Some(message), voice::pieces(text, 0, true).0, cx);
    }

    /// Hands pieces of chat `id` (of its `message`, from the play button) to the speaker.
    fn speak(&mut self, id: usize, message: Option<usize>, pieces: Vec<String>, cx: &mut Context<Self>) {
        if !self.speaking() {
            self.voice.said.clear();
        }
        let (language, name) = (self.voice.language.code(), self.voice.name);
        let speaker = self.voice.speaker.get_or_insert_with(|| Speaker::new(language, name));
        for piece in pieces {
            self.voice.said.push((speaker.say(piece), id, message));
        }
        self.tick_voice(cx);
    }

    /// Reads `text` (markdown), of chat `id`, aloud, after what is being read.
    pub(super) fn say(&mut self, id: usize, text: &str, cx: &mut Context<Self>) {
        self.speak(id, None, voice::pieces(text, 0, true).0, cx);
    }

    /// Falls silent.
    pub(super) fn hush(&mut self, cx: &mut Context<Self>) {
        if let Some(speaker) = &self.voice.speaker {
            speaker.stop();
        }
        cx.notify();
    }

    /// Reads what chat `id`'s Claude has written since, sentence by sentence;
    /// with `done`, up to its end.
    pub(super) fn read_on(&mut self, id: usize, done: bool, cx: &mut Context<Self>) {
        let Some(chat) = self.chat(id).filter(|c| c.voice && !c.muted) else { return };
        let count = chat.messages.len();
        let (mut at, mut from) = self.voice.read.get(&id).copied().unwrap_or((count, 0));
        if at > count {
            // Rewound past it.
            (at, from) = (count, 0);
        }
        let mut said = Vec::new();
        while let Some(message) = chat.messages.get(at) {
            let last = at + 1 == count;
            if let Message::Agent(text) = message {
                let (pieces, to) = voice::pieces(text, from.min(text.len()), done || !last);
                said.extend(pieces);
                from = to;
            }
            // The last one may still grow.
            if last {
                break;
            }
            (at, from) = (at + 1, 0);
        }
        self.voice.read.insert(id, (at, from));
        if !said.is_empty() {
            self.speak(id, None, said, cx);
        }
    }

    pub(super) fn speaking(&self) -> bool {
        self.voice.speaker.as_ref().is_some_and(|s| s.left() > 0)
    }

    pub(super) fn listening(&self) -> bool {
        self.voice.mic.is_some()
    }

    /// The chat whose prompt the mic is open for.
    pub(super) fn dictating(&self) -> Option<usize> {
        match self.voice.mic {
            Some((_, Dictation::Prompt { chat, .. })) => Some(chat),
            _ => None,
        }
    }

    /// Opens the mic to type by voice into chat `id`'s prompt, or closes it
    /// and writes what was said there (and sends it, with `send`).
    pub(super) fn dictate(&mut self, id: usize, send: bool, cx: &mut Context<Self>) -> Result<(), String> {
        if let Some((mic, what)) = self.voice.mic.take() {
            // Shift+F2 also sends what plain F2 began, and the other way round.
            let what = if let Dictation::Prompt { chat, .. } = what { Dictation::Prompt { chat, send } } else { what };
            self.write_down(mic, what, cx);
            return Ok(());
        }
        if self.voice.writing {
            return Err("still writing down what was said before".into());
        }
        self.listen(Dictation::Prompt { chat: id, send }, cx);
        Ok(())
    }

    /// Closes the mic and forgets what it heard.
    pub(super) fn cancel_dictation(&mut self, cx: &mut Context<Self>) {
        self.voice.mic = None;
        cx.notify();
    }

    /// Looks at the sound setup first: an absent mic would stay open forever, silent.
    fn listen(&mut self, what: Dictation, cx: &mut Context<Self>) {
        // Not to hear itself.
        self.hush(cx);
        cx.spawn(async move |this, cx| {
            let audio = cx.background_executor().spawn(async { voice::audio() }).await;
            this.update(cx, |d, cx| {
                let problem = audio.mic_problem.is_some();
                d.voice.audio = Some(audio);
                if problem {
                    if what != Dictation::Test {
                        // Voice, the page's last section, says what is wrong and offers the fix.
                        d.view = View::Settings;
                        d.settings_scroll.scroll_to_bottom();
                    }
                } else if d.voice.mic.is_none() {
                    match Listener::start() {
                        Ok(mic) => d.voice.mic = Some((mic, what)),
                        Err(e) => d.show_toast(&e, cx),
                    }
                    d.tick_voice(cx);
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    fn write_down(&mut self, mic: Listener, what: Dictation, cx: &mut Context<Self>) {
        self.voice.writing = true;
        let peak = mic.peak();
        let text = mic.finish();
        cx.notify();
        cx.spawn(async move |this, cx| {
            let text = cx.background_executor().spawn(async move { text.join().unwrap_or_else(|_| Err("dictation failed".into())) }).await;
            this.update(cx, |d, cx| {
                d.voice.writing = false;
                match (what, text) {
                    (Dictation::Test, text) => d.voice.heard = Some(verdict(peak, text)),
                    (_, Err(e)) => d.show_toast(&e, cx),
                    (_, Ok(text)) if text.is_empty() => d.show_toast("No words heard", cx),
                    (Dictation::Prompt { chat, send }, Ok(text)) => {
                        let (text, hook) = spoken_hook(&text, &d.live_hooks());
                        if !text.is_empty() {
                            d.type_in(chat, &text, send && hook.is_none(), cx);
                        }
                        if let Some((words, hook)) = hook {
                            d.run_voice_hook(chat, &words, &hook, cx);
                        }
                    }
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    /// The commands heard now: in the voice's language, and not turned off.
    fn live_hooks(&self) -> Vec<VoiceHook> {
        self.voice.hooks.iter().filter(|h| h.language == self.voice.language && self.hook_off(&h.words).is_none()).cloned().collect()
    }

    /// Turns spoken command `words` on, or off: for `minutes`, or with no end.
    pub(super) fn set_voice_hook(&mut self, words: &str, on: bool, minutes: Option<u64>, cx: &mut Context<Self>) -> Result<(), String> {
        if !self.voice.hooks.iter().any(|h| h.words == words) {
            return Err(format!("no spoken command “{words}” (the settings file's voice_hooks)"));
        }
        let now = now();
        // Ends passed are on again: forget them, so the saved list stays short.
        self.voice.off.retain(|_, until| until.is_none_or(|t| t > now));
        if on {
            self.voice.off.remove(words);
        } else {
            self.voice.off.insert(words.into(), minutes.map(|m| now.saturating_add(m.saturating_mul(60))));
            self.redraw_at_hook_ends(cx);
        }
        cx.notify();
        Ok(())
    }

    /// Redraws when each timed off ends, so the settings show the hook on again.
    pub(super) fn redraw_at_hook_ends(&self, cx: &mut Context<Self>) {
        let now = now();
        for &until in self.voice.off.values().flatten().filter(|&&t| t > now) {
            cx.spawn(async move |this, cx| {
                cx.background_executor().timer(Duration::from_secs(until - now)).await;
                this.update(cx, |_, cx| cx.notify()).ok();
            })
            .detach();
        }
    }

    /// Reads aloud and hears commands in `language` from now on.
    pub(super) fn set_language(&mut self, language: Language, cx: &mut Context<Self>) {
        if language != self.voice.language {
            self.voice.language = language;
            // Its server reads in one language: the next piece starts the new one.
            self.voice.speaker = None;
            self.voice.said.clear();
        }
        cx.notify();
    }

    /// Reads aloud in voice `name` from now on.
    pub(super) fn set_voice_name(&mut self, name: &str, cx: &mut Context<Self>) -> Result<(), String> {
        let name = voice::VOICES.into_iter().find(|v| *v == name).ok_or_else(|| format!("no voice “{name}”; there are {}", voice::VOICES.join(", ")))?;
        if name != self.voice.name {
            self.voice.name = name;
            // Its server reads in one voice: the next piece starts the new one.
            self.voice.speaker = None;
            self.voice.said.clear();
        }
        cx.notify();
        Ok(())
    }

    /// Runs the hook said as `words` in chat `id`: an action, or `$ command`.
    fn run_voice_hook(&mut self, id: usize, words: &str, hook: &str, cx: &mut Context<Self>) {
        if hook.trim().starts_with('$') {
            let out = self.hook_shell(id, "voice", "said", hook, words.into(), String::new(), cx);
            let name = format!("“{words}”");
            cx.spawn(async move |this, cx| {
                if let Err(e) = out.await {
                    this.update(cx, |d, cx| d.show_toast(&format!("{name}: {e}"), cx)).ok();
                }
            })
            .detach();
        } else if let Err(e) = widgets::hook_action(hook, &[], id).and_then(|action| self.run(action, cx)) {
            self.show_toast(&format!("“{words}”: {e}"), cx);
        }
    }

    /// Puts `text` at the caret of chat `id`'s prompt, and sends it all with `send`.
    fn type_in(&mut self, id: usize, text: &str, send: bool, cx: &mut Context<Self>) {
        let shown = self.current_buffer() == buffer(id);
        let Some(chat) = self.chat_mut(id) else { return };
        let (whole, at) = insert(&chat.prompt.text, chat.prompt.cursor, text);
        if send {
            self.set_prompt(id, String::new(), cx);
            self.dispatch(Action::Send { chat: Some(id), text: Some(whole), files: Vec::new() }, cx);
        } else if shown {
            (chat.prompt.text, chat.prompt.cursor) = (whole.clone(), at);
            self.nvim.replace(&whole, at);
        } else {
            self.set_prompt(id, whole, cx);
        }
    }

    /// Reads the sound setup for the settings page.
    pub(super) fn look_at_audio(&mut self, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            let audio = cx.background_executor().spawn(async { voice::audio() }).await;
            this.update(cx, |d, cx| {
                d.voice.audio = Some(audio);
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    /// Checks the mic and the speakers: what they are set to, then a few
    /// seconds of listening. `mic`: turns that one on first.
    pub(super) fn check_audio(&mut self, mic: Option<action::OwnMic>, cx: &mut Context<Self>) {
        (self.voice.heard, self.voice.mic) = (None, None);
        cx.spawn(async move |this, cx| {
            if let Some(mic) = mic {
                let what = if mic == action::OwnMic::Laptop { "laptop-mic" } else { "meeting" };
                let on = move || std::process::Command::new("control-panel").args(["ctl", what, "on"]).status();
                let on = cx.background_executor().spawn(async move { on() }).await;
                if !on.is_ok_and(|s| s.success()) {
                    this.update(cx, |d, cx| d.show_toast("That mic did not turn on", cx)).ok();
                }
                // The headphones' mic appears once their link has changed.
                cx.background_executor().timer(Duration::from_secs(2)).await;
            }
            this.update(cx, |d, cx| d.listen(Dictation::Test, cx)).ok();
            cx.background_executor().timer(TEST).await;
            this.update(cx, |d, cx| {
                if let Some((mic, what)) = d.voice.mic.take_if(|(_, what)| *what == Dictation::Test) {
                    d.write_down(mic, what, cx);
                }
            })
            .ok();
        })
        .detach();
    }

    /// Redraws while there is something to hear: the mic's level, and whether
    /// it is still reading; and says what went wrong.
    fn tick_voice(&mut self, cx: &mut Context<Self>) {
        if std::mem::replace(&mut self.voice.ticking, true) {
            return;
        }
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(100)).await;
                let more = this.update(cx, |d, cx| {
                    if let Some(e) = d.voice.speaker.as_ref().and_then(Speaker::error) {
                        d.show_toast(&e, cx);
                    }
                    // A pause after words writes them down, with no key.
                    if let Some((mic, what)) = d.voice.mic.take_if(|(mic, _)| mic.paused()) {
                        d.write_down(mic, what, cx);
                    }
                    cx.notify();
                    d.voice.ticking = d.speaking() || d.listening();
                    d.voice.ticking
                });
                if !matches!(more, Ok(true)) {
                    break;
                }
            }
        })
        .detach();
    }

    /// The line over the composer while the mic is open, or being written down.
    pub(super) fn voice_line(&self, cx: &Context<Self>) -> Option<AnyElement> {
        let line = div().px_5().pt_2().flex().items_center().gap_2().text_xs().text_color(rgb(SUBTLE));
        match &self.voice.mic {
            Some((mic, Dictation::Prompt { .. })) => {
                let cancel = Self::act(cx, Action::CancelDictation);
                Some(
                    line.child(div().font_family(MONO).text_color(rgb(LOVE)).child("󰍬"))
                        .child(meter(mic.level()))
                        .child(div().flex_1().child("Listening. A pause writes it here (F2 at once), Shift+F2 sends it, Esc drops it."))
                        .child(ui::chip("dictation-cancel", "Cancel", false).on_click(move |_, window, cx| cancel(window, cx)))
                        .into_any_element(),
                )
            }
            None if self.voice.writing => Some(line.child("Writing down what you said…").into_any_element()),
            _ => None,
        }
    }

    /// The voice part of the settings page.
    pub(super) fn voice_prefs(&self, cx: &Context<Self>) -> AnyElement {
        let button = |id: &'static str, label: &'static str, action: Action| {
            let f = Self::act(cx, action);
            ui::chip(id, label, true).on_click(move |_, window, cx| f(window, cx))
        };
        let testing = matches!(self.voice.mic, Some((_, Dictation::Test)));
        let line = |icon: &'static str, color: u32, text: String| {
            div()
                .flex()
                .gap_2()
                .text_xs()
                .text_color(rgb(SUBTLE))
                .child(div().flex_none().font_family(MONO).text_color(rgb(color)).child(icon))
                .child(div().flex_1().min_w_0().child(text))
        };
        let status = |name: &str, device: &Option<String>, problem: &Option<String>| match problem {
            Some(problem) => line("󰀦", GOLD, problem.clone()),
            None => line("󰗠", FOAM, format!("{name}: {}", device.as_deref().unwrap_or("none"))),
        };
        let audio = self.voice.audio.as_ref();
        div()
            .pt_4()
            .flex()
            .flex_col()
            .gap_2()
            .child(div().text_lg().text_color(rgb(TEXT)).child("Voice"))
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .gap_2()
                    .child(button("voice-check", "Check the mic", Action::CheckAudio { mic: None }))
                    .child(button("voice-say", "Test the speakers", Action::Say { text: "This is how replies sound when they are read aloud.".into() }))
                    .when(audio.is_some_and(|a| a.laptop), |d| {
                        d.child(button("voice-laptop", "Use the laptop mic", Action::CheckAudio { mic: Some(action::OwnMic::Laptop) }))
                    })
                    .when(audio.is_some_and(|a| a.headset), |d| {
                        d.child(button("voice-meeting", "Use the headphones' mic", Action::CheckAudio { mic: Some(action::OwnMic::Headphones) }))
                    }),
            )
            .children(audio.map(|a| status("Mic", &a.mic, &a.mic_problem)))
            .children(audio.map(|a| status("Sound", &a.speaker, &a.speaker_problem)))
            .when_some(self.voice.mic.as_ref().filter(|_| testing), |d, (mic, _)| {
                d.child(div().flex().items_center().gap_2().text_xs().text_color(rgb(TEXT)).child(meter(mic.level())).child("Say something…"))
            })
            .children(self.voice.heard.clone().map(|heard| line("󰍬", IRIS, heard)))
            .child(div().pt_2().text_sm().text_color(rgb(TEXT)).child("Language"))
            .child(div().flex().gap_2().children(Language::ALL.map(|language| {
                let f = Self::act(cx, Action::VoiceLanguage { language });
                ui::chip(("voice-language", language as usize), language.name(), language == self.voice.language).on_click(move |_, window, cx| f(window, cx))
            })))
            .child(line("󰗊", MUTED, "Replies are read in it, and spoken commands heard in it. Dictation hears any language.".into()))
            .child(div().pt_2().text_sm().text_color(rgb(TEXT)).child("Voice"))
            .child(div().flex().flex_wrap().gap_2().children(voice::VOICES.into_iter().enumerate().map(|(i, name)| {
                let f = Self::act(cx, Action::VoiceName { name: name.into() });
                ui::chip(("voice-name", i), name.replace('_', " "), name == self.voice.name).on_click(move |_, window, cx| f(window, cx))
            })))
            .child(div().pt_2().text_sm().text_color(rgb(TEXT)).child("Spoken commands"))
            .child(line("󰍬", MUTED, "Said at the end of a dictation, they run instead of being typed. They are set in the settings file (voice_hooks).".into()))
            .children(self.voice.hooks.iter().enumerate().map(|(i, hook)| self.voice_hook_row(i, hook, cx)))
            .child(div().text_xs().text_color(rgb(MUTED)).child("The voice and dictation run on this computer. No sound leaves it."))
            .into_any_element()
    }

    /// A spoken command in the settings: what it does, and turning it off or on.
    fn voice_hook_row(&self, i: usize, hook: &VoiceHook, cx: &Context<Self>) -> AnyElement {
        let off = self.hook_off(&hook.words);
        let act = |on: bool, minutes: Option<u64>| {
            let f = Self::act(cx, Action::VoiceHook { words: hook.words.clone(), on, minutes });
            move |_: &gpui::ClickEvent, window: &mut gpui::Window, cx: &mut gpui::App| f(window, cx)
        };
        let heard = off.is_none() && hook.language == self.voice.language;
        let state = match off {
            None => String::new(),
            Some(None) => " · off".into(),
            Some(Some(until)) => format!(" · off for {}", minutes_left(until.saturating_sub(now()).div_ceil(60))),
        };
        let offs = HOOK_OFFS.iter().enumerate().map(|(j, &(minutes, label))| ui::chip(("voice-hook-off", i * 8 + j), label, false).on_click(act(false, Some(minutes))));
        let offs = offs.chain([ui::chip(("voice-hook-off", i * 8 + 7), "Off", false).on_click(act(false, None))]);
        div()
            .flex()
            .items_center()
            .gap_2()
            .text_xs()
            .child(div().flex_none().font_family(MONO).text_color(rgb(MUTED)).child(hook.language.code()))
            .child(div().flex_1().min_w_0().text_color(rgb(if heard { TEXT } else { MUTED })).child(format!("“{}” → {}{state}", hook.words, hook.run)))
            .when(off.is_some(), |d| d.child(ui::chip(("voice-hook", i), "Turn on", false).on_click(act(true, None))))
            .when(off.is_none(), |d| d.child(div().flex_none().text_color(rgb(MUTED)).child("Off for")).child(ui::segmented(offs)))
            .into_any_element()
    }

    /// Whether spoken command `words` is off now: with no end, or until when (Unix seconds).
    fn hook_off(&self, words: &str) -> Option<Option<u64>> {
        hook_off_at(&self.voice.off, words, now())
    }

    /// For `state`.
    pub(super) fn voice_state(&self) -> serde_json::Value {
        serde_json::json!({
            "speaking": self.speaking(),
            "listening": self.listening(),
            "writing": self.voice.writing,
            "level": self.voice.mic.as_ref().map(|(mic, _)| mic.level()),
            "audio": self.voice.audio,
            "heard": self.voice.heard,
            "language": self.voice.language,
            "voice": self.voice.name,
            "voices": voice::VOICES,
            "hooks": self.voice.hooks.iter().map(|h| serde_json::json!({
                "words": h.words,
                "run": h.run,
                "language": h.language,
                "on": self.hook_off(&h.words).is_none(),
                "off_minutes": self.hook_off(&h.words).flatten().map(|t| t.saturating_sub(now()).div_ceil(60)),
                // When it is on again (Unix seconds); null while on, or off with no end.
                "back_at": self.hook_off(&h.words).flatten(),
            })).collect::<Vec<_>>(),
        })
    }
}

/// The chat and play-button message of piece `now`, among those `said`.
/// Pieces no chat said (the voice starting) are not there.
fn heard(said: &[(u64, usize, Option<usize>)], now: u64) -> Option<(usize, Option<usize>)> {
    said.iter().find(|(number, ..)| *number == now).map(|&(_, chat, message)| (chat, message))
}

/// How loud the mic is, as five bars. Speech peaks well under full scale, so
/// the steps are closer together at the bottom.
fn meter(level: f32) -> impl IntoElement {
    let steps = [SILENCE, 0.03, 0.08, 0.2, 0.45];
    div().flex_none().flex().items_end().gap(px(2.)).children(steps.into_iter().enumerate().map(move |(i, step)| {
        div().w(px(3.)).h(px(4. + 2. * i as f32)).rounded_full().bg(if level >= step { rgb(FOAM).into() } else { ui::theme::white(0x20) })
    }))
}

/// What the check says of a mic that peaked at `peak` and gave `text`.
fn verdict(peak: f32, text: Result<String, String>) -> String {
    match text {
        _ if peak < SILENCE => "The mic is on but gave only silence. Look for a mute switch on it, or pick another one in the control panel.".into(),
        Ok(text) if text.is_empty() => format!("The mic works (level {:.0}%), but no words were heard.", peak * 100.),
        Ok(text) => format!("The mic works. Heard: “{text}”"),
        Err(e) => format!("The mic works, but dictation does not: {e}"),
    }
}

/// `text` without the hook words it ends with (the longest that match, case
/// and punctuation aside), and those words with their hook.
fn spoken_hook(text: &str, hooks: &[VoiceHook]) -> (String, Option<(String, String)>) {
    let plain = |w: &str| w.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect::<String>();
    let said: Vec<&str> = text.split_whitespace().collect();
    let found = hooks
        .iter()
        .map(|VoiceHook { words, run: hook, .. }| (words.split_whitespace().map(plain).filter(|w| !w.is_empty()).collect::<Vec<_>>(), words, hook))
        .filter(|(words, ..)| !words.is_empty() && words.len() <= said.len())
        .filter(|(words, ..)| said[said.len() - words.len()..].iter().map(|w| plain(w)).eq(words.iter().cloned()))
        .max_by_key(|(words, ..)| words.len());
    match found {
        Some((words, name, hook)) => (said[..said.len() - words.len()].join(" "), Some((name.clone(), hook.clone()))),
        None => (text.to_string(), None),
    }
}

/// `text` put into `prompt` at byte `at`, with spaces where words would touch,
/// and where the caret goes.
fn insert(prompt: &str, at: usize, text: &str) -> (String, usize) {
    let at = (0..=at.min(prompt.len())).rev().find(|&i| prompt.is_char_boundary(i)).unwrap_or(0);
    let (before, after) = prompt.split_at(at);
    let gap = |touching: bool| if touching { " " } else { "" };
    let head = format!("{before}{}{text}", gap(before.ends_with(|c: char| !c.is_whitespace())));
    let caret = head.len();
    (format!("{head}{}{after}", gap(after.starts_with(|c: char| !c.is_whitespace()))), caret)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dictation_goes_in_at_the_caret() {
        assert_eq!(insert("", 0, "Fix it."), ("Fix it.".into(), 7));
        assert_eq!(insert("Please now", 6, "fix it"), ("Please fix it now".into(), 13));
        assert_eq!(insert("é", 1, "a"), ("a é".into(), 1));
    }

    #[test]
    fn hook_words_at_the_end_run_their_hook() {
        let hooks = [("send now", "send"), ("clear text", "set_prompt \"\"")]
            .map(|(w, h)| VoiceHook { words: w.into(), run: h.into(), language: Language::En });
        let hook = |w: &str, h: &str| Some((w.to_string(), h.to_string()));
        assert_eq!(spoken_hook("Fix the login. Send now.", &hooks), ("Fix the login.".into(), hook("send now", "send")));
        assert_eq!(spoken_hook("Clear text", &hooks), (String::new(), hook("clear text", "set_prompt \"\"")));
        assert_eq!(spoken_hook("send now and then stop", &hooks), ("send now and then stop".into(), None));
        // Both hooks make actions.
        assert!(widgets::hook_action("send", &[], 1).is_ok());
        assert!(widgets::hook_action("set_prompt \"\"", &[], 1).is_ok());
    }

    #[test]
    fn a_hook_off_is_saved_and_an_end_passed_is_on() {
        let off: std::collections::BTreeMap<String, Option<u64>> = [("send now".into(), Some(1_000)), ("clear text".into(), None)].into();
        // As `save` writes it, and the drawer reads it at start.
        let saved = serde_json::json!({"chats": [], "active": 0, "width": 0.4, "text_size": 16., "hooks_off": off});
        let back = serde_json::from_value::<crate::store::Saved>(saved).unwrap().hooks_off;
        assert_eq!(back, off);
        assert_eq!(hook_off_at(&back, "send now", 999), Some(Some(1_000)));
        assert_eq!(hook_off_at(&back, "send now", 1_000), None);
        assert_eq!(hook_off_at(&back, "clear text", u64::MAX), Some(None));
        assert_eq!(hook_off_at(&back, "stop", 0), None);
        assert_eq!([5, 60, 479].map(minutes_left), ["5 min".to_string(), "1 h".into(), "7 h 59 min".into()]);
    }

    #[test]
    fn the_stop_badge_follows_the_pieces_being_read() {
        // Reply 3 from its play button, then the same chat reading on.
        let said = [(4, 1, Some(3)), (5, 1, Some(3)), (6, 1, None)];
        assert_eq!(heard(&said, 5), Some((1, Some(3))));
        assert_eq!(heard(&said, 6), Some((1, None)), "what came after is not the reply's");
        assert_eq!(heard(&said, 3), None, "the voice starting");
    }

    #[test]
    fn the_voice_is_saved() {
        let saved = |voice: serde_json::Value| {
            let json = serde_json::json!({"chats": [], "active": 0, "width": 0.4, "text_size": 16., "voice": voice});
            serde_json::from_value::<crate::store::Saved>(json).unwrap().voice
        };
        assert_eq!(saved("anna".into()), Some("anna".into()));
        assert_eq!(saved(serde_json::Value::Null), None, "alba then");
        assert!(voice::VOICES.contains(&"alba"));
    }

    #[test]
    fn the_check_tells_silence_from_words() {
        assert!(verdict(0., Err("x".into())).contains("silence"));
        assert!(verdict(0.3, Ok("hello".into())).contains("“hello”"));
        assert!(verdict(0.3, Err("x".into())).contains("does not"));
    }
}
