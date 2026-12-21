//! The presentational components of the drawer and the control panel, their
//! colours, and (the `markdown` feature) markdown and code highlighting.
//! They take plain values and callbacks and know nothing about chats, the
//! agent or audio; each app maps its state onto them. A piece of UI that
//! both apps draw belongs here, not in either app. The one exception that
//! talks to the desktop is `edge`, which asks i3 where a drawer goes.

mod button;
mod composer;
pub mod edge;
mod form;
pub mod fuzzy;
#[cfg(feature = "markdown")]
pub mod highlight;
mod history;
mod list;
#[cfg(feature = "markdown")]
pub mod markdown;
mod menu;
mod message;
mod picker;
mod preview;
mod question;
mod resize_handle;
mod selectable;
mod slide;
mod tabs;
mod text_field;
pub mod theme;
mod tool;

pub use button::{Tip, chip, chip_glyph, file_chip, icon_button, icon_chip, icon_toggle, menu_chip, meter, pill, segmented, thumbnail};
pub use composer::Composer;
pub use history::HistoryRow;
pub use list::{ScrollState, empty_state, scroll_list, scrollbar};
pub use form::{Tooltip, badge, button, card, heading, icon, row, setting_row, sub_row, switch};
#[cfg(feature = "markdown")]
pub use markdown::markdown;
pub use menu::{MenuItem, context_menu, menu, toast};
pub use message::{ItemStatus, ListItem, OnPoint, agent_text, audio_chip, copyable, error_text, list_header, list_items, thinking, thought, user_bubble};
pub use picker::{Picker, PickerItem, PickerLayout, PickerState, PickerStyle, Previewer, PromptPosition, Row, RowRenderer, floating, page_selection, prompt_line, result_row, step_selection, titled_box};
pub use preview::{DiffLine, Preview, Speaker};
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
