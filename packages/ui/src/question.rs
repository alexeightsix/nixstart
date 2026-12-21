use gpui::{App, SharedString, Window, div, prelude::*, rgb};

use crate::{OnClick, pill, theme::*};

/// One field of a question: its title and question, and its options with
/// whether each is picked; none for an answer typed in the prompt.
pub struct QuestionField {
    pub title: SharedString,
    pub text: SharedString,
    pub options: Vec<(SharedString, SharedString, bool, OnClick)>,
    pub multi: bool,
}

/// The agent asking the user to choose: each field's options as buttons, then
/// Answer and Skip. Answered, it shows the answer instead.
#[derive(IntoElement)]
pub struct QuestionCard {
    message: SharedString,
    fields: Vec<QuestionField>,
    answered: Option<SharedString>,
    on_answer: Option<OnClick>,
    on_skip: Option<OnClick>,
}

impl QuestionCard {
    pub fn new(message: impl Into<SharedString>, fields: Vec<QuestionField>) -> Self {
        Self { message: message.into(), fields, answered: None, on_answer: None, on_skip: None }
    }

    pub fn answered(mut self, answer: Option<SharedString>) -> Self {
        self.answered = answer;
        self
    }

    pub fn on_answer(mut self, on_answer: OnClick, on_skip: OnClick) -> Self {
        self.on_answer = Some(on_answer);
        self.on_skip = Some(on_skip);
        self
    }
}

impl RenderOnce for QuestionCard {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let open = self.answered.is_none();
        let fields = self.fields.into_iter().enumerate().map(|(f, field)| {
            let typed = field.options.is_empty();
            div()
                .flex()
                .flex_col()
                .gap_1p5()
                .when(!field.title.is_empty(), |d| d.child(div().text_xs().text_color(rgb(MUTED)).child(field.title)))
                .when(!field.text.is_empty(), |d| d.child(div().min_w_0().child(field.text)))
                .when(typed && open, |d| d.child(div().text_xs().text_color(rgb(SUBTLE)).child("Or type an answer in the prompt.")))
                .when(!typed, |d| {
                    // Options with a description go one a line, each over its own.
                    // All may shrink to the card's width, and then wrap.
                    let described = field.options.iter().any(|(_, description, _, _)| !description.is_empty());
                    let options = field.options.into_iter().enumerate().map(|(o, (label, description, on, handler))| {
                        let button = pill(SharedString::from(format!("option-{f}-{o}")), label, on, handler).min_w_0().max_w_full().rounded_2xl();
                        div()
                            .flex()
                            .flex_col()
                            .items_start()
                            .min_w_0()
                            .max_w_full()
                            .gap_1()
                            .child(button)
                            .when(!description.is_empty(), |r| {
                                r.child(div().w_full().px_3().text_xs().text_color(rgb(SUBTLE)).child(description))
                            })
                    });
                    d.child(div().flex().gap_2().when(described, |o| o.flex_col()).when(!described, |o| o.flex_wrap()).children(options))
                })
                .when(field.multi && open, |d| d.child(div().text_xs().text_color(rgb(MUTED)).child("Pick any.")))
        });
        div()
            .flex()
            .flex_col()
            .gap_3()
            .px_4()
            .py_3()
            .rounded_xl()
            .bg(white(0x08))
            .when(open, |c| c.border_1().border_color(iris(0x66)))
            .text_sm()
            .child(
                div()
                    .flex()
                    .gap_2()
                    .child(div().flex_none().font_family(MONO).text_color(rgb(IRIS)).child("󰘥"))
                    // Takes the room left and wraps, rather than running off the card.
                    .child(div().flex_1().min_w_0().child(self.message)),
            )
            .children(fields)
            .children(self.answered.map(|a| div().text_xs().text_color(rgb(FOAM)).child(format!("󰄬 {a}"))))
            .when_some(self.on_answer.zip(self.on_skip).filter(|_| open), |c, (answer, skip)| {
                c.child(
                    div()
                        .flex()
                        .justify_end()
                        .gap_2()
                        .child(pill("skip", "Skip", false, skip))
                        .child(pill("answer", "Answer", true, answer)),
                )
            })
    }
}
