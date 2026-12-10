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
