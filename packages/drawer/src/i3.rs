//! Where the drawer sits, through i3: against the right edge of the focused
//! workspace's area, which stops at the bar. Finding that edge is shared
//! with the control panel's drawer (ui::edge).

use std::process::Command;

pub use ui::edge::{Rect, drawer_area};

/// Where the drawer window is now, or None before i3 has mapped it.
pub fn drawer_rect() -> Option<Rect> {
    ui::edge::window_rect("drawer")
}

/// Moves and sizes the drawer window. With `push`, also sets a right gap as
/// wide as it on every workspace, so tiled windows make room.
pub fn place(rect: Rect, push: bool) {
    let mut command = format!(
        r#"[class="^drawer$"] resize set {} px {} px, move position {} px {} px"#,
        rect.w, rect.h, rect.x, rect.y
    );
    if push {
        command += &format!("; gaps right all set {}", rect.w);
    }
    run(&command);
}

/// Takes the drawer off screen into i3's scratchpad. The window, and the
/// chats in it, stay alive: GPUI ends the app when its last window closes.
pub fn hide(push: bool) {
    let mut command = r#"[class="^drawer$"] move scratchpad"#.to_string();
    if push {
        command += "; gaps right all set 0";
    }
    run(&command);
}

/// Brings the drawer back from the scratchpad, on every workspace again.
/// `place` puts it in its strip.
pub fn show() {
    run(r#"[class="^drawer$"] scratchpad show, sticky enable"#);
}

/// Moves the window titled `title` (a notification banner) to `x`, `y`, once
/// i3 has it: in a thread, as the window maps after it is opened.
pub fn place_window(title: &str, x: i32, y: i32) {
    let command = format!(r#"[class="^drawer-notice$" title="^{title}$"] move position {x} px {y} px"#);
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(120));
        run(&command);
    });
}

/// Opens `url` in the browser and brings its window, titled `title`, to the
/// front: i3 only marks a window that asks for it as urgent. In a thread, as
/// the page takes a moment to show.
pub fn open_page(url: String, title: &'static str) {
    std::thread::spawn(move || {
        if !Command::new("xdg-open").arg(url).status().is_ok_and(|s| s.success()) {
            return eprintln!("drawer: xdg-open could not open the page");
        }
        for _ in 0..25 {
            std::thread::sleep(std::time::Duration::from_millis(200));
            if Command::new("i3-msg").args(["-q", &format!(r#"[title="^{title}"] focus"#)]).status().is_ok_and(|s| s.success()) {
                return;
            }
        }
    });
}

fn run(command: &str) {
    let _ = Command::new("i3-msg").args(["-q", command]).status();
}
