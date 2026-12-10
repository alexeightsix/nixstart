//! The drawer: an agent chat in a strip along the right edge of the screen.
//! Each chat is a Claude Code session on the subscription login (agent.rs),
//! the prompt is a real Neovim (nvim.rs), and chats are kept across
//! restarts (store.rs).
//!
//!   drawer           show, or hide the shown one ($mod+a)
//!   drawer --new     show, or start another chat in the shown one ($mod+n)
//!   drawer --push    as `drawer`, with tiled windows pushed aside ($mod+Shift+a)
//!   drawer --attend  show the chat waiting on you, else one with an unread answer
//!
//! The first start keeps running; hiding it (those keys, Ctrl+Q, i3's kill)
//! keeps its chats. i3 floats it on every workspace (home/desktop/wm/i3.nix);
//! i3.rs places it.

mod agent;
mod chat;
mod clipboard;
mod drawer;
mod i3;
mod instance;
mod markdown;
mod nvim;
mod store;
mod theme;
mod ui;

use std::time::Duration;

use gpui::{
    App, Application, Bounds, WindowBackgroundAppearance, WindowBounds, WindowKind, WindowOptions,
    point, prelude::*, px, size,
};

use crate::{drawer::Drawer, instance::Request};

/// How often requests from later starts, and the window's position, are checked.
const TICK: Duration = Duration::from_millis(50);

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let flag = |name: &str| args.iter().any(|a| a == name);
    let push = flag("--push");
    let request = if flag("--new") {
        Request::NewChat
    } else if flag("--attend") {
        Request::Attend
    } else {
        Request::Toggle { push }
    };

    if instance::send(request) {
        return;
    }
    let requests = instance::listen().expect("drawer: cannot listen on its socket");
    let area = i3::focused_area().unwrap_or(i3::Rect { x: 0, y: 0, w: 1920, h: 1080 });
    let start = drawer::opening_rect(area);

    Application::new().run(move |cx: &mut App| {
        let bounds = Bounds::new(
            point(px(start.x as f32), px(start.y as f32)),
            size(px(start.w as f32), px(start.h as f32)),
        );
        let window = cx
            .open_window(
                WindowOptions {
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    titlebar: None,
                    // A notification-type window: i3 floats it without asking.
                    kind: WindowKind::PopUp,
                    window_background: WindowBackgroundAppearance::Transparent,
                    app_id: Some("drawer".into()),
                    is_movable: false,
                    is_resizable: false,
                    ..Default::default()
                },
                |window, cx| {
                    let drawer = cx.new(|cx| Drawer::new(area, push, window, cx));
                    // i3's kill ($mod+q) only asks; it hides the drawer instead.
                    let weak = drawer.downgrade();
                    window.on_window_should_close(cx, move |_, cx| {
                        weak.update(cx, |d, cx| d.hide(cx)).ok();
                        false
                    });
                    let focus = drawer.read(cx).focus().clone();
                    window.focus(&focus);
                    drawer
                },
            )
            .expect("drawer: cannot open its window");

        cx.spawn(async move |cx| {
            loop {
                cx.background_executor().timer(TICK).await;
                for request in requests.try_iter() {
                    match request {
                        Request::Toggle { push } => {
                            window.update(cx, |d, _, cx| d.toggle(push, cx)).ok()
                        }
                        Request::NewChat => {
                            window.update(cx, |d, _, cx| d.new_chat_or_show(cx)).ok()
                        }
                        Request::Attend => window.update(cx, |d, _, cx| d.attend(cx)).ok(),
                    };
                }
                let checked = window.update(cx, |d, _, cx| {
                    d.keep_in_place(cx);
                    d.save_when_settled();
                    d.write_status();
                });
                if checked.is_err() {
                    break;
                }
            }
        })
        .detach();
        cx.activate(true);
    });
}
