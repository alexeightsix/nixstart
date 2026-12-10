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

/// The focused workspace's area. Set before any drawer gap is added.
pub fn focused_area() -> Option<Rect> {
    rect("get_workspaces", ".[] | select(.focused) | .rect")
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
    let _ = Command::new("i3-msg").args(["-q", &command]).status();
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
