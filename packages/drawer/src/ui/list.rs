use gpui::{AnyElement, ElementId, ScrollHandle, SharedString, div, prelude::*, rgb};

use crate::theme::*;

/// A scrolling column of items, or `empty` when there are none.
pub fn scroll_list(
    id: impl Into<ElementId>,
    scroll: &ScrollHandle,
    items: Vec<AnyElement>,
    empty: AnyElement,
) -> impl IntoElement {
    let list = div()
        .id(id)
        .flex_1()
        // Without it the list grows to its content and its parent clips it, unscrollable.
        .min_h_0()
        .overflow_y_scroll()
        .track_scroll(scroll)
        .flex()
        .flex_col()
        // Room under each message for its copy badge.
        .gap_5()
        .p_5();
    if items.is_empty() { list.child(empty) } else { list.children(items) }
}

/// Centred, quiet text for a list with nothing in it.
pub fn empty_state(text: impl Into<SharedString>) -> impl IntoElement {
    div()
        .flex_1()
        .flex()
        .items_center()
        .justify_center()
        .text_sm()
        .text_color(rgb(MUTED))
        .child(text.into())
}

/// A thin bar showing where `scroll` is, on the right of its list; none when
/// it all fits. Redrawn when the drawer is (on scroll, see its callers).
/// shortcut: the thumb shows the position but cannot be dragged.
pub fn scrollbar(scroll: &ScrollHandle) -> Option<impl IntoElement> {
    let height = f32::from(scroll.bounds().size.height);
    let max = f32::from(scroll.max_offset().height);
    if max < 1. || height < 1. {
        return None;
    }
    let thumb = (height * height / (height + max)).max(24.);
    let top = (-f32::from(scroll.offset().y) / max).clamp(0., 1.) * (height - thumb);
    Some(
        div()
            .absolute()
            .top(gpui::px(top))
            .right(gpui::px(3.))
            .w(gpui::px(4.))
            .h(gpui::px(thumb))
            .rounded_full()
            .bg(white(0x30)),
    )
}
