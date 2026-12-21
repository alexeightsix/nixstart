use std::time::Duration;

use gpui::{Animation, AnimationExt as _, ElementId, ease_out_quint, prelude::*, relative};

const SLIDE: Duration = Duration::from_millis(220);

/// Slides an absolutely positioned element in from beyond the right edge of
/// its parent, once, when it first renders.
pub fn slide_in_from_right<E: IntoElement + Styled + 'static>(id: impl Into<ElementId>, element: E) -> impl IntoElement {
    element.with_animation(
        id,
        Animation::new(SLIDE).with_easing(ease_out_quint()),
        |element, delta| element.left(relative(1.0 - delta)),
    )
}
