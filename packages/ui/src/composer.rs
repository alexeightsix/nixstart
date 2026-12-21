use gpui::{AnyElement, App, Window, div, prelude::*, px, rgb};

use crate::{OnClick, TextField, Tip, theme::*};

/// The message box: attached files, a text field, tool buttons on the left
/// and a send button on the right, lit while `ready`, with a stop button
/// beside it while the agent works. Its border takes the `accent` color
/// (the editor's mode, say).
#[derive(IntoElement)]
pub struct Composer {
    field: TextField,
    ready: bool,
    busy: bool,
    files: Vec<AnyElement>,
    accent: Option<u32>,
    tools: Vec<AnyElement>,
    on_send: Option<OnClick>,
    on_stop: Option<OnClick>,
}

impl Composer {
    pub fn new(field: TextField, ready: bool) -> Self {
        Self {
            field,
            ready,
            busy: false,
            files: Vec::new(),
            accent: None,
            tools: Vec::new(),
            on_send: None,
            on_stop: None,
        }
    }

    /// The agent is answering: a stop button shows beside send.
    pub fn busy(mut self, busy: bool) -> Self {
        self.busy = busy;
        self
    }

    pub fn files(mut self, files: Vec<AnyElement>) -> Self {
        self.files = files;
        self
    }

    pub fn accent(mut self, color: u32) -> Self {
        self.accent = Some(color);
        self
    }

    pub fn tool(mut self, element: impl IntoElement) -> Self {
        self.tools.push(element.into_any_element());
        self
    }

    pub fn on_send(mut self, handler: OnClick) -> Self {
        self.on_send = Some(handler);
        self
    }

    pub fn on_stop(mut self, handler: OnClick) -> Self {
        self.on_stop = Some(handler);
        self
    }
}

impl RenderOnce for Composer {
    fn render(self, _: &mut Window, _: &mut App) -> impl IntoElement {
        let button = |id: &'static str, glyph: &'static str, tip: &'static str, color: Option<u32>, on_click: Option<OnClick>| {
            div()
                .id(id)
                .size(px(26.))
                .rounded_full()
                .flex()
                .items_center()
                .justify_center()
                .font_family(MONO)
                .bg(color.map_or(white(0x12), |c| rgb(c).into()))
                .text_color(rgb(if color.is_some() { BASE } else { MUTED }))
                .when(color.is_some(), |s| s.cursor_pointer())
                .when_some(on_click.filter(|_| color.is_some()), |s, on_click| {
                    s.on_click(move |_, window, cx| on_click(window, cx))
                })
                .tip(tip)
                .child(glyph)
        };
        // While the agent works, a written prompt is sent (it joins the turn); stop is its own button.
        let send = button("send", "󰁝", "Send", self.ready.then_some(IRIS), self.on_send);
        let stop = self.busy.then(|| button("stop", "󰓛", "Stop  Esc", Some(LOVE), self.on_stop));

        div().px_3().pb_3().pt_3().child(
            div()
                .flex()
                .flex_col()
                .gap_2()
                .p_3()
                .rounded_2xl()
                .border_1()
                .border_color(match self.accent {
                    Some(color) => gpui::rgba(color << 8 | 0x99),
                    None => white(0x14),
                })
                .bg(white(0x0a))
                .when(!self.files.is_empty(), |d| d.child(div().flex().flex_wrap().gap_1().children(self.files)))
                .child(div().font_family(MONO).text_sm().child(self.field))
                .child(
                    div()
                        .flex()
                        .items_end()
                        .gap_1()
                        // A narrow drawer wraps the tools onto more lines rather than overflowing.
                        .child(div().flex_1().min_w_0().flex().flex_wrap().items_center().gap_1().children(self.tools))
                        .child(div().flex_none().flex().gap_1().children(stop).child(send)),
                ),
        )
    }
}
