use gpui::{App, ElementId, SharedString, Window, div, prelude::*, rgb};

use super::{OnClick, icon_button};
use crate::theme::*;

/// One tab: a title to select it and, when closable, a close button.
#[derive(IntoElement)]
pub struct Tab {
    id: ElementId,
    title: SharedString,
    active: bool,
    on_select: Option<OnClick>,
    on_close: Option<OnClick>,
}

impl Tab {
    pub fn new(id: impl Into<ElementId>, title: impl Into<SharedString>, active: bool) -> Self {
        Self { id: id.into(), title: title.into(), active, on_select: None, on_close: None }
    }

    pub fn on_select(mut self, handler: OnClick) -> Self {
        self.on_select = Some(handler);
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
            icon_button((self.id.clone(), "close"), "󰅖")
                .size_5()
                .text_xs()
                // The tab under it would otherwise take the click as a select.
                .on_click(move |e, window, cx| {
                    cx.stop_propagation();
                    on_close(e, window, cx);
                })
        });
        div()
            .id(self.id)
            .flex()
            .flex_none()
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
            .when_some(self.on_select, |tab, on_select| tab.on_click(on_select))
            .child(self.title)
            .children(close)
    }
}
