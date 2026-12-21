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
    /// Off, the background is opaque whatever `opacity` says.
    #[serde(default = "crate::drawer::default_transparent")]
    pub transparent: bool,
    /// The filter chips' order, by message kind.
    #[serde(default)]
    pub filter_order: Vec<String>,
    /// The key that starts a reference to another chat.
    #[serde(default)]
    pub agent_key: Option<char>,
    /// The skills loaded into each new chat's base prompt.
    #[serde(default = "crate::drawer::default_skills")]
    pub skills: Vec<String>,
    /// Each agent's models, as its last session listed them.
    #[serde(default)]
    pub models: std::collections::BTreeMap<crate::agent::Agent, Vec<(String, String)>>,
    /// Claude's plan limits as a turn last told them, and when (Unix seconds).
    #[serde(default)]
    pub claude_limits: Option<(u64, crate::agent::Limits)>,
    /// The models left out of the model menu.
    #[serde(default)]
    pub hidden_models: Vec<String>,
    /// Folders folded in the chat list.
    #[serde(default)]
    pub folded_folders: Vec<String>,
    /// The tabs in order, each with its split.
    #[serde(default)]
    pub tabs: Vec<crate::drawer::Tab>,
    /// Older saves' one grid for the whole drawer, row by row (`from_rows`).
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
    /// The prompt's height in px; 0 until it has been dragged.
    #[serde(default)]
    pub prompt_height: f32,
    /// The todo statuses shown; all when empty.
    #[serde(default)]
    pub todo_filter: Vec<String>,
    #[serde(default)]
    pub tab_side: crate::drawer::TabSide,
    #[serde(default)]
    pub banner_position: crate::drawer::BannerPosition,
    #[serde(default)]
    pub tabs_collapsed: bool,
    #[serde(default)]
    pub diff_split: bool,
    #[serde(default)]
    pub todos_board: bool,
    #[serde(default)]
    pub schedules_graph: bool,
    #[serde(default)]
    pub notifications: Vec<crate::drawer::Notification>,
    /// The spoken commands turned off, by their words: until when (Unix seconds), or no end.
    #[serde(default)]
    pub hooks_off: std::collections::BTreeMap<String, Option<u64>>,
    /// The widgets several chats show, each once (`Drawer::shared_widgets`).
    #[serde(default)]
    pub shared_widgets: Vec<crate::widget::Widget>,
    /// The voice replies are read in (`alba` when none).
    #[serde(default)]
    pub voice: Option<String>,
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
