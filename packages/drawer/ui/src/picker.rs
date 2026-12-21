//! A finder in the look of Neovim's telescope, in the drawer's own: a
//! results pane with a prompt line under (or over) it, a preview pane
//! beside (or above) them, each in a rounded box with its title in the top
//! border. The caller owns a [`PickerState`] (the items, the query, the
//! selection) and handles keys; [`Picker`] draws it, and everything about
//! it is an option with a default: the layout, titles, prompt, carets,
//! colours, the matcher, the row renderer and the previewer. The parts
//! (`titled_box`, `result_row`, `prompt_line`, `floating`) are separate, for
//! pickers laid out otherwise.

use std::{cell::Cell, rc::Rc};

use gpui::{
    AnyElement, App, Div, HighlightStyle, Pixels, Rems, Rgba, ScrollHandle, ScrollStrategy, SharedString, StyledText,
    UniformListScrollHandle, Window, div, prelude::*, px, relative, rems, rgb, uniform_list,
};

use crate::{
    Caret, OnIndex, TextField,
    fuzzy::{Match, Matcher, fuzzy_match, match_ranges, rank_with},
    preview::Preview,
    theme::*,
};

/// A thing to pick: `text` is what the query is matched against, the rest
/// only how its row looks.
#[derive(Clone, Debug, Default)]
pub struct PickerItem {
    /// The caller's key for it (a chat's id, a path).
    pub id: SharedString,
    /// What is matched.
    pub text: SharedString,
    /// What the row shows, when not `text`; matches are highlighted in it
    /// where it contains `text`.
    pub display: Option<SharedString>,
    /// A glyph (Nerd Font) and its colour.
    pub icon: Option<(SharedString, u32)>,
    /// Quiet text at the right, such as an age.
    pub detail: Option<SharedString>,
    /// More right-aligned cells, each [`PickerStyle::column_width`] wide.
    pub columns: Vec<SharedString>,
}

impl PickerItem {
    pub fn new(id: impl Into<SharedString>, text: impl Into<SharedString>) -> Self {
        Self { id: id.into(), text: text.into(), ..Default::default() }
    }
    pub fn display(mut self, display: impl Into<SharedString>) -> Self {
        self.display = Some(display.into());
        self
    }
    pub fn icon(mut self, glyph: impl Into<SharedString>, color: u32) -> Self {
        self.icon = Some((glyph.into(), color));
        self
    }
    pub fn detail(mut self, detail: impl Into<SharedString>) -> Self {
        self.detail = Some(detail.into());
        self
    }
    pub fn column(mut self, cell: impl Into<SharedString>) -> Self {
        self.columns.push(cell.into());
        self
    }
}

/// The index `by` steps from `selected` in a list of `len`: past either
/// end it wraps round when `wrap`, else stops there.
pub fn step_selection(selected: usize, by: isize, len: usize, wrap: bool) -> usize {
    if len == 0 {
        return 0;
    }
    let to = selected as isize + by;
    if wrap { to.rem_euclid(len as isize) as usize } else { to.clamp(0, len as isize - 1) as usize }
}

/// The index `pages` pages of `page` rows from `selected`, stopping at the ends.
pub fn page_selection(selected: usize, pages: isize, page: usize, len: usize) -> usize {
    step_selection(selected, pages * page.max(1) as isize, len, false)
}

/// A picker's data: its items, the query, what matches it (best first) and
/// which match is selected. The caller keeps it in its view, changes it
/// from its keys, and draws it with [`Picker::new`]. Works without a
/// window: everything but `page` (which reads the drawn list's height).
pub struct PickerState {
    items: Rc<Vec<PickerItem>>,
    query: String,
    cursor: usize,
    results: Rc<Vec<Match>>,
    selected: usize,
    matcher: Matcher,
    /// Moving past either end of the results comes back at the other.
    pub wrap: bool,
    list: UniformListScrollHandle,
    preview: ScrollHandle,
    /// The selection moved since the last draw: the preview scrolls anew.
    moved: Rc<Cell<bool>>,
}

impl PickerState {
    /// All `items`, in their order, the first selected; fuzzy matching.
    pub fn new(items: Vec<PickerItem>) -> Self {
        let mut state = Self {
            items: Rc::new(items),
            query: String::new(),
            cursor: 0,
            results: Rc::default(),
            selected: 0,
            matcher: Rc::new(fuzzy_match),
            wrap: true,
            list: UniformListScrollHandle::new(),
            preview: ScrollHandle::new(),
            moved: Rc::new(Cell::new(true)),
        };
        state.refilter();
        state
    }

    /// Matches and ranks with `matcher` instead (such as
    /// [`crate::fuzzy::substring_match`], or one that weighs recency in).
    pub fn matcher(mut self, matcher: Matcher) -> Self {
        self.matcher = matcher;
        self.refilter();
        self
    }

    fn refilter(&mut self) {
        let texts: Vec<&str> = self.items.iter().map(|i| i.text.as_ref()).collect();
        self.results = Rc::new(rank_with(&self.query, &texts, &*self.matcher));
    }

    /// New items (the list changed underneath); the selected one stays
    /// selected if it is still there.
    pub fn set_items(&mut self, items: Vec<PickerItem>) {
        let id = self.selected().map(|i| i.id.clone());
        self.items = Rc::new(items);
        self.refilter();
        let at = id.and_then(|id| self.results.iter().position(|m| self.items[m.index].id == id));
        self.select(at.unwrap_or(0));
    }

    /// What is typed: ranks again and selects the best match. The text
    /// caret goes to the end.
    pub fn set_query(&mut self, query: impl Into<String>) {
        self.query = query.into();
        self.cursor = self.query.len();
        self.refilter();
        self.select(0);
    }

    /// Where the text caret is, a byte offset into the query.
    pub fn set_cursor(&mut self, at: usize) {
        self.cursor = at.min(self.query.len());
    }

    pub fn query(&self) -> &str {
        &self.query
    }
    pub fn cursor(&self) -> usize {
        self.cursor
    }
    pub fn items(&self) -> &[PickerItem] {
        &self.items
    }
    /// The matches, best first; each names its item by index.
    pub fn results(&self) -> &[Match] {
        &self.results
    }
    /// Which result is selected (an index into `results`).
    pub fn selected_index(&self) -> usize {
        self.selected
    }
    /// The selected item, none when nothing matches.
    pub fn selected(&self) -> Option<&PickerItem> {
        self.results.get(self.selected).map(|m| &self.items[m.index])
    }

    /// Selects result `index` (kept in range) and scrolls to it.
    pub fn select(&mut self, index: usize) {
        let index = index.min(self.results.len().saturating_sub(1));
        if index != self.selected || self.results.is_empty() {
            self.moved.set(true);
        }
        self.selected = index;
        self.list.scroll_to_item(index, ScrollStrategy::Top);
    }

    /// Moves the selection `by` rows (negative is up), wrapping if `wrap`.
    pub fn move_by(&mut self, by: isize) {
        self.select(step_selection(self.selected, by, self.results.len(), self.wrap));
    }

    /// Moves the selection `pages` pages of what the list shows.
    pub fn page(&mut self, pages: isize) {
        self.select(page_selection(self.selected, pages, self.visible_rows(), self.results.len()));
    }

    /// How many rows the drawn list shows (10 before it is drawn).
    pub fn visible_rows(&self) -> usize {
        let state = self.list.0.borrow();
        let height = f32::from(state.base_handle.bounds().size.height);
        match state.last_item_size.map(|s| f32::from(s.item.height)) {
            Some(row) if row > 0. && height > 0. => (height / row).floor().max(1.) as usize,
            _ => 10,
        }
    }
}

/// How the panes are laid out.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum PickerLayout {
    /// Results and prompt on the left, the preview on the right.
    Horizontal,
    /// The preview on top, results and prompt under it.
    Vertical,
    /// Horizontal when the window is at least this wide, else vertical.
    Flex(Pixels),
}

/// Where the prompt line goes, relative to the results.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum PromptPosition {
    Top,
    Bottom,
}

/// The picker's look: colours (Rosé Pine by default) and the rows' parts.
#[derive(Clone)]
pub struct PickerStyle {
    /// The boxes' borders, and their titles' colour.
    pub border: Rgba,
    pub title: u32,
    /// Behind each title, to cut it into the border: the panel's colour.
    pub title_bg: Rgba,
    pub text: u32,
    /// Details, columns, the counter, the placeholder.
    pub muted: u32,
    pub selected_bg: Rgba,
    pub selected_text: u32,
    /// The selection caret's colour, and the text caret's.
    pub caret: u32,
    pub prefix: u32,
    /// How matched characters are drawn.
    pub matched: HighlightStyle,
    /// Before the selected row; others get the same width blank.
    pub selection_caret: SharedString,
    pub show_icon: bool,
    pub show_detail: bool,
    pub show_columns: bool,
    pub column_width: Rems,
    /// Each row's height (rows are all the same height).
    pub row_height: Rems,
}

impl Default for PickerStyle {
    fn default() -> Self {
        Self {
            border: white(0x1c),
            title: SUBTLE,
            title_bg: glass(),
            text: TEXT,
            muted: MUTED,
            selected_bg: iris(0x26),
            selected_text: TEXT,
            caret: IRIS,
            prefix: IRIS,
            matched: HighlightStyle {
                color: Some(rgb(GOLD).into()),
                font_weight: Some(gpui::FontWeight::SEMIBOLD),
                ..Default::default()
            },
            selection_caret: "".into(),
            show_icon: true,
            show_detail: true,
            show_columns: true,
            column_width: rems(6.),
            row_height: rems(1.75),
        }
    }
}

/// A result as a row renderer gets it.
pub struct Row<'a> {
    pub item: &'a PickerItem,
    /// Matched chars of `item.text`.
    pub positions: &'a [usize],
    /// Its place in the results.
    pub index: usize,
    pub selected: bool,
}

/// Draws a result row in place of [`result_row`]; it can call that and wrap it.
pub type RowRenderer = Rc<dyn Fn(&Row<'_>, &PickerStyle) -> AnyElement>;

/// What the preview shows for the selected item.
pub type Previewer = Rc<dyn Fn(&PickerItem, &mut Window, &mut App) -> Preview>;

/// A rounded box with `title` set into its top border. Give the space above
/// it room for the title's half height (gap or padding of 0.6rem).
pub fn titled_box(title: Option<SharedString>, style: &PickerStyle, body: impl IntoElement) -> Div {
    div()
        .relative()
        .flex()
        .flex_col()
        .min_w_0()
        .min_h_0()
        .px_1()
        .pt_1p5()
        .pb_1()
        .rounded_lg()
        .border_1()
        .border_color(style.border)
        .child(body)
        .when_some(title, |d, title| {
            d.child(
                div()
                    .absolute()
                    .top(rems(-0.55))
                    .left(rems(0.75))
                    .px_1()
                    .bg(style.title_bg)
                    .text_xs()
                    .line_height(rems(1.))
                    .text_color(rgb(style.title))
                    .child(title),
            )
        })
}

/// The row of a result: the selection caret, its icon, its text with the
/// matched characters drawn as `style.matched`, its detail and columns.
pub fn result_row(row: &Row<'_>, style: &PickerStyle) -> AnyElement {
    let item = row.item;
    let shown = item.display.clone().unwrap_or_else(|| item.text.clone());
    let offset = if item.display.is_some() { shown.find(item.text.as_ref()) } else { Some(0) };
    let highlights: Vec<_> = offset
        .map(|at| match_ranges(&item.text, row.positions).into_iter().map(|r| (r.start + at..r.end + at, style.matched)).collect())
        .unwrap_or_default();
    let caret = if row.selected { style.selection_caret.clone() } else { SharedString::default() };
    div()
        .h(style.row_height)
        .flex()
        .items_center()
        .gap_2()
        .px_1()
        .rounded_md()
        .when(row.selected, |d| d.bg(style.selected_bg))
        .child(div().flex_none().w(rems(0.8)).font_family(MONO).text_color(rgb(style.caret)).child(caret))
        .when_some(item.icon.clone().filter(|_| style.show_icon), |d, (glyph, color)| {
            d.child(div().flex_none().w(rems(1.)).font_family(MONO).text_color(rgb(color)).child(glyph))
        })
        .child(
            div()
                .flex_1()
                .min_w_0()
                .truncate()
                .text_color(rgb(if row.selected { style.selected_text } else { style.text }))
                .child(StyledText::new(shown).with_highlights(highlights)),
        )
        .when_some(item.detail.clone().filter(|_| style.show_detail), |d, detail| {
            d.child(div().flex_none().text_xs().text_color(rgb(style.muted)).child(detail))
        })
        .when(style.show_columns, |d| {
            d.children(item.columns.iter().map(|cell| {
                div()
                    .flex_none()
                    .w(style.column_width)
                    .flex()
                    .justify_end()
                    .truncate()
                    .text_xs()
                    .text_color(rgb(style.muted))
                    .child(cell.clone())
            }))
        })
        .into_any_element()
}

/// The prompt line: a prefix, the text being typed, and "matches / total"
/// at the right when `counter` is given.
pub fn prompt_line(prefix: SharedString, field: TextField, counter: Option<(usize, usize)>, style: &PickerStyle) -> impl IntoElement {
    div()
        .h(style.row_height)
        .flex()
        .items_center()
        .gap_1()
        .px_1()
        .font_family(MONO)
        .child(div().flex_none().text_color(rgb(style.prefix)).child(prefix))
        .child(div().flex_1().min_w_0().overflow_hidden().whitespace_nowrap().child(field))
        .when_some(counter, |d, (matches, total)| {
            d.child(div().flex_none().text_xs().text_color(rgb(style.muted)).child(format!("{matches} / {total}")))
        })
}

/// `picker` centred over its parent, `width` and `height` of it (0 to 1),
/// on a glass panel: telescope's floating window.
pub fn floating(picker: impl IntoElement, width: f32, height: f32) -> Div {
    div().absolute().inset_0().flex().items_center().justify_center().child(
        div()
            .w(relative(width))
            .h(relative(height))
            .p_2()
            .pt_3()
            .rounded_xl()
            .border_1()
            .border_color(hairline())
            .bg(glass())
            .shadow_lg()
            .child(picker),
    )
}

/// A picker drawn from a [`PickerState`], with every option at its default
/// until set. Fills its parent; put it in [`floating`] for a centred window.
#[derive(IntoElement)]
pub struct Picker {
    items: Rc<Vec<PickerItem>>,
    results: Rc<Vec<Match>>,
    selected: usize,
    query: String,
    cursor: usize,
    list: UniformListScrollHandle,
    preview_scroll: ScrollHandle,
    moved: Rc<Cell<bool>>,
    total: usize,
    title: Option<SharedString>,
    results_title: Option<SharedString>,
    preview_title: Option<SharedString>,
    layout: PickerLayout,
    prompt_position: PromptPosition,
    preview_ratio: f32,
    show_preview: bool,
    prefix: SharedString,
    placeholder: SharedString,
    caret: Caret,
    counter: bool,
    empty: SharedString,
    style: PickerStyle,
    row: Option<RowRenderer>,
    previewer: Option<Previewer>,
    on_click: Option<OnIndex>,
    on_confirm: Option<OnIndex>,
}

impl Picker {
    pub fn new(state: &PickerState) -> Self {
        Self {
            items: state.items.clone(),
            results: state.results.clone(),
            selected: state.selected,
            query: state.query.clone(),
            cursor: state.cursor,
            list: state.list.clone(),
            preview_scroll: state.preview.clone(),
            moved: state.moved.clone(),
            total: state.items.len(),
            title: Some("Find".into()),
            results_title: Some("Results".into()),
            preview_title: Some("Preview".into()),
            layout: PickerLayout::Flex(px(800.)),
            prompt_position: PromptPosition::Bottom,
            preview_ratio: 0.55,
            show_preview: true,
            prefix: "> ".into(),
            placeholder: SharedString::default(),
            caret: Caret::Bar,
            counter: true,
            empty: "No matches".into(),
            style: PickerStyle::default(),
            row: None,
            previewer: None,
            on_click: None,
            on_confirm: None,
        }
    }

    /// The prompt box's title, such as "Find chats"; `None` for none.
    pub fn title(mut self, title: Option<SharedString>) -> Self {
        self.title = title;
        self
    }
    pub fn results_title(mut self, title: Option<SharedString>) -> Self {
        self.results_title = title;
        self
    }
    /// The preview's title when the preview gives none of its own.
    pub fn preview_title(mut self, title: Option<SharedString>) -> Self {
        self.preview_title = title;
        self
    }
    pub fn layout(mut self, layout: PickerLayout) -> Self {
        self.layout = layout;
        self
    }
    pub fn prompt_position(mut self, position: PromptPosition) -> Self {
        self.prompt_position = position;
        self
    }
    /// The preview's share of the width (horizontal) or height (vertical), 0.1 to 0.9.
    pub fn preview_ratio(mut self, ratio: f32) -> Self {
        self.preview_ratio = ratio.clamp(0.1, 0.9);
        self
    }
    /// Shows the preview pane (when there is a previewer), or not.
    pub fn preview(mut self, on: bool) -> Self {
        self.show_preview = on;
        self
    }
    pub fn previewer(mut self, previewer: Previewer) -> Self {
        self.previewer = Some(previewer);
        self
    }
    /// Draws each result with `row` instead of [`result_row`].
    pub fn row(mut self, row: RowRenderer) -> Self {
        self.row = Some(row);
        self
    }
    pub fn prefix(mut self, prefix: impl Into<SharedString>) -> Self {
        self.prefix = prefix.into();
        self
    }
    /// Shown in the empty prompt (with the bar caret).
    pub fn placeholder(mut self, text: impl Into<SharedString>) -> Self {
        self.placeholder = text.into();
        self
    }
    /// The text caret: a bar, or a block as in vim's normal mode.
    pub fn caret(mut self, caret: Caret) -> Self {
        self.caret = caret;
        self
    }
    /// Shows "matches / total" at the end of the prompt line.
    pub fn counter(mut self, on: bool) -> Self {
        self.counter = on;
        self
    }
    /// What the results say when nothing matches.
    pub fn empty_text(mut self, text: impl Into<SharedString>) -> Self {
        self.empty = text.into();
        self
    }
    pub fn style(mut self, style: PickerStyle) -> Self {
        self.style = style;
        self
    }
    /// A click on result N (to select it).
    pub fn on_click(mut self, handler: OnIndex) -> Self {
        self.on_click = Some(handler);
        self
    }
    /// A double click on result N (to open it).
    pub fn on_confirm(mut self, handler: OnIndex) -> Self {
        self.on_confirm = Some(handler);
        self
    }

    fn results_list(&self) -> AnyElement {
        if self.results.is_empty() {
            return crate::empty_state(self.empty.clone()).into_any_element();
        }
        let (items, results, selected) = (self.items.clone(), self.results.clone(), self.selected);
        let (style, renderer) = (self.style.clone(), self.row.clone());
        let (on_click, on_confirm) = (self.on_click.clone(), self.on_confirm.clone());
        uniform_list("picker-results", results.len(), move |range, _, _| {
            range
                .map(|index| {
                    let m = &results[index];
                    let row = Row { item: &items[m.index], positions: &m.positions, index, selected: index == selected };
                    let element = match &renderer {
                        Some(render) => render(&row, &style),
                        None => result_row(&row, &style),
                    };
                    let (click, confirm) = (on_click.clone(), on_confirm.clone());
                    div().id(("picker-row", index)).cursor_pointer().child(element).on_click(move |e, window, cx| {
                        let handler = if e.click_count() >= 2 { &confirm } else { &click };
                        if let Some(handler) = handler {
                            handler(index, window, cx);
                        }
                    })
                })
                .collect::<Vec<_>>()
        })
        .track_scroll(self.list.clone())
        .flex_1()
        .into_any_element()
    }
}

impl RenderOnce for Picker {
    fn render(self, window: &mut Window, cx: &mut App) -> impl IntoElement {
        let horizontal = match self.layout {
            PickerLayout::Horizontal => true,
            PickerLayout::Vertical => false,
            PickerLayout::Flex(width) => window.viewport_size().width >= width,
        };
        let preview = match (&self.previewer, self.results.get(self.selected)) {
            (Some(previewer), Some(m)) if self.show_preview => Some(previewer(&self.items[m.index], window, cx)),
            (Some(_), None) if self.show_preview => Some(Preview::empty("")),
            _ => None,
        };
        let jump = self.moved.replace(false);
        let style = &self.style;
        let field = TextField::new(self.query.clone(), self.cursor, self.caret).color(style.caret).placeholder(self.placeholder.clone());
        let counter = self.counter.then_some((self.results.len(), self.total));
        let prompt = titled_box(self.title.clone(), style, prompt_line(self.prefix.clone(), field, counter, style)).flex_none();
        let results = titled_box(self.results_title.clone(), style, self.results_list()).flex_1();
        let left = div().flex().flex_col().flex_1().min_w_0().min_h_0().gap_3();
        let left = match self.prompt_position {
            PromptPosition::Top => left.child(prompt).child(results),
            PromptPosition::Bottom => left.child(results).child(prompt),
        };
        let root = div().size_full().flex().gap_3().font_family(FONT).text_sm().text_color(rgb(style.text));
        let Some(preview) = preview else { return root.child(left) };
        let title = preview.title_ref().cloned().or(self.preview_title.clone());
        let pane = titled_box(title, style, preview.pane("picker-preview", &self.preview_scroll, jump)).flex_none();
        if horizontal {
            root.flex_row().child(left).child(pane.w(relative(self.preview_ratio)))
        } else {
            root.flex_col().child(pane.h(relative(self.preview_ratio))).child(left)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steps_wrap_or_stop() {
        assert_eq!(step_selection(0, -1, 5, true), 4);
        assert_eq!(step_selection(4, 1, 5, true), 0);
        assert_eq!(step_selection(0, -1, 5, false), 0);
        assert_eq!(step_selection(4, 1, 5, false), 4);
        assert_eq!(step_selection(2, 1, 5, false), 3);
        assert_eq!(step_selection(3, 1, 0, true), 0);
    }

    #[test]
    fn pages_stop_at_the_ends() {
        assert_eq!(page_selection(0, 1, 10, 25), 10);
        assert_eq!(page_selection(20, 1, 10, 25), 24);
        assert_eq!(page_selection(5, -1, 10, 25), 0);
        assert_eq!(page_selection(5, 1, 0, 25), 6);
    }

    fn state() -> PickerState {
        let items = ["alpha", "beta", "gamma", "delta"].map(|t| PickerItem::new(t, t)).to_vec();
        PickerState::new(items)
    }

    #[test]
    fn query_ranks_and_selects_the_best() {
        let mut s = state();
        assert_eq!(s.results().len(), 4);
        s.set_query("ta");
        let ids: Vec<_> = s.results().iter().map(|m| s.items()[m.index].id.to_string()).collect();
        assert_eq!(ids, ["beta", "delta"]);
        assert_eq!(s.selected().unwrap().id, "beta");
        s.move_by(1);
        assert_eq!(s.selected().unwrap().id, "delta");
        s.move_by(1);
        assert_eq!(s.selected().unwrap().id, "beta");
        s.set_query("zz");
        assert!(s.selected().is_none());
    }

    #[test]
    fn new_items_keep_the_selection() {
        let mut s = state();
        s.select(2);
        s.set_items(["gamma", "x"].map(|t| PickerItem::new(t, t)).to_vec());
        assert_eq!(s.selected().unwrap().id, "gamma");
    }
}
