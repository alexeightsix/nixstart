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
            .map(|(i, (label, _))| (SharedString::from(label), i == picked, Self::on(cx, move |d, cx| d.complete(i, cx))))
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
                let (id, value) = (setting.id.clone(), value.clone());
                let current = value == setting.current;
                (SharedString::from(name.clone()), current, Self::on(cx, move |d, cx| d.set(id.clone(), value.clone(), cx)))
            })
            .collect();
        Some(ui::menu(setting.name.clone(), items).into_any_element())
    }

    /// A right-click menu, over a backdrop that closes it.
    pub(super) fn context_menu(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let (position, target) = self.context?;
        // Every item closes the menu, then does its thing.
        let item = |label: &str, hint: &'static str, f: Rc<dyn Fn(&mut Self, &mut Context<Self>)>| {
            let run = Self::on(cx, move |d, cx| {
                d.context = None;
                f(d, cx);
                cx.notify();
            });
            (SharedString::from(label.to_string()), hint, run)
        };
        let mut items: Vec<(SharedString, &'static str, ui::OnClick)> = Vec::new();
        match target {
            MenuFor::Message(index) => {
                if self.selected_text().is_some() {
                    items.push(item("Copy", "Ctrl+C", Rc::new(|d, cx| d.copy_selection(cx))));
                }
                items.push(item("Copy message", "", Rc::new(move |d, cx| d.copy_message(index, cx))));
                if matches!(self.active_chat().messages.get(index), Some(Message::User { .. })) {
                    items.push(item("Retry", "", Rc::new(move |d, cx| d.redo(index, false, cx))));
                    items.push(item("Edit", "", Rc::new(move |d, cx| d.redo(index, true, cx))));
                }
                items.push(item("Search in chat", "Ctrl+F", Rc::new(|d, cx| d.start_search(cx))));
            }
            MenuFor::Tab(id) => {
                let Some(chat) = self.chat(id) else { return None };
                items.push(item("Rename", "Ctrl+R", Rc::new(move |d, cx| d.start_rename(id, cx))));
                items.push(item("Fork", "", Rc::new(move |d, cx| d.fork(id, cx))));
                items.push(item(if chat.pinned { "Unpin" } else { "Pin" }, "", Rc::new(move |d, cx| d.toggle_pin(id, cx))));
                items.push(item("Export as markdown…", "", Rc::new(move |d, cx| d.export(id, cx))));
                if self.tab_order().len() > 1 && !chat.pinned {
                    items.push(item("Close", "Ctrl+W", Rc::new(move |d, cx| d.close(id, cx))));
                }
            }
        }
        let close = |d: &mut Self, _: &gpui::MouseDownEvent, _: &mut Window, cx: &mut Context<Self>| {
            d.context = None;
            cx.notify();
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
