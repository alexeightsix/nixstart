use gpui::{AnyElement, ElementId, SharedString, div, prelude::*, relative, rems, rgb, rgba};

use crate::{OnClick, Tip, theme::*};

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
/// message's menu. `play`: a play badge beside it (whether it is playing, and
/// its click), a stop badge shown at all times while it plays.
pub fn copyable(
    id: impl Into<ElementId>,
    child: impl IntoElement,
    copied: bool,
    on_copy: OnClick,
    on_menu: OnPoint,
    play: Option<(bool, OnClick)>,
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
        .tip("Copy")
        .on_click(move |_, window, cx| on_copy(window, cx));
    // The right-click menu, for a left click too.
    let open_menu = on_menu.clone();
    let menu = div()
        .id("menu")
        .size(gpui::px(26.))
        .flex()
        .items_center()
        .justify_center()
        .rounded_full()
        .bg(rgb(OVERLAY))
        .border_1()
        .border_color(white(0x18))
        .shadow_md()
        .font_family(MONO)
        .text_xs()
        .text_color(rgb(SUBTLE))
        .cursor_pointer()
        .opacity(0.)
        .group_hover(group.clone(), |s| s.opacity(1.))
        .hover(|s| s.text_color(rgb(TEXT)).border_color(white(0x30)))
        .child("󰇘")
        .tip("More")
        .on_mouse_down(gpui::MouseButton::Left, move |e, window, cx| {
            cx.stop_propagation();
            open_menu(e.position, window, cx)
        });
    let play = play.map(|play| play_badge(play, group.clone()));
    div()
        .id(id)
        .group(group)
        .relative()
        .on_mouse_down(gpui::MouseButton::Right, move |e, window, cx| on_menu(e.position, window, cx))
        .child(child)
        .child(div().absolute().bottom(gpui::px(-12.)).right(gpui::px(-4.)).flex().gap_1().child(menu).children(play).child(badge))
}

/// Reads the message aloud, or stops it while `playing`.
fn play_badge((playing, on_click): (bool, OnClick), group: SharedString) -> impl IntoElement {
    div()
        .id("play")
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
        .hover(|s| s.text_color(rgb(TEXT)).border_color(white(0x30)))
        .when(playing, |b| b.border_color(rgb(FOAM)).text_color(rgb(FOAM)).child("󰓛"))
        .when(!playing, |b| b.border_color(white(0x18)).text_color(rgb(SUBTLE)).opacity(0.).group_hover(group, |s| s.opacity(1.)).child("󰐊"))
        .tip(if playing { "Stop reading" } else { "Read aloud" })
        .on_click(move |_, window, cx| on_click(window, cx))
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

/// Where an item of a list is; `Plain` for one that is nowhere in particular.
#[derive(Clone, Copy, PartialEq)]
pub enum ItemStatus {
    Plain,
    Pending,
    InProgress,
    Completed,
    Failed,
}

/// A row of a list (a plan's step, a widget's item): its text, a description
/// under it, when it last changed (as "5m"), and what it does.
pub struct ListItem {
    pub content: SharedString,
    pub note: SharedString,
    pub status: ItemStatus,
    /// Done with: dimmed, with a line through it.
    pub struck: bool,
    pub ago: Option<SharedString>,
    /// Kept at the top: it shows a pin, and a click on that unpins it.
    pub unpin: Option<OnClick>,
    /// What a click on it does, and the icon that says so.
    pub on_click: Option<(&'static str, OnClick)>,
    pub on_hide: Option<OnClick>,
    /// Opens its menu at a point: a right-click, or its `⋯` button.
    pub on_menu: Option<OnPoint>,
}

/// A list's title line: its name and a count, a click folding it away.
/// `menu` is its `⋯` button, if it has one.
pub fn list_header(title: SharedString, count: SharedString, collapsed: bool, on_fold: OnClick, menu: Option<OnPoint>) -> impl IntoElement {
    div()
        .id("list-header")
        .flex()
        .items_center()
        .gap_1p5()
        .text_xs()
        .text_color(rgb(MUTED))
        .cursor_pointer()
        .hover(|d| d.text_color(rgb(TEXT)))
        .on_click(move |_, window, cx| on_fold(window, cx))
        .child(crate::chip_glyph(if collapsed { "󰅂" } else { "󰅀" }))
        .child(div().flex_1().min_w_0().truncate().child(title))
        .child(div().flex_none().child(count))
        .children(menu.clone().map(|menu| {
            crate::button::small_icon_button("list-menu", "󰇘")
                .tip("More")
                // The line under it would otherwise fold.
                .on_click(|_, _, cx| cx.stop_propagation())
                .on_mouse_down(gpui::MouseButton::Left, move |e, window, cx| {
                    cx.stop_propagation();
                    menu(e.position, window, cx)
                })
        }))
        .when_some(menu, |d, menu| d.on_mouse_down(gpui::MouseButton::Right, move |e, window, cx| menu(e.position, window, cx)))
}

/// A list's rows: the text gets the width, and a row's buttons show over its
/// end only while the pointer is on it.
pub fn list_items(items: Vec<ListItem>) -> impl IntoElement {
    let rows = items.into_iter().enumerate().map(|(i, item)| {
        let ListItem { content, note, status, struck, ago, unpin, on_click, on_hide, on_menu } = item;
        let (glyph, color) = match status {
            ItemStatus::Completed => ("󰗠", FOAM),
            ItemStatus::InProgress => ("󰪡", GOLD),
            ItemStatus::Pending => ("󰝦", IRIS),
            ItemStatus::Failed => ("󰅙", LOVE),
            ItemStatus::Plain => ("󰧞", MUTED),
        };
        let does = on_click.as_ref().map(|(icon, _)| *icon);
        let buttons = div()
            .absolute()
            .top_0()
            .right_0()
            .flex()
            .rounded_full()
            .bg(rgb(OVERLAY))
            .invisible()
            .group_hover("list-item", |s| s.visible())
            .children(on_menu.clone().map(|menu| {
                crate::button::small_icon_button(("item-menu", i), "󰇘")
                    .tip("More")
                    .on_click(|_, _, cx| cx.stop_propagation())
                    .on_mouse_down(gpui::MouseButton::Left, move |e, window, cx| {
                        cx.stop_propagation();
                        menu(e.position, window, cx)
                    })
            }))
            .children(on_hide.map(|hide| {
                crate::button::small_icon_button(("item-hide", i), "󰈉").tip("Hide").on_click(move |_, window, cx| {
                    cx.stop_propagation();
                    hide(window, cx)
                })
            }));
        div()
            .id(("list-item", i))
            .group("list-item")
            .relative()
            .flex()
            .gap_2()
            .rounded_md()
            .when_some(on_click, |d, (_, handler)| {
                d.cursor_pointer().hover(|s| s.bg(white(0x0c))).on_click(move |_, window, cx| handler(window, cx))
            })
            // As wide as the glyph draws (see `chip_glyph`), so it keeps clear of the text.
            .child(div().flex_none().w(rems(0.9)).font_family(MONO).text_color(rgb(color)).child(glyph))
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .child(div().text_color(rgb(if struck { MUTED } else { TEXT })).when(struck, |d| d.line_through()).child(content))
                    .when(!note.is_empty(), |d| d.child(div().text_xs().text_color(rgb(SUBTLE)).child(note))),
            )
            .child(
                div()
                    .flex_none()
                    .h(rems(1.25))
                    .flex()
                    .items_center()
                    .gap_1p5()
                    .text_xs()
                    .text_color(rgb(MUTED))
                    .children(unpin.map(|unpin| {
                        crate::chip_glyph("󰐃").id("unpin").text_color(rgb(IRIS)).tip("Unpin").on_click(move |_, window, cx| {
                            cx.stop_propagation();
                            unpin(window, cx)
                        })
                    }))
                    .children(does.map(|icon| crate::chip_glyph(icon).text_color(rgb(IRIS))))
                    .children(ago),
            )
            .child(buttons)
            .when_some(on_menu, |d, menu| d.on_mouse_down(gpui::MouseButton::Right, move |e, window, cx| menu(e.position, window, cx)))
    });
    div().flex().flex_col().gap_1().text_sm().children(rows)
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
                .tip(if playing { "Stop" } else { "Play" })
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
                    .tip("Remove")
                    .on_click(move |_, window, cx| remove(window, cx))
                    .child("󰅖"),
            )
        })
}
