use std::rc::Rc;

use gpui::{
    AnyElement, App, Context, ElementId, MouseButton, SharedString, Window, div, prelude::*, px, rgb,
};

use crate::{OnClick, OnPoint, Tip, button::small_icon_button};
use crate::theme::*;

/// A tab being dragged: the caller's key for it, whether it is a whole tab
/// or one chat out of several in it, and its title for the preview under
/// the pointer.
#[derive(Clone)]
pub struct DraggedTab {
    pub key: usize,
    pub whole: bool,
    pub title: SharedString,
}

impl Render for DraggedTab {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .px_3()
            .py_1()
            .rounded_full()
            .bg(glass())
            .border_1()
            .border_color(white(0x24))
            .font_family(FONT)
            .text_xs()
            .text_color(rgb(TEXT))
            .child(self.title.clone())
    }
}

/// What a tab calls when another is dropped on it, with that tab.
pub type OnDrop = Rc<dyn Fn(DraggedTab, &mut Window, &mut App) + 'static>;

/// How a tab is drawn: a pill in a row of tabs, a full-width row in a
/// sidebar (a mark on its left, as herdr has), or the mark alone in a
/// collapsed sidebar.
#[derive(Clone, Copy, Default, PartialEq)]
pub enum TabStyle {
    #[default]
    Pill,
    Row,
    Dot,
}

/// One tab: a label (a title, or a text field while renaming) and a close
/// button, or a pin while pinned. A double click asks to rename it and a
/// right click opens its menu.
#[derive(IntoElement)]
pub struct Tab {
    id: ElementId,
    label: AnyElement,
    active: bool,
    pinned: bool,
    on_select: Option<OnClick>,
    on_rename: Option<OnClick>,
    on_close: Option<OnClick>,
    on_pin: Option<OnClick>,
    on_menu: Option<OnPoint>,
    drag: Option<(DraggedTab, OnDrop)>,
    /// A mark before the title, and whether it pulses.
    status: Option<(&'static str, u32, bool)>,
    style: TabStyle,
    /// The plan's steps done, of how many.
    progress: Option<(usize, usize)>,
    /// It is being read aloud, or (true) muted; a click on that turns it round.
    sound: Option<(bool, OnClick)>,
    /// Quieter: a chat not open, listed in the history.
    dim: bool,
    /// The pointer came onto the tab (true) or left it.
    on_hover: Option<Rc<dyn Fn(bool, &mut Window, &mut App) + 'static>>,
}

impl Tab {
    pub fn new(id: impl Into<ElementId>, label: impl IntoElement, active: bool) -> Self {
        Self {
            id: id.into(),
            label: label.into_any_element(),
            active,
            pinned: false,
            on_select: None,
            on_rename: None,
            on_close: None,
            status: None,
            on_pin: None,
            on_menu: None,
            drag: None,
            style: TabStyle::Pill,
            progress: None,
            sound: None,
            dim: false,
            on_hover: None,
        }
    }

    /// Called as the pointer comes onto the tab (true) and leaves it.
    pub fn on_hover(mut self, handler: impl Fn(bool, &mut Window, &mut App) + 'static) -> Self {
        self.on_hover = Some(Rc::new(handler));
        self
    }

    /// Quieter text, for a chat that is not open.
    pub fn dim(mut self, dim: bool) -> Self {
        self.dim = dim;
        self
    }

    pub fn style(mut self, style: TabStyle) -> Self {
        self.style = style;
        self
    }

    /// Shows `done` of `total` plan steps after the title.
    pub fn progress(mut self, done: usize, total: usize) -> Self {
        self.progress = Some((done, total));
        self
    }

    /// A speaker on the tab, as a browser has: it makes sound, or is `muted`.
    pub fn sound(mut self, muted: bool, on_toggle: OnClick) -> Self {
        self.sound = Some((muted, on_toggle));
        self
    }

    /// Lets the tab be dragged as `dragged`, and calls `on_drop` when
    /// another tab is dropped on this one.
    pub fn draggable(mut self, dragged: DraggedTab, on_drop: OnDrop) -> Self {
        self.drag = Some((dragged, on_drop));
        self
    }

    /// What the chat is doing, as a mark in front of its title: `glyph`
    /// in `color`, pulsing while `working`.
    pub fn status(mut self, glyph: &'static str, color: u32, working: bool) -> Self {
        self.status = Some((glyph, color, working));
        self
    }

    pub fn pinned(mut self, pinned: bool) -> Self {
        self.pinned = pinned;
        self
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

    /// Pins or unpins.
    /// A right click, with where it was.
    pub fn on_menu(mut self, handler: OnPoint) -> Self {
        self.on_menu = Some(handler);
        self
    }

    pub fn on_pin(mut self, handler: OnClick) -> Self {
        self.on_pin = Some(handler);
        self
    }
}

impl RenderOnce for Tab {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        // A pinned tab has no close button: its pin unpins it instead.
        let (glyph, on_end) =
            if self.pinned { ("󰐃", self.on_pin.clone()) } else { ("󰅖", self.on_close) };
        let end = on_end.map(|handler| {
            small_icon_button("end", glyph)
                .tip(if self.pinned { "Unpin" } else { "Close  Ctrl+W" })
                .when(self.pinned, |b| b.text_color(rgb(IRIS)))
                // The tab under it would otherwise take the click as a select.
                .on_click(move |_, window, cx| {
                    cx.stop_propagation();
                    handler(window, cx);
                })
        });
        let (on_select, on_rename, on_menu) = (self.on_select, self.on_rename, self.on_menu);
        let style = self.style;
        // In a sidebar every tab has its mark; an idle one is a dim dot.
        let status = self.status.or((style != TabStyle::Pill).then_some(("󰝥", MUTED, false)));
        // A collapsed sidebar has room for the mark alone.
        let end = end.filter(|_| style != TabStyle::Dot);
        let progress = self.progress.filter(|_| style != TabStyle::Dot).map(|(done, total)| {
            div()
                .flex_none()
                .font_family(MONO)
                .text_color(rgb(if done == total { FOAM } else { MUTED }))
                .child(format!("{done}/{total}"))
        });
        let sound = self.sound.map(|(muted, on_toggle)| {
            small_icon_button("sound", if muted { "󰖁" } else { "󰕾" })
                .tip(if muted { "Unmute" } else { "Mute" })
                .text_color(rgb(if muted { MUTED } else { IRIS }))
                .on_click(move |_, window, cx| {
                    cx.stop_propagation();
                    on_toggle(window, cx);
                })
        });
        // A collapsed sidebar has room for one mark: the speaker, while there is one.
        let status = status.filter(|_| style != TabStyle::Dot || sound.is_none());
        div()
            .id(self.id)
            .flex()
            .flex_none()
            .items_center()
            .gap_2()
            // The height of a tab with its 18px button, with or without one.
            .h(px(if style == TabStyle::Pill { 26. } else { 28. }))
            .map(|t| match style {
                TabStyle::Pill => t
                    .max_w(px(160.))
                    .pl_3()
                    .when(end.is_some(), |t| t.pr_1())
                    .when(end.is_none(), |t| t.pr_3())
                    .rounded_full(),
                TabStyle::Row => t.w_full().pl_2().pr_1().rounded_lg(),
                TabStyle::Dot => t.w(px(28.)).justify_center().rounded_lg(),
            })
            .when(self.active, |t| t.bg(white(0x16)))
            .text_xs()
            .text_color(rgb(if self.active { TEXT } else if self.dim { MUTED } else { SUBTLE }))
            .cursor_pointer()
            .hover(|s| s.text_color(rgb(TEXT)))
            .on_click(move |e, window, cx| {
                let handler = if e.click_count() >= 2 { &on_rename } else { &on_select };
                if let Some(handler) = handler {
                    handler(window, cx);
                }
            })
            .when_some(self.on_hover, |t, on_hover| t.on_hover(move |hovered, window, cx| on_hover(*hovered, window, cx)))
            .when_some(on_menu, |t, on_menu| {
                t.on_mouse_down(MouseButton::Right, move |e, window, cx| on_menu(e.position, window, cx))
            })
            .when_some(self.drag, |t, (dragged, on_drop)| {
                t.on_drag(dragged, |dragged, _, _, cx| cx.new(|_| dragged.clone()))
                    .drag_over::<DraggedTab>(|s, _, _, _| s.bg(iris(0x33)))
                    .on_drop(move |dragged: &DraggedTab, window, cx| on_drop(dragged.clone(), window, cx))
            })
            .children(status.map(|(glyph, color, working)| {
                let mark = div().flex_none().font_family(MONO).text_color(rgb(color)).child(glyph);
                if working {
                    let pulse = gpui::Animation::new(std::time::Duration::from_secs(2))
                        .repeat()
                        .with_easing(gpui::pulsating_between(0.3, 1.));
                    gpui::AnimationExt::with_animation(mark, "working", pulse, |m, delta| m.opacity(delta)).into_any_element()
                } else {
                    mark.into_any_element()
                }
            }))
            // Not beside the close button: that would slide under a click meant to mute, as the voice ends.
            .children(sound)
            .when(style != TabStyle::Dot, |t| t.child(div().flex_1().min_w_0().truncate().child(self.label)).children(progress))
            .children(end)
    }
}
