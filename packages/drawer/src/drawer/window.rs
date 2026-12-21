//! Showing and hiding the drawer, its size and place on the screen, saving,
//! and what it tells the bar and the desktop.

use std::path::PathBuf;

use gpui::Context;

use super::*;

impl Drawer {
    // --- showing and hiding ------------------------------------------------

    /// $mod+a: hide if shown, show if hidden.
    pub fn toggle(&mut self, push: bool, cx: &mut Context<Self>) {
        if self.visible { self.hide(cx) } else { self.show(push, cx) }
    }

    /// $mod+n: show the drawer, or start another chat if it is showing.
    pub fn new_chat_or_show(&mut self, cx: &mut Context<Self>) {
        if self.visible {
            self.new_chat(false, None, cx);
        } else {
            self.show(self.push, cx)
        }
    }

    /// Closing only hides: the chats are still there when it comes back.
    pub fn hide(&mut self, cx: &mut Context<Self>) {
        if self.visible {
            i3::hide(self.push);
            self.visible = false;
            self.moved_at = None;
            self.save();
            cx.notify();
        }
    }

    pub(super) fn show(&mut self, push: bool, cx: &mut Context<Self>) {
        self.push = push;
        i3::show();
        i3::place(self.rect(), push);
        self.visible = true;
        self.shown += 1;
        // It always opens in normal mode, whatever mode it was hidden in.
        self.nvim.input("<C-\\><C-n>");
        let active = self.active;
        if let Some(chat) = self.chat_mut(active) {
            chat.unread = false;
        }
        cx.notify();
    }

    // --- size and place ----------------------------------------------------

    pub(super) fn rect(&self) -> Rect {
        self.area.right_strip(self.width)
    }

    pub(super) fn resize(&mut self, width: i32, cx: &mut Context<Self>) {
        let width =
            width.clamp(percent_of(self.area, MIN_PERCENT), percent_of(self.area, MAX_PERCENT));
        if width != self.width {
            self.width = width;
            i3::place(self.rect(), self.push);
            cx.notify();
        }
    }

    pub(super) fn set_text_size(&mut self, size: f32, cx: &mut Context<Self>) {
        self.text_size = size.clamp(*TEXT_SIZES.start(), *TEXT_SIZES.end());
        cx.notify();
    }

    /// Puts the window back if something else moved it, such as i3's
    /// $mod+drag. Called on a timer.
    pub fn keep_in_place(&mut self, cx: &mut Context<Self>) {
        let Some(moved_at) = self.moved_at else { return };
        if !self.visible || cx.has_active_drag() || moved_at.elapsed() < SETTLE {
            return;
        }
        match i3::drawer_rect() {
            // Not mapped yet.
            None => return,
            Some(rect) if rect == self.rect() => {}
            Some(_) => i3::place(self.rect(), self.push),
        }
        self.moved_at = None;
    }

    // --- saving ------------------------------------------------------------

    /// Writes the chats and settings once they have been still for a moment.
    /// Called on a timer.
    pub fn save_when_settled(&mut self) {
        if self.changed_at.is_some_and(|at| at.elapsed() >= SAVE_AFTER) {
            self.save();
        }
    }

    pub(super) fn save(&mut self) {
        self.changed_at = None;
        let json = serde_json::json!({
            "chats": &self.chats,
            "active": self.active,
            "width": self.width as f32 / self.area.w as f32,
            "text_size": self.text_size,
            "opacity": self.opacity,
            "transparent": self.transparent,
            "filter_order": self.filter_order,
            "agent_key": self.agent_key,
            "skills": self.skills,
            "models": self.models,
            "claude_limits": self.claude_limits,
            "hidden_models": self.hidden_models,
            "folded_folders": self.folded_folders,
            "tabs": self.tabs,
            "todo_left": self.todo_left,
            "todo_collapsed": self.todo_collapsed,
            "todo_width": self.todo_width,
            "prompt_height": self.prompt_height,
            "todo_filter": self.todo_filter,
            "tab_side": self.tab_side,
            "banner_position": self.banner_position,
            "tabs_collapsed": self.tabs_collapsed,
            "diff_split": self.diff_split,
            "todos_board": self.todos_board,
            "schedules_graph": self.schedules_graph,
            "notifications": self.notifications,
            "shared_widgets": self.shared_widgets,
            "hooks_off": self.voice.off,
            "voice": self.voice.name,
        })
        .to_string();
        if json != self.saved {
            match store::save(&json) {
                Ok(()) => self.saved = json,
                Err(e) => eprintln!("drawer: cannot save the chats: {e}"),
            }
        }
    }

    /// Starts the drawer afresh, as a new build or after a hang: saves, then
    /// becomes a new drawer in the same process. Its Neovim loses its pipes
    /// and exits; agents under Rex run on and are reattached (host.rs), the
    /// others exit and their chats resume their sessions.
    pub(super) fn reload(&mut self) {
        use std::os::unix::process::CommandExt;
        self.save();
        let args: Vec<String> = std::env::args().skip(1).collect();
        // The newest build: the profile's `drawer` on PATH, which a rebuild
        // repoints; this process's own store path is the old build. Else the
        // binary's own path, not /proc/self/exe, so the process keeps its name
        // ("drawer", not "exe") for pgrep and the like.
        let exe = newest_build(&std::env::var("PATH").unwrap_or_default())
            .or_else(|| std::env::current_exe().ok())
            .unwrap_or_else(|| "/proc/self/exe".into());
        let error = std::process::Command::new(exe).args(args).exec();
        eprintln!("drawer: cannot reload: {error}");
    }

    /// The bar's block or a notification: shows the chat waiting on the
    /// user, else the first with an unread answer, else just the drawer.
    pub fn attend(&mut self, cx: &mut Context<Self>) {
        let wanted = self.chats.iter().find(|c| c.waiting()).or_else(|| self.chats.iter().find(|c| c.unread));
        if let Some(id) = wanted.map(|c| c.id) {
            self.open(id, cx);
        }
        if !self.visible {
            self.show(self.push, cx);
        }
    }

    /// Writes what the chats are doing for the bar (home/desktop/wm/statusbar.nix)
    /// when it changes. Called on a timer.
    pub fn write_status(&mut self) {
        let count = |f: &dyn Fn(&Chat) -> bool| self.chats.iter().filter(|c| f(c)).count();
        let status = serde_json::json!({
            "waiting": count(&|c| c.waiting()),
            "unread": count(&|c| c.unread),
            "working": count(&|c| c.busy && !c.waiting()),
        })
        .to_string();
        if status != self.status {
            if let Err(e) = std::fs::write(status_file(), &status) {
                eprintln!("drawer: cannot write its status: {e}");
            }
            self.status = status;
        }
    }
}

/// Where the bar reads the drawer's counts.
pub(super) fn status_file() -> PathBuf {
    let dir = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into());
    PathBuf::from(dir).join("drawer-status.json")
}

/// The first `drawer` on `path` outside the Nix store: a profile's link,
/// which points at the newest build. The wrapper's own store entries are
/// skipped, as they are this build.
fn newest_build(path: &str) -> Option<std::path::PathBuf> {
    std::env::split_paths(path)
        .filter(|dir| !dir.starts_with("/nix/store"))
        .map(|dir| dir.join("drawer"))
        .find(|exe| exe.is_file())
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_reload_skips_store_paths() {
        let dir = std::env::temp_dir().join(format!("drawer-reload-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("drawer"), "").unwrap();
        let path = format!("/nix/store/x-drawer/bin:/nonexistent:{}", dir.display());
        assert_eq!(super::newest_build(&path), Some(dir.join("drawer")));
        assert_eq!(super::newest_build("/nix/store/x/bin"), None);
        std::fs::remove_dir_all(&dir).ok();
    }
}
