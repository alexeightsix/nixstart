use gpui::{AnyElement, App, ElementId, Window, div, prelude::*, px, rgb};

use super::{OnClick, icon_button};
use crate::theme::*;

/// One tab: a label (a title, or a text field while renaming) and, when
/// closable, a close button. A double click asks to rename it.
#[derive(IntoElement)]
pub struct Tab {
    id: ElementId,
    label: AnyElement,
    active: bool,
    on_select: Option<OnClick>,
    on_rename: Option<OnClick>,
    on_close: Option<OnClick>,
}

impl Tab {
    pub fn new(id: impl Into<ElementId>, label: impl IntoElement, active: bool) -> Self {
        Self {
            id: id.into(),
            label: label.into_any_element(),
            active,
            on_select: None,
            on_rename: None,
            on_close: None,
        }
    }

    pub fn on_select(mut self, handler: OnClick) -> Self {
        self.on_select = Some(handler);
        self
    }

    pub fn on_rename(mut self, handler: OnClick) -> Self {
        self.on_rename = Some(handler);
        self
    }

    pub fn on_close(mut self, handler: OnClick) -> Self {
        self.on_close = Some(handler);
        self
    }
}

impl RenderOnce for Tab {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let (bg, fg) = if self.active { (OVERLAY, TEXT) } else { (SURFACE, MUTED) };
        let close = self.on_close.map(|on_close| {
            icon_button("close", "󰅖")
                .size_5()
                .text_xs()
                // The tab under it would otherwise take the click as a select.
                .on_click(move |e, window, cx| {
                    cx.stop_propagation();
                    on_close(e, window, cx);
                })
        });
        let (on_select, on_rename) = (self.on_select, self.on_rename);
        div()
            .id(self.id)
            .flex()
            .flex_none()
            .max_w(px(160.))
            .items_center()
            .gap_1()
            .pl_3()
            .pr_1()
            .py_1()
            .rounded_md()
            .bg(rgb(bg))
            .text_xs()
            .text_color(rgb(fg))
            .cursor_pointer()
            .hover(|s| s.text_color(rgb(TEXT)))
            .on_click(move |e, window, cx| {
                let handler = if e.click_count() >= 2 { &on_rename } else { &on_select };
                if let Some(handler) = handler {
                    handler(e, window, cx);
                }
            })
            .child(div().truncate().child(self.label))
            .children(close)
    }
}
