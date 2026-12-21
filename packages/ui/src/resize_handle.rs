use gpui::{App, CursorStyle, DragMoveEvent, EmptyView, Window, div, prelude::*, px};

/// What is being dragged while a [`ResizeHandle`] is held.
pub struct Resizing;

type OnDrag = Box<dyn Fn(&DragMoveEvent<Resizing>, &mut Window, &mut App) + 'static>;

/// A thin strip along the left edge of its parent that reports drags,
/// including once the pointer has left the window.
#[derive(IntoElement)]
pub struct ResizeHandle {
    on_drag: OnDrag,
}

impl ResizeHandle {
    pub fn new(on_drag: impl Fn(&DragMoveEvent<Resizing>, &mut Window, &mut App) + 'static) -> Self {
        Self { on_drag: Box::new(on_drag) }
    }
}

impl RenderOnce for ResizeHandle {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        div()
            .id("resize-handle")
            .absolute()
            .left_0()
            .top_0()
            .h_full()
            .w(px(6.))
            .cursor(CursorStyle::ResizeLeftRight)
            .on_drag(Resizing, |_, _, _, cx| cx.new(|_| EmptyView))
            .on_drag_move(self.on_drag)
    }
}
