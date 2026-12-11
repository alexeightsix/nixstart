//! Presentational components. They take plain values and callbacks and know
//! nothing about chats, the editor or i3; drawer.rs maps app state onto them.

mod button;
mod composer;
mod history;
mod list;
mod markdown;
mod menu;
mod question;
mod message;
mod resize_handle;
mod selectable;
mod slide;
mod tabs;
mod text_field;
mod tool;

pub use button::{chip, file_chip, icon_button, icon_chip, meter, segmented, thumbnail};
pub use composer::Composer;
pub use history::HistoryRow;
pub use list::{empty_state, scroll_list, scrollbar};
pub use markdown::markdown;
pub use menu::{context_menu, menu};
pub use question::{QuestionCard, QuestionField};
pub use message::{OnPoint, agent_text, audio_chip, copyable, error_text, plan, thinking, thought, user_bubble};
pub use resize_handle::{ResizeHandle, Resizing};
pub use selectable::{OnIndex, SelectableText};
pub use slide::slide_in_from_right;
pub use tabs::{DraggedTab, OnDrop, Tab};
pub use text_field::{Caret, TextField};
pub use tool::{Change, ToolCard};

use std::rc::Rc;

use gpui::{App, Window};

/// What a component calls when clicked. Shared, so one handler can serve
/// two triggers (a tab's pin button and its right click).
pub type OnClick = Rc<dyn Fn(&mut Window, &mut App) + 'static>;
