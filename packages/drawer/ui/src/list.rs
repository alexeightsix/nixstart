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

/// What is being dragged while the scrollbar is held.
pub struct ScrollbarDrag;

/// A thin bar showing where `scroll` is, on the right of its list, that a
/// click or a drag moves; none when it all fits. `on_scrolled` redraws.
pub fn scrollbar(id: &'static str, scroll: &ScrollHandle, on_scrolled: crate::OnClick) -> Option<impl IntoElement> {
    let height = f32::from(scroll.bounds().size.height);
    let max = f32::from(scroll.max_offset().height);
    if max < 1. || height < 1. {
        return None;
    }
    let thumb = (height * height / (height + max)).max(24.);
    let top = (-f32::from(scroll.offset().y) / max).clamp(0., 1.) * (height - thumb);
    // Puts the thumb's middle under the pointer's height.
    let jump = {
        let scroll = scroll.clone();
        move |y: gpui::Pixels| {
            let travel = (height - thumb).max(1.);
            let at = f32::from(y - scroll.bounds().top()) - thumb / 2.;
            let offset = scroll.offset();
            scroll.set_offset(gpui::point(offset.x, gpui::px(-(at / travel).clamp(0., 1.) * max)));
        }
    };
    let (press, drag) = (jump.clone(), jump);
    let (pressed, dragged) = (on_scrolled.clone(), on_scrolled);
    Some(
        div()
            .id(id)
            .absolute()
            .top_0()
            .bottom_0()
            .right_0()
            .w(gpui::px(12.))
            .group("scrollbar")
            .on_mouse_down(gpui::MouseButton::Left, move |e, window, cx| {
                cx.stop_propagation();
                press(e.position.y);
                pressed(window, cx);
            })
            .on_drag(ScrollbarDrag, |_, _, _, cx| cx.new(|_| gpui::EmptyView))
            .on_drag_move::<ScrollbarDrag>(move |e, window, cx| {
                drag(e.event.position.y);
                dragged(window, cx);
            })
            .child(
                div()
                    .absolute()
                    .top(gpui::px(top))
                    .right(gpui::px(3.))
                    .w(gpui::px(4.))
                    .h(gpui::px(thumb))
                    .rounded_full()
                    .bg(white(0x30))
                    .group_hover("scrollbar", |s| s.bg(white(0x50)).w(gpui::px(6.))),
            ),
    )
}
