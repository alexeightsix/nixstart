//! Presentational components. They take plain values and callbacks and know
//! nothing about chats, the editor or i3; drawer.rs maps app state onto them.

mod button;
mod composer;
mod message;
mod resize_handle;
mod slide;
mod tabs;

pub use button::{chip, icon_button};
pub use composer::{Caret, Composer};
pub use message::{agent_text, empty_state, message_list, tool_call, user_bubble};
pub use resize_handle::{ResizeHandle, Resizing};
pub use slide::slide_in_from_right;
pub use tabs::Tab;

use gpui::{App, ClickEvent, Window};

/// A click callback, as components store them.
pub type OnClick = Box<dyn Fn(&ClickEvent, &mut Window, &mut App) + 'static>;
