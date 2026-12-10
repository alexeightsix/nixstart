//! Presentational components. They take plain values and callbacks and know
//! nothing about chats, the editor or i3; drawer.rs maps app state onto them.

mod button;
mod composer;
mod history;
mod list;
mod message;
mod resize_handle;
mod slide;
mod tabs;
mod text_field;

pub use button::{chip, icon_button};
pub use composer::Composer;
pub use history::HistoryRow;
pub use list::{empty_state, scroll_list};
pub use message::{agent_text, tool_call, user_bubble};
pub use resize_handle::{ResizeHandle, Resizing};
pub use slide::slide_in_from_right;
pub use tabs::Tab;
pub use text_field::{Caret, TextField};

use gpui::{App, ClickEvent, Window};

/// A click callback, as components store them.
pub type OnClick = Box<dyn Fn(&ClickEvent, &mut Window, &mut App) + 'static>;
