//! Where a drawer goes: the right edge of a workspace's area, through i3.
//! The agent drawer and the control panel's drawer both open there; this is
//! the one place that decides which screen and how wide.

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

/// The rect `area` wide at `percent` of the area, against its right edge.
pub fn strip(area: Rect, percent: f32) -> Rect {
    area.right_strip(percent_of(area, percent))
}

/// `percent` of the area's width, in px.
pub fn percent_of(area: Rect, percent: f32) -> i32 {
    (area.w as f32 * percent / 100.).round() as i32
}

/// Where the window of X class `class` is now, or None before i3 has mapped
/// it.
pub fn window_rect(class: &str) -> Option<Rect> {
    rect("get_tree", &format!(r#".. | objects | select(.window_properties?.class? == "{class}") | .rect"#))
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn half_the_area_against_its_right_edge() {
        let area = Rect { x: 1920, y: 24, w: 1920, h: 1056 };
        assert_eq!(strip(area, 50.), Rect { x: 2880, y: 24, w: 960, h: 1056 });
        assert_eq!(percent_of(area, 33.), 634);
    }
}
