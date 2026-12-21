//! The drawer: an agent chat in a strip along the right edge of the screen.
//! Each chat is a Claude Code session on the subscription login (agent.rs),
//! the prompt is a real Neovim (nvim.rs), and chats are kept across
//! restarts (store.rs).
//!
//!   drawer           show, or hide the shown one ($mod+a)
//!   drawer --new     show, or start another chat in the shown one ($mod+n)
//!   drawer --push    only show, with tiled windows pushed aside ($mod+Shift+a):
//!                    never hides, never starts a chat
//!   drawer --attend  show the chat waiting on you, else one with an unread answer
//!   drawer ctl …     drive the running drawer: any action or query (instance.rs)
//!   drawer host …    run a chat's agent in a Rex terminal (host.rs; the drawer starts it)
//!
//! The first start keeps running; hiding it (those keys, Ctrl+Q, i3's kill)
//! keeps its chats. i3 floats it on every workspace (home/desktop/wm/i3.nix);
//! i3.rs places it.

// The state query's json! is deep enough to need more than the default 128.
#![recursion_limit = "256"]

mod agent;
mod answers;
mod chat;
mod clipboard;
mod drawer;
mod github;
mod host;
mod i3;
mod instance;
mod nvim;
mod settings;
mod store;
mod schedule;
mod usage;
mod voice;
mod widget;

use std::time::Duration;

use gpui::{
    App, Application, Bounds, WindowBackgroundAppearance, WindowBounds, WindowKind, WindowOptions,
    point, prelude::*, px, size,
};

use crate::drawer::Drawer;

/// How often requests from the socket, and the window's position, are checked.
const TICK: Duration = Duration::from_millis(50);

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().is_some_and(|a| a == "ctl") {
        std::process::exit(instance::ctl(&args[1..]));
    }
    // Claude Code's hooks for drawer chats: `drawer hook stop`.
    if args.first().is_some_and(|a| a == "hook") {
        std::process::exit(instance::hook(&args[1..]));
    }
    // A chat's agent under Rex, outliving the drawer: `drawer host <spec>` (host.rs).
    if args.first().is_some_and(|a| a == "host") {
        std::process::exit(host::main(&args[1..]));
    }
    // A GitHub pull request's rows, the `github` widget's command (github.rs).
    if args.first().is_some_and(|a| a == "gh-pr") {
        std::process::exit(github::main(&args[1..]));
    }
    // The control API's reference, generated from the code: markdown, or the JSON Schema.
    if args.first().is_some_and(|a| a == "api") {
        match args.get(1).map(String::as_str) {
            Some("--json") => println!("{:#}", drawer::api::schema()),
            // The settings file's schema: `drawer api --settings`.
            Some("--settings") => println!("{:#}", serde_json::json!(schemars::schema_for!(settings::Settings))),
            _ => print!("{}", drawer::api::reference()),
        }
        return;
    }
    let flag = |name: &str| args.iter().any(|a| a == name);
    let push = flag("--push");
    // The first protocol's words, which an older running drawer also takes;
    // `--push` sends a `show` action instead of the old `toggle-push`.
    let word = if flag("--new") {
        "new-chat"
    } else if flag("--attend") {
        "attend"
    } else if push {
        // Show only: a running drawer stays up (and makes room) rather than hiding.
        r#"{"action":"show","push":true}"#
    } else {
        "toggle"
    };

    if instance::send(word) {
        return;
    }
    let calls = instance::listen().expect("drawer: cannot listen on its socket");
    let area = i3::drawer_area().unwrap_or(i3::Rect { x: 0, y: 0, w: 1920, h: 1080 });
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
                for call in calls.try_iter() {
                    window.update(cx, |d, _, cx| d.handle(call.request, call.reply, cx)).ok();
                }
                let checked = window.update(cx, |d, _, cx| {
                    d.keep_in_place(cx);
                    d.save_when_settled();
                    d.write_status();
                    d.check_waiters();
                    d.refresh_widgets(cx);
                    d.run_schedules(cx);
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
