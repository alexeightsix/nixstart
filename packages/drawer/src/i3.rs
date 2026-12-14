//! Where the drawer sits, through i3: against the right edge of the focused
//! workspace's area, which stops at the bar.

use std::process::Command;

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Rect {
    /// The strip `width` wide along this rect's right edge.
    pub fn right_strip(self, width: i32) -> Rect {
        Rect { x: self.x + self.w - width, w: width, ..self }
    }
}

/// Where the drawer goes: the area of the workspace shown on the primary
/// output ("always shows in the primary monitor (not the laptop monitor)"),
/// or the focused workspace's when no output is primary. Read before any
/// drawer gap is added.
pub fn drawer_area() -> Option<Rect> {
    let primary = Command::new("sh")
        .args(["-c", "i3-msg -t get_outputs | jq -r '.[] | select(.primary and .active) | .name' | head -1"])
        .output()
        .ok()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .filter(|name| !name.is_empty() && !name.contains('"'));
    primary
        .and_then(|name| rect("get_workspaces", &format!(r#".[] | select(.visible and .output == "{name}") | .rect"#)))
        .or_else(|| rect("get_workspaces", ".[] | select(.focused) | .rect"))
}

/// Where the drawer window is now, or None before i3 has mapped it.
pub fn drawer_rect() -> Option<Rect> {
    rect("get_tree", r#".. | objects | select(.window_properties?.class? == "drawer") | .rect"#)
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

fn run(command: &str) {
    let _ = Command::new("i3-msg").args(["-q", command]).status();
}

fn rect(message: &str, filter: &str) -> Option<Rect> {
    let script = format!(
        r#"i3-msg -t {message} | jq -r '{filter} | "\(.x) \(.y) \(.width) \(.height)"' | head -1"#
    );
    let out = Command::new("sh").args(["-c", &script]).output().ok()?;
    let numbers: Vec<i32> = String::from_utf8_lossy(&out.stdout)
        .split_whitespace()
        .filter_map(|n| n.parse().ok())
        .collect();
    match numbers[..] {
        [x, y, w, h] => Some(Rect { x, y, w, h }),
        _ => None,
    }
}
