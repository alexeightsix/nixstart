//! The menus: a setting's choices and the completions above the composer,
//! and the right-click menu.

use gpui::{AnyElement, Context, SharedString, Window, div, prelude::*};

use super::*;

impl Drawer {
    /// The completions for "/" or "@": a click, or Tab, writes one in.
    pub(super) fn completion_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let completion = self.completion().filter(|_| self.menu.is_none())?;
        let picked = self.pick.min(completion.items.len() - 1);
        let items = completion
            .items
            .into_iter()
            .enumerate()
            .map(|(i, (label, _))| (SharedString::from(label), i == picked, Self::act(cx, Action::Complete { index: i })))
            .collect();
        Some(ui::menu(completion.title, items).into_any_element())
    }

    /// The open setting's choices, above the composer.
    pub(super) fn settings_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let open = self.menu.as_ref()?;
        let setting = self.active_chat().settings.iter().find(|s| &s.id == open)?;
        let items = setting
            .options
            .iter()
            .map(|(value, name)| {
                let set = Action::Set { chat: None, setting: setting.id.clone(), value: value.clone() };
                (SharedString::from(name.clone()), *value == setting.current, Self::act(cx, set))
            })
            .collect();
        Some(ui::menu(setting.name.clone(), items).into_any_element())
    }

    /// A right-click menu, over a backdrop that closes it.
    pub(super) fn context_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let (position, target) = self.context?;
        // Every item closes the menu, then does its thing.
        let item = |label: &str, hint: &'static str, action: Action| {
            let run = Self::on(cx, move |d, cx| {
                d.dispatch(Action::CloseMenus, cx);
                d.dispatch(action.clone(), cx);
            });
            (SharedString::from(label.to_string()), hint, run)
        };
        let mut items: Vec<(SharedString, &'static str, ui::OnClick)> = Vec::new();
        match target {
            MenuFor::Message(message) => {
                if self.selected_text().is_some() {
                    items.push(item("Copy", "Ctrl+C", Action::CopySelection));
                }
                items.push(item("Copy message", "", Action::CopyMessage { chat: None, message }));
                if matches!(self.active_chat().messages.get(message), Some(Message::User { .. })) {
                    items.push(item("Retry", "", Action::Retry { chat: None, message }));
                    items.push(item("Edit", "", Action::Edit { chat: None, message }));
                }
                items.push(item("Search in chat", "Ctrl+F", Action::Search { query: None }));
            }
            MenuFor::Tab(id) => {
                let Some(chat) = self.chat(id) else { return None };
                let chat_id = Some(id);
                items.push(item("Rename", "Ctrl+R", Action::StartRename { chat: chat_id }));
                items.push(item("Fork", "", Action::Fork { chat: chat_id }));
                let pin = Action::Pin { chat: chat_id, pinned: !chat.pinned };
                items.push(item(if chat.pinned { "Unpin" } else { "Pin" }, "", pin));
                items.push(item("Export as markdown…", "", Action::Export { chat: chat_id, path: None }));
                if !chat.pinned {
                    items.push(item("Close", "Ctrl+W", Action::Close { chat: chat_id }));
                }
                // Only offered when there is something there to close.
                let order = self.tab_order();
                let at = order.iter().position(|&c| c == id).unwrap_or(0);
                let unpinned = |tabs: &[usize]| tabs.iter().any(|&t| self.chat(t).is_some_and(|c| !c.pinned));
                if unpinned(&order[at + 1..]) {
                    items.push(item("Close tabs to the right", "", Action::CloseTabs { chat: chat_id, side: Side::Right }));
                }
                if unpinned(&order[..at]) {
                    items.push(item("Close tabs to the left", "", Action::CloseTabs { chat: chat_id, side: Side::Left }));
                }
                items.push(item("Close all tabs", "", Action::CloseTabs { chat: chat_id, side: Side::All }));
            }
        }
        let close = |d: &mut Self, _: &gpui::MouseDownEvent, _: &mut Window, cx: &mut Context<Self>| {
            d.dispatch(Action::CloseMenus, cx);
        };
        Some(
            div()
                .absolute()
                .top_0()
                .left_0()
                .size_full()
                .occlude()
                .on_mouse_down(gpui::MouseButton::Left, cx.listener(close))
                .on_mouse_down(gpui::MouseButton::Right, cx.listener(close))
                .child(gpui::deferred(gpui::anchored().position(position).child(ui::context_menu(items))))
                .into_any_element(),
        )
    }
}
