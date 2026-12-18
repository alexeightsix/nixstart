use gpui::{AnyElement, ElementId, ListState, ScrollHandle, SharedString, div, point, prelude::*, px, rgb};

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

/// What is being dragged while a scrollbar is held: which one, as every one
/// on screen hears of the drag.
pub struct ScrollbarDrag(SharedString);

/// Something scrolled vertically that a [`scrollbar`] can show and move: a
/// plain scrolling div's handle, or a virtual list's state.
pub trait ScrollState: Clone + 'static {
    /// The visible height, and its top in window coordinates.
    fn viewport(&self) -> (f32, f32);
    /// How far it scrolls, at most.
    fn max(&self) -> f32;
    /// How far down it is scrolled, from 0 to `max`.
    fn scrolled(&self) -> f32;
    fn scroll_to(&self, y: f32);
}

impl ScrollState for ScrollHandle {
    fn viewport(&self) -> (f32, f32) {
        let b = self.bounds();
        (f32::from(b.size.height), f32::from(b.top()))
    }
    fn max(&self) -> f32 {
        f32::from(self.max_offset().height)
    }
    fn scrolled(&self) -> f32 {
        -f32::from(self.offset().y)
    }
    fn scroll_to(&self, y: f32) {
        self.set_offset(point(self.offset().x, px(-y)));
    }
}

impl ScrollState for ListState {
    fn viewport(&self) -> (f32, f32) {
        let b = self.viewport_bounds();
        (f32::from(b.size.height), f32::from(b.top()))
    }
    fn max(&self) -> f32 {
        f32::from(self.max_offset_for_scrollbar().height)
    }
    fn scrolled(&self) -> f32 {
        -f32::from(self.scroll_px_offset_for_scrollbar().y)
    }
    fn scroll_to(&self, y: f32) {
        self.set_offset_from_scrollbar(point(px(0.), px(-y)));
    }
}

/// A thin bar showing where `scroll` is, on the right of its list, that a
/// click or a drag moves; none when it all fits. `on_scrolled` redraws.
pub fn scrollbar(id: impl Into<SharedString>, scroll: &impl ScrollState, on_scrolled: crate::OnClick) -> Option<impl IntoElement> {
    let id = id.into();
    let (height, _) = scroll.viewport();
    let max = scroll.max();
    if max < 1. || height < 1. {
        return None;
    }
    let thumb = (height * height / (height + max)).max(24.);
    let top = (scroll.scrolled() / max).clamp(0., 1.) * (height - thumb);
    // Puts the thumb's middle under the pointer's height.
    let jump = {
        let scroll = scroll.clone();
        move |y: gpui::Pixels| {
            let travel = (height - thumb).max(1.);
            let at = f32::from(y) - scroll.viewport().1 - thumb / 2.;
            scroll.scroll_to((at / travel).clamp(0., 1.) * max);
        }
    };
    let (press, drag) = (jump.clone(), jump);
    let (pressed, dragged) = (on_scrolled.clone(), on_scrolled);
    Some(
        div()
            .id(id.clone())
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
            .on_drag(ScrollbarDrag(id.clone()), |_, _, _, cx| cx.new(|_| gpui::EmptyView))
            .on_drag_move::<ScrollbarDrag>(move |e, window, cx| {
                if e.drag(cx).0 == id {
                    drag(e.event.position.y);
                    dragged(window, cx);
                }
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
