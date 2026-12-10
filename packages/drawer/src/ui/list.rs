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
        .overflow_y_scroll()
        .track_scroll(scroll)
        .flex()
        .flex_col()
        .gap_4()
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
