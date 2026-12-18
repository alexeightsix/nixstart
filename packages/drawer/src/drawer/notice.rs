//! Notifications, the drawer's own ("do not use the linux notify thingy,
//! let's make our own... make it look nice apple style"): a banner in a
//! small popup window at the top middle of the screen (or where the settings
//! put it, `BannerPosition`), a sound, and a queue
//! of every one kept for the API (and a UI later).

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use gpui::{
    Animation, AnimationExt as _, AnyWindowHandle, App, Bounds, Context, SharedString, WeakEntity, Window,
    WindowBackgroundAppearance, WindowBounds, WindowKind, WindowOptions, div, ease_out_quint, point, prelude::*, px, size,
};
use serde::{Deserialize, Serialize};

use super::*;

/// The most notifications the queue keeps; the oldest go first.
const KEPT: usize = 200;
/// A banner's size, and the room between banners and the screen's edge.
const WIDTH: f32 = 380.;
const HEIGHT: f32 = 96.;
const MARGIN: f32 = 12.;
/// How long a banner stays: one that asks for the user stays longer.
const SHOWN: Duration = Duration::from_secs(6);
const SHOWN_URGENT: Duration = Duration::from_secs(20);

/// Where on the screen banners show ("the toaster should be middle of screen
/// (top)… allow me to configure POS").
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum BannerPosition {
    TopLeft,
    #[default]
    Top,
    TopRight,
    BottomLeft,
    Bottom,
    BottomRight,
}

impl BannerPosition {
    /// Every place, in the settings page's order.
    pub const ALL: [Self; 6] = [Self::TopLeft, Self::Top, Self::TopRight, Self::BottomLeft, Self::Bottom, Self::BottomRight];

    pub fn label(self) -> &'static str {
        match self {
            Self::TopLeft => "Top left",
            Self::Top => "Top",
            Self::TopRight => "Top right",
            Self::BottomLeft => "Bottom left",
            Self::Bottom => "Bottom",
            Self::BottomRight => "Bottom right",
        }
    }

    fn bottom(self) -> bool {
        matches!(self, Self::BottomLeft | Self::Bottom | Self::BottomRight)
    }

    /// The top left corner of the `n`th banner on screen in `area`: banners
    /// stack away from the edge they are on.
    fn place(self, area: Rect, n: usize) -> (f32, f32) {
        let (left, w) = (area.x as f32, area.w as f32);
        let x = match self {
            Self::TopLeft | Self::BottomLeft => left + MARGIN,
            Self::Top | Self::Bottom => left + (w - WIDTH) / 2.,
            Self::TopRight | Self::BottomRight => left + w - WIDTH - MARGIN,
        };
        let step = n as f32 * (HEIGHT + MARGIN / 2.);
        let y = if self.bottom() { (area.y + area.h) as f32 - MARGIN - HEIGHT - step } else { area.y as f32 + MARGIN + step };
        (x, y)
    }

    /// Where a banner slides in from, as an offset of 1 at the start: its side
    /// in a corner, above or below in the middle.
    fn slide(self) -> (f32, f32) {
        match self {
            Self::TopLeft | Self::BottomLeft => (-1., 0.),
            Self::TopRight | Self::BottomRight => (1., 0.),
            Self::Top => (0., -1.),
            Self::Bottom => (0., 1.),
        }
    }
}

/// One notification in the queue.
#[derive(Clone, Debug, Serialize, Deserialize, schemars::JsonSchema)]
pub struct Notification {
    pub chat: usize,
    pub title: String,
    pub body: String,
    /// It asks for the user (a permission or a question), rather than saying a turn is done.
    pub urgent: bool,
    /// Something told (the `notify` action), not a turn's end.
    #[serde(default)]
    pub note: bool,
    /// Seconds since the Unix epoch.
    pub at: u64,
}

/// A banner's window: the notification, and the drawer to open its chat in.
pub struct Banner {
    notification: Notification,
    drawer: WeakEntity<Drawer>,
    /// Where it slides in from (`BannerPosition::slide`).
    from: (f32, f32),
}

impl Drawer {
    /// Chat `chat` asks for the user (`urgent`) or is done: a sound, the queue,
    /// and a banner while the drawer is hidden.
    pub(super) fn notify(&mut self, chat: usize, body: &str, urgent: bool, banner: bool, cx: &mut Context<Self>) {
        play_sound(urgent);
        self.notice(chat, body, urgent, false, banner, cx);
    }

    /// Shows `text` as chat `chat`'s in a popup, without a sound, whether the
    /// drawer is on screen or not.
    pub(super) fn popup(&mut self, chat: usize, text: &str, cx: &mut Context<Self>) {
        self.notice(chat, text, false, true, true, cx);
    }

    fn notice(&mut self, chat: usize, body: &str, urgent: bool, note: bool, banner: bool, cx: &mut Context<Self>) {
        let Some(title) = self.chat(chat).map(|c| c.title.to_string()) else { return };
        let at = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
        let notification = Notification { chat, title, body: body.chars().take(300).collect(), urgent, note, at };
        self.notifications.push(notification.clone());
        let over = self.notifications.len().saturating_sub(KEPT);
        self.notifications.drain(..over);
        if banner {
            self.show_banner(notification, cx);
        }
    }

    /// Opens a banner under any still on screen.
    fn show_banner(&mut self, notification: Notification, cx: &mut Context<Self>) {
        self.banners.retain(|w| w.update(cx, |_, _, _| ()).is_ok());
        let area = i3::drawer_area().unwrap_or(self.area);
        let n = self.banners.len();
        let (x, y) = self.banner_position.place(area, n);
        let from = self.banner_position.slide();
        let title = format!("drawer-notice-{}", notification.at * 1000 + n as u64);
        let stays = if notification.urgent { SHOWN_URGENT } else { SHOWN };
        let drawer = cx.weak_entity();
        let options = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(Bounds::new(point(px(x), px(y)), size(px(WIDTH), px(HEIGHT))))),
            titlebar: None,
            // A notification-type window: i3 floats it.
            kind: WindowKind::PopUp,
            window_background: WindowBackgroundAppearance::Transparent,
            app_id: Some("drawer-notice".into()),
            focus: false,
            is_movable: false,
            is_resizable: false,
            ..Default::default()
        };
        let opened = cx.open_window(options, |window, cx| {
            window.set_window_title(&title);
            cx.new(|_| Banner { notification, drawer, from })
        });
        let Ok(handle) = opened else { return };
        let handle: AnyWindowHandle = handle.into();
        self.banners.push(handle);
        // i3 may not honour the asked-for place for a floating window: put it there.
        i3::place_window(&title, x as i32, y as i32);
        cx.spawn(async move |_, cx| {
            cx.background_executor().timer(stays).await;
            handle.update(cx, |_, window, _| window.remove_window()).ok();
        })
        .detach();
    }
}

/// The freedesktop sound for asking (a message) or for done (complete).
fn play_sound(urgent: bool) {
    let dir = std::env::var("DRAWER_SOUNDS").unwrap_or_else(|_| "/run/current-system/sw/share/sounds/freedesktop/stereo".into());
    let file = if urgent { "message-new-instant.oga" } else { "complete.oga" };
    let _ = std::process::Command::new("pw-play").arg(format!("{dir}/{file}")).spawn().map(|mut c| {
        std::thread::spawn(move || c.wait());
    });
}

impl Render for Banner {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let n = &self.notification;
        let (chat, drawer) = (n.chat, self.drawer.clone());
        // An app icon as macOS draws one: a rounded square with the glyph.
        let icon = div()
            .flex_none()
            .size(px(38.))
            .rounded(px(9.))
            .bg(rgb(if n.urgent { LOVE } else { IRIS }))
            .flex()
            .items_center()
            .justify_center()
            .font_family(MONO)
            .text_lg()
            .text_color(rgb(BASE))
            .child("󰚩");
        let card = div()
            .id("banner")
            .size_full()
            .flex()
            .items_center()
            .gap_3()
            .px_4()
            .rounded(px(18.))
            .bg(glass())
            .border_1()
            .border_color(white(0x1c))
            .shadow_lg()
            .font_family(FONT)
            .cursor_pointer()
            .hover(|s| s.border_color(white(0x30)))
            .child(icon)
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .overflow_hidden()
                    .flex()
                    .flex_col()
                    .gap_0p5()
                    .child(
                        div()
                            .flex()
                            .items_baseline()
                            .gap_2()
                            .child(div().flex_1().min_w_0().truncate().text_sm().font_weight(gpui::FontWeight::SEMIBOLD).text_color(rgb(TEXT)).child(SharedString::from(n.title.clone())))
                            .child(div().flex_none().text_xs().text_color(rgb(MUTED)).child(if n.note { "" } else if n.urgent { "asks" } else { "done" })),
                    )
                    // One paragraph: line_clamp clamps each hard line on its own, so a body with newlines spilled out.
                    .child(div().overflow_hidden().text_sm().line_clamp(2).text_color(rgb(SUBTLE)).child(SharedString::from(n.body.split_whitespace().collect::<Vec<_>>().join(" ")))),
            )
            // A click opens the chat in the drawer and dismisses the banner.
            .on_click(move |_, window, cx: &mut App| {
                drawer
                    .update(cx, |d, cx| {
                        let push = d.push;
                        d.dispatch(Action::Show { push }, cx);
                        d.dispatch(Action::Open { chat }, cx);
                    })
                    .ok();
                window.remove_window();
            });
        let (dx, dy) = self.from;
        div().size_full().p(px(4.)).child(card.with_animation(
            "slide",
            Animation::new(Duration::from_millis(280)).with_easing(ease_out_quint()),
            move |card, delta| card.opacity(delta).ml(px(40. * dx * (1. - delta))).mt(px(24. * dy * (1. - delta))),
        ))
    }
}
