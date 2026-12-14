use gpui::{AnyElement, ElementId, SharedString, div, prelude::*, relative, rgb, rgba};

use crate::{OnClick, theme::*};

/// The person's message: a tinted bubble on the right, with any attached
/// files above the text.
pub fn user_bubble(text: Option<AnyElement>, files: Vec<AnyElement>) -> impl IntoElement {
    div().flex().justify_end().child(
        div()
            .max_w(relative(0.85))
            .flex()
            .flex_col()
            .items_end()
            .gap_1p5()
            .when(!files.is_empty(), |d| d.child(div().flex().flex_wrap().justify_end().gap_1().children(files)))
            .when_some(text, |d, text| {
                d.child(
                    div()
                        .px_3p5()
                        .py_2()
                        .rounded_2xl()
                        .bg(iris(0x2e))
                        .text_sm()
                        .line_height(relative(1.45))
                        .child(text),
                )
            }),
    )
}

/// The agent's reply: a quiet bubble on the left, set off from the glass
/// behind it.
pub fn agent_text(text: impl IntoElement) -> impl IntoElement {
    div()
        .px_4()
        .py_3()
        .rounded_2xl()
        .bg(white(0x0d))
        .border_1()
        .border_color(white(0x0a))
        .text_sm()
        .text_color(rgb(TEXT))
        .line_height(relative(1.55))
        .child(text)
}

/// Something that went wrong, in the conversation's flow.
pub fn error_text(text: impl Into<SharedString>) -> impl IntoElement {
    div()
        .flex()
        .gap_2()
        .px_3()
        .py_2()
        .rounded_xl()
        .bg(rgba(LOVE << 8 | 0x1a))
        .text_sm()
        .text_color(rgb(LOVE))
        .child(div().font_family(MONO).child("󰀦"))
        .child(div().flex_1().child(text.into()))
}

/// Shown while the agent works and nothing has come back yet.
pub fn thinking() -> impl IntoElement {
    div().text_sm().text_color(rgb(MUTED)).child("Thinking…")
}

/// Opens a context menu at the pointer.
pub type OnPoint = std::rc::Rc<dyn Fn(gpui::Point<gpui::Pixels>, &mut gpui::Window, &mut gpui::App)>;

/// `child` with a round copy badge on its bottom-right corner, shown on
/// hover and as a check for a moment after a copy; a right-click opens the
/// message's menu.
pub fn copyable(
    id: impl Into<ElementId>,
    child: impl IntoElement,
    copied: bool,
    on_copy: OnClick,
    on_menu: OnPoint,
) -> impl IntoElement {
    let id = id.into();
    let group = SharedString::from(format!("{id:?}"));
    let badge = div()
        .id("copy")
        .size(gpui::px(26.))
        .flex()
        .items_center()
        .justify_center()
        .rounded_full()
        .bg(rgb(OVERLAY))
        .border_1()
        .shadow_md()
        .font_family(MONO)
        .text_xs()
        .cursor_pointer()
        .when(copied, |b| b.border_color(rgb(FOAM)).text_color(rgb(FOAM)).child("󰄬"))
        .when(!copied, |b| {
            b.border_color(white(0x18))
                .text_color(rgb(SUBTLE))
                .opacity(0.)
                .group_hover(group.clone(), |s| s.opacity(1.))
                .hover(|s| s.text_color(rgb(TEXT)).border_color(white(0x30)))
                .child("󰆏")
        })
        .on_click(move |_, window, cx| on_copy(window, cx));
    div()
        .id(id)
        .group(group)
        .relative()
        .on_mouse_down(gpui::MouseButton::Right, move |e, window, cx| on_menu(e.position, window, cx))
        .child(child)
        .child(div().absolute().bottom(gpui::px(-12.)).right(gpui::px(-4.)).child(badge))
}

/// The agent's thinking: one dim line, the whole of it when expanded.
pub fn thought(text: SharedString, expanded: bool, on_toggle: OnClick) -> impl IntoElement {
    let first = text.lines().find(|l| !l.trim().is_empty()).unwrap_or("").to_string();
    div()
        .id("thought")
        .flex()
        .flex_col()
        .gap_1()
        .px_3()
        .py_2()
        .rounded_xl()
        .border_1()
        .border_color(white(0x0a))
        .text_sm()
        .text_color(rgb(MUTED))
        .cursor_pointer()
        .on_click(move |_, window, cx| on_toggle(window, cx))
        .child(
            div()
                .flex()
                .gap_2()
                .min_w_0()
                .child(div().flex_none().font_family(MONO).child(if expanded { "󰅀" } else { "󰅂" }))
                .child(div().flex_none().font_weight(gpui::FontWeight::MEDIUM).child("Thinking"))
                .when(!expanded, |d| d.child(div().min_w_0().truncate().italic().child(first))),
        )
        .when(expanded, |d| d.child(div().italic().line_height(relative(1.5)).child(text)))
}

/// Where an entry of a plan is.
#[derive(Clone, Copy, PartialEq)]
pub enum PlanStatus {
    Pending,
    InProgress,
    Completed,
}

/// The agent's to-do list, each entry ticked, running or waiting.
/// The plan: each step's text, status, and when it last changed (as "5m ago").
pub fn plan(entries: &[(SharedString, PlanStatus, Option<SharedString>)]) -> impl IntoElement {
    let done = entries.iter().filter(|(_, status, _)| *status == PlanStatus::Completed).count();
    div()
        .flex()
        .flex_col()
        .gap_1()
        .px_3()
        .py_2()
        .rounded_xl()
        .bg(white(0x08))
        .text_sm()
        .child(
            div()
                .flex()
                .justify_between()
                .text_xs()
                .text_color(rgb(MUTED))
                .child("Plan")
                .child(format!("{done} of {}", entries.len())),
        )
        .children(entries.iter().map(|(content, status, ago)| {
            let completed = *status == PlanStatus::Completed;
            let (glyph, color) = match status {
                PlanStatus::Completed => ("󰄵", FOAM),
                PlanStatus::InProgress => ("󰝦", GOLD),
                PlanStatus::Pending => ("󰄱", MUTED),
            };
            div()
                .flex()
                .gap_2()
                .child(div().flex_none().font_family(MONO).text_color(rgb(color)).child(glyph))
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .text_color(rgb(if completed { MUTED } else { TEXT }))
                        .when(completed, |d| d.line_through())
                        .child(content.clone()),
                )
                .children(ago.clone().map(|ago| div().flex_none().pt_0p5().text_xs().text_color(rgb(MUTED)).child(ago)))
        }))
}

/// A sound file: a play (or stop) button and its name.
pub fn audio_chip(id: impl Into<ElementId>, name: String, playing: bool, on_play: OnClick, on_remove: Option<OnClick>) -> impl IntoElement {
    div()
        .id(id)
        .flex()
        .flex_none()
        .items_center()
        .gap_2()
        .pl_1()
        .pr_3()
        .py_1()
        .rounded_full()
        .bg(white(0x10))
        .text_xs()
        .child(
            div()
                .id("play")
                .size(gpui::px(22.))
                .flex()
                .items_center()
                .justify_center()
                .rounded_full()
                .bg(if playing { rgb(GOLD) } else { rgb(IRIS) })
                .text_color(rgb(BASE))
                .font_family(MONO)
                .cursor_pointer()
                .on_click(move |_, window, cx| {
                    cx.stop_propagation();
                    on_play(window, cx)
                })
                .child(if playing { "󰓛" } else { "󰐊" }),
        )
        .child(div().max_w(gpui::px(180.)).truncate().child(name))
        .when_some(on_remove, |d, remove| {
            d.child(
                div()
                    .id("remove")
                    .font_family(MONO)
                    .text_color(rgb(MUTED))
                    .cursor_pointer()
                    .hover(|s| s.text_color(rgb(TEXT)))
                    .on_click(move |_, window, cx| remove(window, cx))
                    .child("󰅖"),
            )
        })
}
