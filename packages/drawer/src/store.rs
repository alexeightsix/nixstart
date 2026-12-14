//! Chats and settings, kept across restarts in
//! $XDG_STATE_HOME/drawer/chats.json (~/.local/state by default).

use std::{fs, io, path::PathBuf};

use serde::Deserialize;

use crate::chat::Chat;

#[derive(Deserialize)]
pub struct Saved {
    pub chats: Vec<Chat>,
    pub active: usize,
    /// The drawer's width as a fraction of the workspace.
    pub width: f32,
    /// The interface's rem size, in px: Ctrl+= and Ctrl+- change it.
    pub text_size: f32,
    /// How opaque the drawer's background is, in percent (25 to 100).
    #[serde(default = "crate::drawer::default_opacity")]
    pub opacity: f32,
    /// The filter chips' order, by message kind.
    #[serde(default)]
    pub filter_order: Vec<String>,
    /// The skills loaded into each new chat's base prompt.
    #[serde(default = "crate::drawer::default_skills")]
    pub skills: Vec<String>,
    /// The panes, row by row, by chat.
    #[serde(default)]
    pub panes: Vec<Vec<usize>>,
    /// The todo sidebar's side and whether it is collapsed.
    #[serde(default)]
    pub todo_left: bool,
    #[serde(default)]
    pub todo_collapsed: bool,
    /// Its width in px; None until it has been dragged.
    #[serde(default)]
    pub todo_width: Option<f32>,
    #[serde(default)]
    pub tab_side: crate::drawer::TabSide,
    #[serde(default)]
    pub tabs_collapsed: bool,
    #[serde(default)]
    pub notifications: Vec<crate::drawer::Notification>,
    /// Pane sizes as weights: by chat within its row, and by a row's first chat.
    #[serde(default)]
    pub pane_widths: std::collections::HashMap<usize, f32>,
    #[serde(default)]
    pub row_heights: std::collections::HashMap<usize, f32>,
}

/// The drawer's own folder: the saved chats and pasted images.
pub fn dir() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/state")))
        .unwrap_or_else(std::env::temp_dir)
        .join("drawer")
}

fn path() -> PathBuf {
    dir().join("chats.json")
}

/// The saved state, if any. A file that does not parse is set aside as
/// chats.json.bad rather than overwritten.
pub fn load() -> Option<Saved> {
    let text = fs::read_to_string(path()).ok()?;
    match serde_json::from_str(&text) {
        Ok(saved) => Some(saved),
        Err(e) => {
            eprintln!("drawer: {}: {e}; moved to chats.json.bad", path().display());
            fs::rename(path(), path().with_extension("json.bad")).ok();
            None
        }
    }
}

/// Writes `json` whole: to a temporary file first, then renamed over.
pub fn save(json: &str) -> io::Result<()> {
    fs::create_dir_all(dir())?;
    let tmp = path().with_extension("json.tmp");
    fs::write(&tmp, json)?;
    fs::rename(tmp, path())
}
