//! The drawer's presentational components, its colours, and markdown and
//! code highlighting. They take plain values and callbacks and know nothing
//! about chats, the agent, the editor or i3; the drawer maps its state onto
//! them.

mod button;
mod composer;
pub mod highlight;
mod history;
mod list;
pub mod markdown;
mod menu;
mod message;
mod question;
mod resize_handle;
mod selectable;
mod slide;
mod tabs;
mod text_field;
pub mod theme;
mod tool;

pub use button::{chip, file_chip, icon_button, icon_chip, icon_toggle, menu_chip, meter, pill, segmented, thumbnail};
pub use composer::Composer;
pub use history::HistoryRow;
pub use list::{ScrollState, empty_state, scroll_list, scrollbar};
pub use markdown::markdown;
pub use menu::{context_menu, menu, toast};
pub use message::{OnPoint, PlanStatus, agent_text, audio_chip, copyable, error_text, plan, thinking, thought, user_bubble};
pub use question::{QuestionCard, QuestionField};
pub use resize_handle::{ResizeHandle, Resizing};
pub use selectable::{OnIndex, OnLink, SelectableText};
pub use slide::slide_in_from_right;
pub use tabs::{DraggedTab, Tab, TabStyle};
pub use text_field::{Caret, TextField};
pub use tool::{Change, ToolCard};

use std::rc::Rc;

use gpui::{App, Window};

/// What a component calls when clicked. Shared, so one handler can serve
/// two triggers (a tab's pin button and its right click).
pub type OnClick = Rc<dyn Fn(&mut Window, &mut App) + 'static>;
