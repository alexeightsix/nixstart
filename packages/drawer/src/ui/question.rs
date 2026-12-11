use gpui::{App, SharedString, Window, div, prelude::*, rgb};

use super::OnClick;
use crate::theme::*;

/// One field of a question: its title and question, and its options with
/// whether each is picked; none for an answer typed in the prompt.
pub struct QuestionField {
    pub title: SharedString,
    pub text: SharedString,
    pub options: Vec<(SharedString, SharedString, bool, OnClick)>,
    pub multi: bool,
}

/// Claude asking the user to choose: each field's options as buttons, then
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

/// A rounded button, lit when `on`.
fn pill(id: impl Into<gpui::ElementId>, label: SharedString, on: bool, handler: OnClick) -> gpui::Stateful<gpui::Div> {
    div()
        .id(id)
        .px_3()
        .py_1()
        .rounded_full()
        .text_xs()
        .cursor_pointer()
        .when(on, |b| b.bg(rgb(IRIS)).text_color(rgb(BASE)))
        .when(!on, |b| b.bg(white(0x14)).text_color(rgb(TEXT)).hover(|s| s.bg(white(0x1e))))
        .on_click(move |_, window, cx| handler(window, cx))
        .child(label)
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
                .when(!field.text.is_empty(), |d| d.child(field.text))
                .when(typed && open, |d| d.child(div().text_xs().text_color(rgb(SUBTLE)).child("Or type an answer in the prompt.")))
                .when(!typed, |d| {
                    // Options with a description go one a line, the description beside.
                    let described = field.options.iter().any(|(_, description, _, _)| !description.is_empty());
                    let options = field.options.into_iter().enumerate().map(|(o, (label, description, on, handler))| {
                        let button = pill(SharedString::from(format!("option-{f}-{o}")), label, on, handler).flex_none();
                        div()
                            .flex()
                            .items_center()
                            .gap_2()
                            .child(button)
                            .when(!description.is_empty(), |r| r.child(div().text_xs().text_color(rgb(SUBTLE)).child(description)))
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
            .child(div().flex().gap_2().child(div().font_family(MONO).text_color(rgb(IRIS)).child("󰘥")).child(self.message))
            .children(fields)
            .children(self.answered.map(|a| div().text_xs().text_color(rgb(FOAM)).child(format!("󰄬 {a}"))))
            .when_some(self.on_answer.zip(self.on_skip).filter(|_| open), |c, (answer, skip)| {
                c.child(
                    div()
                        .flex()
                        .justify_end()
                        .gap_2()
                        .child(pill("skip", "Skip".into(), false, skip))
                        .child(pill("answer", "Answer".into(), true, answer)),
                )
            })
    }
}
