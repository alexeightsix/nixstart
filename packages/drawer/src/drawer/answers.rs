//! The answer card under the latest reply (crate::answers): a row per
//! question it asks, each with answers to click and a field to type one,
//! sent back as one message.

use gpui::{AnyElement, Context, SharedString, div, prelude::*, px, rgb};
use serde_json::{Value, json};

use super::composer::{mode_color, text_field};
use super::*;
use crate::answers::Card;

impl Drawer {
    /// Chat `id`'s answer card, to change it.
    pub(super) fn card_mut(&mut self, id: usize) -> Result<&mut Card, String> {
        let chat = self.chat_mut(id).ok_or(format!("no chat {id}"))?;
        chat.card_mut().ok_or(format!("chat {id}'s latest reply asks nothing to answer"))
    }

    /// The row of an answer card being typed in.
    pub(super) fn typing_answer(&self) -> Option<usize> {
        match (&self.field, &self.renaming) {
            (Some(Field::Answer(_, row)), Some(_)) => Some(*row),
            _ => None,
        }
    }

    /// The row being typed in keeps what was typed, and its field closes.
    pub(super) fn keep_typed_answer(&mut self) {
        let Some(Field::Answer(id, row)) = self.field.clone().filter(|_| self.renaming.is_some()) else { return };
        let typed = self.renaming.as_ref().map(|(_, p)| p.text.trim().to_string()).unwrap_or_default();
        if let Some(answer) = self.card_mut(id).ok().and_then(|c| c.answers.get_mut(row)) {
            *answer = typed;
        }
        self.field = None;
        self.finish_rename(None);
    }

    /// Opens row `row`'s field to type its answer in.
    pub(super) fn edit_answer(&mut self, id: usize, row: usize, cx: &mut Context<Self>) -> Result<(), String> {
        self.keep_typed_answer();
        let card = self.card_mut(id)?;
        let text = card.answers.get(row).ok_or(format!("the answer card has no row {row}"))?.clone();
        card.open = true;
        self.open_field(Field::Answer(id, row), text, cx);
        Ok(())
    }

    /// Sends the card's answers, as one message.
    pub(super) fn submit_answers(&mut self, id: usize, cx: &mut Context<Self>) -> Result<Value, String> {
        self.keep_typed_answer();
        let text = self.chat(id).and_then(|c| c.card()).ok_or(format!("chat {id}'s latest reply asks nothing to answer"))?.reply()?;
        self.run(Action::Send { chat: Some(id), text: Some(text), files: Vec::new() }, cx)
    }

    /// Under reply `i`, when it is the latest and asks something: its card,
    /// or the button that opens it.
    pub(super) fn answer_card(&self, chat: &Chat, i: usize, cx: &Context<Self>) -> Option<AnyElement> {
        if chat.last_reply() != Some(i) {
            return None;
        }
        let card = chat.card()?;
        let id = chat.id;
        let name = |what: &str, n: usize| SharedString::from(format!("answer-{id}-{what}-{n}"));
        if !card.open {
            let count = card.rows.len();
            let label = if count == 1 { "󰘥 Answer".to_string() } else { format!("󰘥 Answer the {count} questions") };
            let open = ui::pill(name("open", 0), label, false, Self::act(cx, Action::OpenAnswers { chat: Some(id) }));
            return Some(div().pt_2().flex().child(open).into_any_element());
        }
        let editing = match (&self.field, &self.renaming) {
            (Some(Field::Answer(chat, row)), Some((_, prompt))) if *chat == id => Some((*row, prompt)),
            _ => None,
        };
        let single = card.single();
        let rows = card.rows.iter().zip(&card.answers).enumerate().map(|(r, (row, answer))| {
            let head = match (row.title.is_empty(), card.rows.len() > 1 || !single) {
                (false, _) => format!("{} · {}", row.id, row.title),
                (true, true) => row.id.clone(),
                (true, false) => String::new(),
            };
            let options = row.options.iter().enumerate().map(|(o, option)| {
                let fill = Action::FillAnswer { chat: Some(id), row: r, text: option.clone() };
                // One question: a click is the answer, sent at once.
                let handler = if single {
                    Self::on(cx, move |d, cx| {
                        d.dispatch(fill.clone(), cx);
                        d.dispatch(Action::SubmitAnswers { chat: Some(id) }, cx);
                    })
                } else {
                    Self::act(cx, fill)
                };
                ui::pill(name(&format!("option-{r}"), o), option.clone(), answer == option, handler).min_w_0().max_w_full()
            });
            let recommended = row.recommended.as_ref().map(|text| {
                let fill = Self::act(cx, Action::FillAnswer { chat: Some(id), row: r, text: text.clone() });
                div()
                    .id(name("recommended", r))
                    .cursor_pointer()
                    .text_xs()
                    .text_color(rgb(if answer == text { FOAM } else { SUBTLE }))
                    .hover(|s| s.text_color(rgb(TEXT)))
                    .on_click(move |_, window, cx| fill(window, cx))
                    .child(format!("➡️ Recommended: {text}"))
            });
            // The outline: the prompt's mode colour while typing in it.
            let (field, outline) = match editing.filter(|(row, _)| *row == r) {
                Some((_, prompt)) => (
                    div().child(text_field(prompt).placeholder("Your answer")),
                    gpui::rgba(mode_color(&prompt.mode) << 8 | 0x99),
                ),
                None => (div()
                    .text_color(rgb(if answer.is_empty() { MUTED } else { TEXT }))
                    .child(if answer.is_empty() { "Your answer".to_string() } else { answer.clone() }), white(0x18)),
            };
            let edit = Self::act(cx, Action::EditAnswer { chat: Some(id), row: r });
            div()
                .flex()
                .flex_col()
                .gap_1p5()
                .when(!head.is_empty(), |d| d.child(div().text_xs().text_color(rgb(MUTED)).child(head)))
                .child(div().min_w_0().child(row.text.clone()))
                .when(!row.options.is_empty(), |d| d.child(div().flex().flex_wrap().gap_2().children(options)))
                .children(recommended)
                .child(
                    div()
                        .id(name("field", r))
                        .px_2()
                        .py_1()
                        .rounded_lg()
                        .border_1()
                        .border_color(outline)
                        .cursor_text()
                        .on_click(move |_, window, cx| edit(window, cx))
                        .child(field),
                )
        });
        let any_recommended = card.rows.iter().any(|r| r.recommended.is_some());
        let buttons = div()
            .flex()
            .justify_end()
            .gap_2()
            .when(any_recommended, |d| {
                d.child(ui::pill(name("recommended-all", 0), "Use recommended", false, Self::act(cx, Action::UseRecommended { chat: Some(id) })))
            })
            .child(ui::pill(name("submit", 0), "Submit (Enter)", true, Self::act(cx, Action::SubmitAnswers { chat: Some(id) })));
        let card = div()
            .mt_2()
            .flex()
            .flex_col()
            .gap_3()
            .px_4()
            .py_3()
            .rounded_xl()
            .bg(white(0x08))
            .border_1()
            .border_color(iris(0x66))
            .text_sm()
            .children(rows)
            .when(card.rows.len() > 1, |c| c.child(div().text_xs().text_color(rgb(SUBTLE)).child("Tab moves between rows. An empty row is sent as “no answer”.")))
            .child(buttons);
        Some(card.max_w(px(720.)).into_any_element())
    }
}

/// `state.chat.answers`: the answer card of the chat's latest reply, if any.
pub(super) fn state(chat: &Chat) -> Option<Value> {
    let card = chat.card()?;
    let rows = card.rows.iter().zip(&card.answers).map(|(row, answer)| {
        json!({ "id": row.id, "title": row.title, "text": row.text, "options": row.options, "recommended": row.recommended, "answer": answer })
    });
    Some(json!({ "message": card.message, "open": card.open, "rows": rows.collect::<Vec<_>>() }))
}
