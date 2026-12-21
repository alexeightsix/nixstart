//! The message box and the setting chips under it.

use gpui::{Context, SharedString, div, prelude::*, px};

use super::*;

/// What is dragged while the prompt's top edge is held.
struct PromptEdge;

impl Drawer {
    /// The height of the prompt's text: as dragged, at most half the drawer's.
    fn prompt_height(&self) -> f32 {
        let height = if self.prompt_height > 0. { self.prompt_height } else { PROMPT_HEIGHT * self.text_size };
        // Two lines at least; the area may be smaller than when it was dragged.
        height.min(self.area.h as f32 / 2.).max(3. * self.text_size)
    }

    /// Sets it, in px; 0 is the default one.
    pub(super) fn resize_prompt(&mut self, height: f32, cx: &mut Context<Self>) {
        self.prompt_height = height;
        if height > 0. {
            self.prompt_height = self.prompt_height();
        }
        cx.notify();
    }

    /// The message box with the edge over it that a drag makes it taller by.
    pub(super) fn composer(&self, cx: &Context<Self>) -> impl IntoElement {
        let edge = div()
            .id("prompt-edge")
            .absolute()
            .top(px(2.))
            .left_0()
            .right_0()
            .h(px(10.))
            .flex()
            .items_center()
            .justify_center()
            .cursor(gpui::CursorStyle::ResizeUpDown)
            .group("prompt-edge")
            .child(div().w(px(40.)).h(px(3.)).rounded_full().bg(white(0x18)).group_hover("prompt-edge", |s| s.bg(iris(0x99))))
            // A double click gives it its own height back.
            .on_click(cx.listener(|d, e: &gpui::ClickEvent, _, cx| {
                if e.click_count() == 2 {
                    d.dispatch(Action::ResizePrompt { height: 0. }, cx);
                }
            }))
            .on_drag(PromptEdge, |_, _, _, cx| cx.new(|_| gpui::EmptyView));
        div()
            .flex_none()
            .relative()
            .on_drag_move(cx.listener(|d, e: &gpui::DragMoveEvent<PromptEdge>, _, cx| {
                // All but the text (its border, files and chips) keeps its height.
                let rest = e.bounds.size.height - d.prompt_scroll.bounds().size.height;
                let height = f32::from(e.bounds.bottom() - e.event.position.y - rest);
                d.dispatch(Action::ResizePrompt { height: height.max(1.) }, cx);
            }))
            .child(self.message_box(cx))
            .child(edge)
    }

    fn message_box(&self, cx: &Context<Self>) -> impl IntoElement {
        let chat = self.active_chat();
        let files = chat.files.iter().enumerate().map(|(i, path)| {
            let remove = Some(Self::act(cx, Action::RemoveFile { chat: None, index: i }));
            attachment(("file", i), path, px(56.), remove, self.player(path, cx))
        });
        ui::Composer::new(
            text_field(&chat.prompt)
                .placeholder("Ask anything…")
                .scroll(&self.prompt_scroll, gpui::rems(self.prompt_height() / self.text_size)),
            !chat.prompt.text.trim().is_empty() || !chat.files.is_empty(),
        )
        .busy(chat.busy)
        .files(files.collect())
        .accent(mode_color(&chat.prompt.mode))
        .when(chat.settings.is_empty(), |c| c.tool(ui::chip("starting", chat.agent.name(), false)))
        .when_some(self.setting_chips(chat, cx), |composer, chips| {
            chips.into_iter().fold(composer, |composer, chip| composer.tool(chip))
        })
        // While it works, a written prompt is sent (it joins the turn); the stop button stops it.
        .on_send(Self::act(cx, Action::Send { chat: None, text: None, files: Vec::new() }))
        .on_stop(Self::act(cx, Action::Stop { chat: None }))
    }

    /// The model, effort and mode, as chips that open their menus.
    fn setting_chips(&self, chat: &Chat, cx: &Context<Self>) -> Option<Vec<gpui::Stateful<gpui::Div>>> {
        // Codex calls its effort "reasoning_effort".
        let chips = ["model", "effort", "reasoning_effort", "mode"].iter().filter_map(|id| {
            let setting = chat.settings.iter().find(|s| s.id == *id)?;
            let name = setting.options.iter().find(|(v, _)| *v == setting.current).map_or(&setting.current, |(_, n)| n);
            // The model actually answering, rather than "Default (recommended)".
            let label = match (*id, &chat.meta.model) {
                ("model", Some(model)) => model_name(model),
                _ => name.clone(),
            };
            let open = self.menu.as_deref() == Some(id);
            let toggle = Action::ToggleMenu { setting: setting.id.clone() };
            let icon = match *id {
                "model" => "󰧑",
                "effort" | "reasoning_effort" => "󰓅",
                _ => "󰕥",
            };
            Some(
                ui::menu_chip(SharedString::from(format!("setting-{id}")), icon, label, open, true)
                    .on_click(cx.listener(move |d, _, _, cx| d.dispatch(toggle.clone(), cx))),
            )
        });
        // The folder Claude works in; chosen before the first message.
        let folder = chat.cwd.as_deref().map_or("~".to_string(), tilde);
        let id = chat.id;
        let fresh = chat.messages.is_empty();
        let folder = ui::menu_chip("setting-folder", "󰉋", folder, false, fresh)
            .when(fresh, |c| {
                c.on_click(cx.listener(move |d, _, _, cx| d.dispatch(Action::SetFolder { chat: Some(id), folder: None }, cx)))
            });
        // Vim editing, on or off for this chat.
        let vim = ui::chip("setting-vim", "vim", chat.vim)
            .on_click(cx.listener(move |d, _, _, cx| d.dispatch(Action::Vim { chat: Some(id), on: !d.active_chat().vim }, cx)));
        // Talking: the mic, and replies read aloud, for this chat.
        let mic = ui::icon_toggle("dictate", "󰍬", self.listening())
            .tip("Dictate  F2")
            .on_click(cx.listener(move |d, _, _, cx| d.dispatch(Action::Dictate { chat: Some(id), send: false }, cx)));
        let speaking = self.speaking();
        let voice = ui::icon_toggle("voice", if chat.voice { "󰕾" } else { "󰖁" }, chat.voice)
            .tip("Read replies aloud  F3")
            .on_click(cx.listener(move |d, _, _, cx| d.dispatch(Action::Voice { chat: Some(id), on: !d.active_chat().voice }, cx)));
        let hush = speaking.then(|| ui::chip("hush", "Stop reading", true).on_click(cx.listener(|d, _, _, cx| d.dispatch(Action::Hush, cx))));
        Some(std::iter::once(folder).chain(chips).chain([vim, mic, voice]).chain(hush).collect())
    }
}

/// The prompt's text, caret and selection as a text field.
pub(super) fn text_field(prompt: &Prompt) -> ui::TextField {
    let caret = if prompt.inserting() { ui::Caret::Bar } else { ui::Caret::Block };
    ui::TextField::new(prompt.text.clone(), prompt.cursor, caret)
        .selection(prompt.selection.clone())
        .color(mode_color(&prompt.mode))
}

/// Neovim's mode as a color, for the caret and the composer's border:
/// iris inserting, gold selecting, love replacing, foam otherwise (normal).
pub(super) fn mode_color(mode: &str) -> u32 {
    match mode.chars().next() {
        None | Some('i') => IRIS,
        Some('v' | 'V' | '\u{16}' | 's' | 'S' | '\u{13}') => GOLD,
        Some('R') => LOVE,
        _ => FOAM,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn modes_have_colors() {
        assert_eq!(mode_color(""), IRIS);
        assert_eq!(mode_color("i"), IRIS);
        assert_eq!(mode_color("no"), FOAM);
        assert_eq!(mode_color("\u{16}"), GOLD);
    }
}
