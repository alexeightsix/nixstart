//! Files going with a message: attached, listed for "@", and sounds played.

use std::{path::PathBuf, time::Duration};

use gpui::{AnyElement, Context};

use crate::clipboard;

use super::*;

impl Drawer {
    /// Attaches the clipboard's files or image. False if it holds neither,
    /// so Neovim pastes the text.
    pub(super) fn paste_files(&mut self, cx: &mut Context<Self>) -> bool {
        let files = clipboard::files(&store::dir());
        if files.is_empty() {
            return false;
        }
        let active = self.active;
        if let Some(chat) = self.chat_mut(active) {
            chat.files.extend(files);
        }
        cx.notify();
        true
    }

    pub(super) fn remove_file(&mut self, index: usize, cx: &mut Context<Self>) {
        let active = self.active;
        if let Some(chat) = self.chat_mut(active).filter(|c| index < c.files.len()) {
            chat.files.remove(index);
            cx.notify();
        }
    }

    /// Lists the files of the active chat's folder for "@", once, off the UI thread.
    pub(super) fn list_files(&mut self, cx: &mut Context<Self>) {
        let folder = self.folder(self.active_chat());
        if self.file_lists.contains_key(&folder) {
            return;
        }
        // Marks it listed at once, so the list starts once.
        self.file_lists.insert(folder.clone(), Rc::new(Vec::new()));
        cx.spawn(async move |this, cx| {
            let listed = {
                let folder = folder.clone();
                cx.background_executor().spawn(async move { files_in(&folder) }).await
            };
            this.update(cx, |d, cx| {
                d.file_lists.insert(folder, Rc::new(listed));
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    /// Plays a sound, or stops it if it is the one playing.
    pub(super) fn play(&mut self, path: PathBuf, cx: &mut Context<Self>) {
        let mut playing = self.playing.borrow_mut();
        let same = playing.as_ref().is_some_and(|(p, _)| *p == path);
        if let Some((_, mut child)) = playing.take() {
            child.kill().ok();
            child.wait().ok();
        }
        if !same {
            match std::process::Command::new("pw-play").arg(&path).spawn() {
                Ok(child) => *playing = Some((path, child)),
                Err(e) => eprintln!("drawer: cannot play {}: {e}", path.display()),
            }
        }
        drop(playing);
        cx.notify();
        // Redraws the button once the sound ends by itself.
        let watched = self.playing.clone();
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(300)).await;
                let mut playing = watched.borrow_mut();
                match playing.as_mut().map(|(_, child)| child.try_wait()) {
                    Some(Ok(None)) => continue,
                    Some(_) => *playing = None,
                    None => {}
                }
                break;
            }
            this.update(cx, |_, cx| cx.notify()).ok();
        })
        .detach();
    }

    /// Whether the sound at `path` is playing, and what plays or stops it.
    pub(super) fn player(&self, path: &std::path::Path, cx: &Context<Self>) -> (bool, ui::OnClick) {
        let playing = self.playing.borrow().as_ref().is_some_and(|(p, _)| p == path);
        let path = path.to_path_buf();
        (playing, Self::on(cx, move |d, cx| d.play(path.clone(), cx)))
    }
}

/// The most files listed for "@".
const MAX_FILES: usize = 50_000;

/// The files under `folder` for "@": git's list (tracked and untracked, not
/// ignored) in a repository, else a walk that skips hidden folders.
pub(super) fn files_in(folder: &std::path::Path) -> Vec<String> {
    let git = std::process::Command::new("git")
        .args(["ls-files", "--cached", "--others", "--exclude-standard"])
        .current_dir(folder)
        .stderr(std::process::Stdio::null())
        .output();
    if let Ok(out) = git
        && out.status.success()
    {
        return String::from_utf8_lossy(&out.stdout).lines().take(MAX_FILES).map(String::from).collect();
    }
    let mut files = Vec::new();
    let mut dirs = vec![folder.to_path_buf()];
    while let Some(dir) = dirs.pop() {
        let Ok(entries) = std::fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            let path = entry.path();
            if entry.file_name().to_string_lossy().starts_with('.') {
                continue;
            }
            if entry.file_type().is_ok_and(|t| t.is_dir()) {
                dirs.push(path);
            } else if let Ok(relative) = path.strip_prefix(folder) {
                files.push(relative.display().to_string());
                if files.len() >= MAX_FILES {
                    return files;
                }
            }
        }
    }
    files
}

/// A file going with a message: a thumbnail `size` across for an image,
/// a chip with its name for anything else.
pub(super) fn attachment(
    id: impl Into<gpui::ElementId>,
    path: &std::path::Path,
    size: gpui::Pixels,
    on_remove: Option<ui::OnClick>,
    (playing, on_play): (bool, ui::OnClick),
) -> AnyElement {
    if chat::is_audio(path) {
        ui::audio_chip(id, chat::file_name(path), playing, on_play, on_remove).into_any_element()
    } else if chat::is_image(path) {
        ui::thumbnail(id, path.to_path_buf(), size, on_remove).into_any_element()
    } else {
        ui::file_chip(id, chat::file_name(path), on_remove).into_any_element()
    }
}
