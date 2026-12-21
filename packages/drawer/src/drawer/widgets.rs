//! The sidebar beside a conversation: the plan (the chat's todo list) and
//! the lists agents add (widget.rs), each drawn by the same parts; running
//! the commands that keep some of them live, and what a click on an item does.

use std::time::{Duration, Instant};

use gpui::{AnyElement, Context, SharedString, div, prelude::*, px};

use super::*;
use crate::{
    agent::PlanEntry,
    instance,
    widget::{self, Widget},
};

/// What is dragged while the sidebar's edge is held: its chat.
#[derive(Clone, Copy)]
struct TodoEdge(usize);

/// How often the screen is drawn again for its "5m ago"s alone.
const AGES: Duration = Duration::from_secs(30);

/// The most of the screen's height one of several lists takes before it scrolls.
const LIST_SHARE: f32 = 0.35;

impl Drawer {
    /// `main` (the conversation, with its prompt or draft under it) with chat
    /// `id`'s sidebar beside it, on the left or right, the whole height.
    pub(super) fn with_sidebar(&self, id: usize, main: AnyElement, cx: &mut Context<Self>) -> AnyElement {
        let row = div().flex_1().min_h_0().min_w_0().flex();
        match self.sidebar(id, cx) {
            Some(side) if self.todo_left => row.child(side).child(main),
            Some(side) => row.child(main).child(side),
            None => row.child(main),
        }
        .into_any_element()
    }

    /// The widgets beside chat `id`, each with the chat it is of: its own,
    /// and on the focused pane those of the tab's chats that have no pane.
    fn widgets_beside(&self, id: usize) -> Vec<(&Chat, &Widget)> {
        let panes = self.panes();
        let mut owners = vec![id];
        if id == self.active {
            owners.extend(self.tab_chats(id).into_iter().filter(|c| !panes.contains(c)));
        }
        owners
            .into_iter()
            .filter_map(|id| self.chat(id))
            .flat_map(|c| c.widgets.iter().filter(|w| w.id != widget::PLAN && w.id != widget::RELATED).map(move |w| (c, w)))
            .collect()
    }

    /// The lists beside chat `id`: the plan while any of it is left to do, and
    /// the widgets; whole, or collapsed to a strip that shows how far along
    /// the plan is. Darker than the agent's bubbles, so it reads apart from them.
    fn sidebar(&self, id: usize, cx: &mut Context<Self>) -> Option<AnyElement> {
        let editing = self.todo_edit.as_ref().filter(|(chat, _)| *chat == id).map(|(_, prompt)| prompt);
        let chat = self.chat(id)?;
        let entries = chat.todo().unwrap_or_default();
        let count = |status: &str| entries.iter().filter(|e| e.status == status).count();
        let done = count("completed");
        let plan = done < entries.len() || editing.is_some();
        let widgets = self.widgets_beside(id);
        let related = self.related(id);
        if !plan && widgets.is_empty() && related.is_none() {
            return None;
        }
        let (left, collapsed) = (self.todo_left, self.todo_collapsed);
        let set = |collapsed: Option<bool>, left: Option<bool>| Self::act(cx, Action::TodoSidebar { collapsed, left, width: None });
        let side = div()
            .id(("todo", id))
            .flex_none()
            .h_full()
            .flex()
            .flex_col()
            .bg(rgb(BASE))
            .when(left, |d| d.border_r_1())
            .when(!left, |d| d.border_l_1())
            // A quiet edge ("make its border lighter"); the darker fill sets it apart.
            .border_color(white(0x12));
        let toggle = set(Some(!collapsed), None);
        if collapsed && editing.is_none() {
            // The lists in the order the whole sidebar shows them, so a click scrolls to the same one.
            let plan_meta = chat.widget(widget::PLAN);
            let mut lists: Vec<(i32, usize, String, String, &[PlanEntry], bool)> = Vec::new();
            if plan {
                let title = plan_meta.map(|w| w.title.clone()).filter(|t| !t.is_empty()).unwrap_or_else(|| "Plan".into());
                lists.push((plan_meta.map_or(0, |w| w.order), id, widget::PLAN.into(), title, entries, plan_meta.is_some_and(|w| w.collapsed)));
            }
            lists.extend(widgets.iter().map(|(owner, own)| {
                let w = self.shown(own);
                let title = if w.title.is_empty() { w.id.clone() } else { w.title.clone() };
                (own.order, owner.id, w.id.clone(), title, &w.items[..], own.collapsed)
            }));
            lists.sort_by_key(|l| l.0);
            let small = gpui::rems(0.6875);
            // A list's preview: its mark (the plan's check, a widget's initial) tinted by how it
            // goes, its count, a bar of the share done, and what failed; the steps in its tooltip.
            let cells = lists.into_iter().enumerate().map(|(i, (_, owner, name, title, items, folded))| {
                let p = widget::preview(&title, items);
                let tone = if p.failed > 0 {
                    LOVE
                } else if p.doing > 0 {
                    GOLD
                } else if p.done == Some(1.) {
                    FOAM
                } else {
                    SUBTLE
                };
                let mark = if name == widget::PLAN { "󰗠".to_string() } else { title.chars().next().unwrap_or('?').to_uppercase().collect() };
                let open = Self::on(cx, move |d, cx| {
                    d.dispatch(Action::TodoSidebar { collapsed: Some(false), left: None, width: None }, cx);
                    if folded {
                        d.dispatch(Action::widget(owner, &name, |w| w.collapsed = Some(false)), cx);
                    }
                    d.list_scroll(&format!("side-{id}")).scroll_to_top_of_item(i);
                });
                let tip = p.tip.clone();
                div()
                    .id(("todo-strip", i))
                    .w_full()
                    .flex_none()
                    .py_1p5()
                    .flex()
                    .flex_col()
                    .items_center()
                    .gap_1()
                    .rounded_lg()
                    .hover(|s| s.bg(white(0x0c)))
                    .tooltip(move |_, cx| cx.new(|_| ui::Tooltip(tip.clone().into())).into())
                    .on_click(move |_, window, cx| {
                        cx.stop_propagation();
                        open(window, cx)
                    })
                    .child(
                        div()
                            .size(gpui::rems(1.5))
                            .rounded_md()
                            .flex()
                            .items_center()
                            .justify_center()
                            .font_family(MONO)
                            .text_xs()
                            .bg(gpui::rgba(tone << 8 | 0x26))
                            .text_color(rgb(tone))
                            .child(mark),
                    )
                    .child(div().text_size(small).text_color(rgb(SUBTLE)).child(p.count))
                    .children(p.done.map(|share| {
                        div()
                            .w(gpui::rems(1.5))
                            .h(px(3.))
                            .rounded_full()
                            .bg(white(0x14))
                            .child(div().h_full().w(gpui::relative(share)).rounded_full().bg(rgb(tone)))
                    }))
                    .when(p.failed > 0, |d| {
                        d.child(div().flex().items_center().text_size(small).text_color(rgb(LOVE)).child(ui::chip_glyph("󰅙")).child(p.failed.to_string()))
                    })
            });
            return Some(
                // In rems, so the numbers fit at every text size.
                // Too many lists for the window's height scroll, rather than spill past it.
                side.w(gpui::rems(2.75))
                    .overflow_y_scroll()
                    .px_1()
                    .py_2()
                    .items_center()
                    .gap_2()
                    .cursor_pointer()
                    .on_click(move |_, window, cx| toggle(window, cx))
                    .child(ui::icon_button(("todo-open", id), if left { "󰁔" } else { "󰁍" }).tip("Expand the sidebar"))
                    .child(div().flex_none().w(gpui::rems(1.25)).h(px(1.)).bg(white(0x14)))
                    .children(cells)
                    .into_any_element(),
            );
        }
        let swap = set(None, Some(!left));
        let edit = Self::act(cx, Action::StartTodoEdit { chat: Some(id) });
        let header = div()
            .flex_none()
            .flex()
            .justify_between()
            .px_2()
            .pt_2()
            .child(ui::icon_button(("todo-collapse", id), if left { "󰁍" } else { "󰁔" }).tip("Collapse the sidebar").on_click(move |_, window, cx| toggle(window, cx)))
            .child(
                div()
                    .flex()
                    .child(ui::icon_button(("todo-edit", id), "󰏫").tip("Edit the todo list").on_click(move |_, window, cx| edit(window, cx)))
                    .child(ui::icon_button(("todo-side", id), "󰯍").tip(if left { "Move to the right" } else { "Move to the left" }).on_click(move |_, window, cx| swap(window, cx))),
            );
        let body = match editing {
            // The list as checkbox lines, in Neovim.
            Some(prompt) => vec![
                div()
                    .p_2()
                    .rounded_lg()
                    .border_1()
                    .border_color(gpui::rgba(mode_color(&prompt.mode) << 8 | 0x99))
                    .font_family(MONO)
                    .text_sm()
                    .child(text_field(prompt).placeholder("- [ ] a step"))
                    .into_any_element(),
                div().text_xs().text_color(rgb(MUTED)).child("[ ] to do · [~] doing · [x] done. Ctrl+Enter saves and tells Claude what changed; Esc in normal mode cancels.").into_any_element(),
            ],
            None => {
                // Smallest order first; of two the same, the plan, then as they were added.
                let mut lists: Vec<(i32, AnyElement)> = Vec::new();
                if plan {
                    lists.push((chat.widget(widget::PLAN).map_or(0, |w| w.order), self.plan_list(chat, entries, cx)));
                }
                lists.extend(widgets.into_iter().map(|(owner, w)| (w.order, self.widget_list(id, owner, w, cx))));
                lists.extend(related.as_ref().map(|w| (w.order, self.widget_list(id, chat, w, cx))));
                lists.sort_by_key(|(order, _)| *order);
                lists.into_iter().map(|(_, list)| list).collect()
            }
        };
        let scroll = self.list_scroll(&format!("side-{id}"));
        // Its own scroll, under the header ("make it scrollable if there are too many").
        let list = side
            .w(px(self.todo_width))
            .child(header)
            .child(
                div()
                    .relative()
                    .flex_1()
                    .min_h_0()
                    .flex()
                    .flex_col()
                    // The lists are its own children, so the strip's click can scroll to one of them.
                    .child(
                        div()
                            .id(("todo-list", id))
                            .size_full()
                            .overflow_y_scroll()
                            .track_scroll(&scroll)
                            .p_2()
                            .flex()
                            .flex_col()
                            .gap_2()
                            .children(body.into_iter().map(|e| div().flex_none().child(e))),
                    )
                    .children(ui::scrollbar(format!("bar-side-{id}"), &scroll, Self::on(cx, |_, cx| cx.notify()))),
            );
        // Its inner edge, dragged to make it wider or narrower.
        let edge = div()
            .id(("todo-edge", id))
            .flex_none()
            .w(px(4.))
            .h_full()
            .cursor(gpui::CursorStyle::ResizeLeftRight)
            .hover(|s| s.bg(iris(0x44)))
            .on_drag(TodoEdge(id), |_, _, _, cx| cx.new(|_| gpui::EmptyView));
        let (first, second) = if left { (list.into_any_element(), edge.into_any_element()) } else { (edge.into_any_element(), list.into_any_element()) };
        Some(
            div()
                .flex_none()
                .h_full()
                .flex()
                .on_drag_move(cx.listener(move |d, e: &gpui::DragMoveEvent<TodoEdge>, _, cx| {
                    if e.drag(cx).0 != id {
                        return;
                    }
                    let (x, b) = (e.event.position.x, e.bounds);
                    let width = f32::from(if left { x - b.left() } else { b.right() - x });
                    d.dispatch(Action::TodoSidebar { collapsed: None, left: None, width: Some(width) }, cx);
                }))
                .child(first)
                .child(second)
                .into_any_element(),
        )
    }

    /// The scroll of the list `key` names, kept from frame to frame.
    pub(super) fn list_scroll(&self, key: &str) -> gpui::ScrollHandle {
        self.list_scrolls.borrow_mut().entry(key.into()).or_default().clone()
    }

    /// The plan: chips to show only some statuses ("let me filter it by
    /// type"), the steps without the hidden ones ("let me hide items in it"),
    /// and a line to show those again.
    fn plan_list(&self, chat: &Chat, entries: &[PlanEntry], cx: &mut Context<Self>) -> AnyElement {
        let id = chat.id;
        // The same icons and colours as the steps' own (ui::list_items).
        let statuses = [("pending", "󰝦", IRIS, "To do"), ("in_progress", "󰪡", GOLD, "Doing"), ("completed", "󰗠", FOAM, "Done")];
        let shown = |status: &str| self.todo_filter.is_empty() || self.todo_filter.iter().any(|s| s == status);
        let chips = statuses.map(|(status, icon, color, label)| {
            let on = self.todo_filter.iter().any(|s| s == status);
            let n = entries.iter().filter(|e| e.status == status).count();
            ui::icon_chip(("todo-filter", status.len()), ui::chip_glyph(icon).text_color(rgb(color)), format!("{label} {n}"), on)
                .on_click(cx.listener(move |d, e: &gpui::ClickEvent, _, cx| {
                    let statuses = conversation::picked(&d.todo_filter, status, e.modifiers().shift);
                    d.dispatch(Action::TodoFilter { statuses }, cx);
                }))
        });
        let all = {
            let f = Self::act(cx, Action::TodoFilter { statuses: Vec::new() });
            ui::chip(("todo-filter", 0usize), "All", self.todo_filter.is_empty()).on_click(move |_, window, cx| f(window, cx))
        };
        let plan = chat.widget(widget::PLAN);
        let done = entries.iter().filter(|e| e.status == "completed").count();
        let list = List {
            owner: chat,
            beside: id,
            id: widget::PLAN,
            title: plan.map(|w| w.title.clone()).filter(|t| !t.is_empty()).unwrap_or_else(|| "Plan".into()),
            count: format!("{done} of {}", entries.len()),
            collapsed: plan.is_some_and(|w| w.collapsed),
            hidden: &chat.todo_hidden,
            pinned: plan.map_or(&[], |w| &w.pinned),
            alone: self.widgets_beside(id).is_empty(),
            error: None,
        };
        let chips = div().flex().flex_wrap().gap_1().child(all).children(chips).into_any_element();
        let menu = Self::on_value(&cx.weak_entity(), move |d, at, cx| {
            let Some(c) = d.chat_mut(id) else { return };
            c.widget_mut(widget::PLAN);
            let place = c.widgets.iter().position(|w| w.id == widget::PLAN).unwrap_or(0);
            d.context = Some((at, MenuFor::Widget(id, place)));
            cx.notify();
        });
        self.list(list, entries.iter().enumerate().filter(|(_, e)| shown(&e.status)).collect(), Some(chips), Some(menu), cx)
    }

    /// Widget `w` of chat `owner`, beside chat `beside`.
    fn widget_list(&self, beside: usize, owner: &Chat, own: &Widget, cx: &mut Context<Self>) -> AnyElement {
        // A shared one's items, with the chat's own fold.
        let w = self.shown(own);
        // What failed first: a folded list still says so.
        let failed = w.items.iter().filter(|e| e.status == "failed").count();
        let count = if failed > 0 { format!("{failed} failed of {}", w.items.len()) } else { w.items.len().to_string() };
        let mut title = if w.title.is_empty() { w.id.clone() } else { w.title.clone() };
        if owner.id != beside {
            title = format!("{title}  ·  {}", owner.title);
        }
        if own.shared {
            title = format!("󰌹 {title}");
        }
        let list = List {
            owner,
            beside,
            id: &w.id,
            title,
            count,
            collapsed: own.collapsed,
            hidden: &w.hidden,
            pinned: &w.pinned,
            alone: false,
            error: w.error.as_deref(),
        };
        let place = owner.widgets.iter().position(|o| o.id == w.id).unwrap_or(0);
        let owner = owner.id;
        let menu = Self::on_value(&cx.weak_entity(), move |d, at, cx| {
            d.context = Some((at, MenuFor::Widget(owner, place)));
            cx.notify();
        });
        self.list(list, w.items.iter().enumerate().collect(), None, Some(menu), cx)
    }

    /// A list: its title line, then, unless folded, `chips` and its items but
    /// the hidden ones.
    fn list(&self, list: List, mut items: Vec<(usize, &PlanEntry)>, chips: Option<AnyElement>, menu: Option<ui::OnPoint>, cx: &Context<Self>) -> AnyElement {
        let List { owner, beside, id, title, count, collapsed, hidden, pinned, alone, error } = list;
        items.sort_by_key(|(_, e)| !pinned.contains(&e.content));
        let (owner, name) = (owner.id, id.to_string());
        let place = self.chat(owner).and_then(|c| c.widgets.iter().position(|w| w.id == name));
        let fold = Self::act(cx, Action::widget(owner, &name, |w| w.collapsed = Some(!collapsed)));
        let hiding = |item: Option<String>, hidden: bool| {
            let widget = (name != widget::PLAN).then(|| name.clone());
            Self::act(cx, Action::HideTodo { chat: Some(owner), widget, item, hidden })
        };
        let mut out_of_sight = 0;
        let mut rows = Vec::new();
        for (i, e) in items {
            if hidden.contains(&e.content) {
                out_of_sight += 1;
                continue;
            }
            let is_plan = name == widget::PLAN;
            rows.push(ui::ListItem {
                content: e.content.clone().into(),
                note: e.note.clone().into(),
                status: match e.status.as_str() {
                    "completed" => ui::ItemStatus::Completed,
                    "in_progress" => ui::ItemStatus::InProgress,
                    "failed" => ui::ItemStatus::Failed,
                    "pending" => ui::ItemStatus::Pending,
                    _ => ui::ItemStatus::Plain,
                },
                struck: is_plan && e.status == "completed",
                ago: (e.updated > 0).then(|| age(std::time::UNIX_EPOCH + Duration::from_secs(e.updated)).into()),
                unpin: pinned.contains(&e.content).then(|| {
                    Self::act(cx, Action::PinItem { chat: Some(owner), id: name.clone(), item: e.content.clone(), pinned: false })
                }),
                on_click: e.click.as_ref().map(|click| {
                    let action = Action::ClickItem { chat: Some(owner), id: name.clone(), item: e.content.clone() };
                    (if widget::url(click) { "󰏌" } else { "󰐊" }, Self::act(cx, action))
                }),
                on_hide: Some(hiding(Some(e.content.clone()), true)),
                on_menu: Some(Self::on_value(&cx.weak_entity(), move |d, at, cx| {
                    let target = if is_plan { MenuFor::Todo(i) } else { MenuFor::Item(owner, place.unwrap_or(0), i) };
                    d.focus_chat(beside, cx);
                    d.context = Some((at, target));
                    cx.notify();
                })),
            });
        }
        let empty = rows.is_empty() && out_of_sight == 0;
        let show = hiding(None, false);
        div()
            .id(SharedString::from(format!("list-{owner}-{name}")))
            .flex()
            .flex_col()
            .gap_1p5()
            .px_2()
            .py_2()
            .rounded_xl()
            .bg(white(0x08))
            // Dragged onto another list, it takes that one's place.
            .on_drag(DraggedWidget { owner, id: name.clone(), title: title.clone().into() }, |w, _, _, cx| cx.new(|_| w.clone()))
            .drag_over::<DraggedWidget>(|s, _, _, _| s.bg(iris(0x22)))
            .on_drop({
                let (to, this) = (name.clone(), cx.weak_entity());
                move |dragged: &DraggedWidget, _, cx| {
                    let action = Action::MoveWidget { chat: Some(dragged.owner), id: dragged.id.clone(), to: to.clone() };
                    this.update(cx, |d, cx| d.dispatch(action, cx)).ok();
                }
            })
            .child(ui::list_header(title.into(), count.into(), collapsed, fold, menu))
            .when(!collapsed, |d| {
                d.children(chips)
                    .children(error.map(|e| div().text_xs().text_color(rgb(LOVE)).child(e.to_string())))
                    .when(empty, |d| d.child(div().text_xs().text_color(rgb(MUTED)).child("Nothing here")))
                    .child(if alone {
                        ui::list_items(rows).into_any_element()
                    } else {
                        let scroll = self.list_scroll(&format!("{owner}-{name}"));
                        let items = div()
                            .id("list-scroll")
                            .max_h(px(self.area.h as f32 * LIST_SHARE))
                            .overflow_y_scroll()
                            .track_scroll(&scroll)
                            // Clear of the scrollbar.
                            .pr_2()
                            .child(ui::list_items(rows));
                        let bar = ui::scrollbar(format!("bar-{owner}-{name}"), &scroll, Self::on(cx, |_, cx| cx.notify()));
                        div().relative().child(items).children(bar).into_any_element()
                    })
                    .when(out_of_sight > 0, |d| {
                        d.child(
                            div()
                                .id("list-unhide")
                                .text_xs()
                                .text_color(rgb(MUTED))
                                .cursor_pointer()
                                .hover(|s| s.text_color(rgb(TEXT)))
                                .on_click(move |_, window, cx| show(window, cx))
                                .child(format!("{out_of_sight} hidden · show them")),
                        )
                    })
            })
            .into_any_element()
    }

    /// Shows or leaves the todos page.
    pub(super) fn toggle_todos(&mut self, cx: &mut Context<Self>) {
        self.view = if self.view == View::Todos { View::Chat } else { View::Todos };
        cx.notify();
    }

    /// The todos page ("a global todo list that finds all the plans… of all
    /// the chats… and groups them into one so it's easy to review"): every
    /// chat's plan and its todo-like widgets, by chat, most left to do first.
    pub(super) fn todos_page(&self, cx: &mut Context<Self>) -> AnyElement {
        let left = |items: &[PlanEntry]| items.iter().filter(|e| matches!(e.status.as_str(), "pending" | "in_progress")).count();
        let mut chats: Vec<(&Chat, &[PlanEntry], Vec<&Widget>, usize)> = self
            .chats
            .iter()
            .filter_map(|c| {
                let plan = c.todo().unwrap_or(&[]);
                let lists: Vec<&Widget> = c.widgets.iter().map(|w| self.shown(w)).filter(|w| is_todo_list(w) && !w.items.is_empty()).collect();
                let n = left(plan) + lists.iter().map(|w| left(&w.items)).sum::<usize>();
                (!plan.is_empty() || !lists.is_empty()).then_some((c, plan, lists, n))
            })
            .collect();
        // Most left first; of two the same, the newer chat.
        chats.sort_by_key(|(c, .., n)| (std::cmp::Reverse(*n), std::cmp::Reverse(c.id)));
        let total: usize = chats.iter().map(|(.., n)| n).sum();
        let summary = format!("{total} left to do in {}", count(chats.iter().filter(|(.., n)| *n > 0).count(), "chat"));
        let pick = |board: bool, cx: &mut Context<Self>| {
            let set = Self::act(cx, Action::TodosLayout { board });
            move |_: &gpui::ClickEvent, window: &mut gpui::Window, cx: &mut App| set(window, cx)
        };
        let layout = ui::segmented(vec![
            ui::chip("todos-list", "List", !self.todos_board).on_click(pick(false, cx)),
            ui::chip("todos-board", "Board", self.todos_board).on_click(pick(true, cx)),
        ]);
        let head = div()
            .flex()
            .items_center()
            .gap_2()
            .child(
                div()
                    .flex_1()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .child(div().text_lg().text_color(rgb(TEXT)).child("Todos"))
                    .child(div().text_xs().text_color(rgb(MUTED)).child(summary)),
            )
            .child(layout);
        let page = div().id("todos").flex_1().min_h_0().overflow_y_scroll().px_5().py_4().flex().flex_col().gap_6().child(head);
        if chats.is_empty() {
            return page.child(div().text_sm().text_color(rgb(MUTED)).child("No chat has a plan or a todo list.")).into_any_element();
        }
        if self.todos_board {
            return page.child(self.todos_board(&chats, cx)).into_any_element();
        }
        let sections = chats.into_iter().map(|(c, plan, lists, n)| {
            let open = Self::act(cx, Action::Open { chat: c.id });
            let head = div()
                .id(("todos-chat", c.id))
                .flex()
                .items_center()
                .gap_2()
                .cursor_pointer()
                .hover(|s| s.text_color(rgb(IRIS)))
                .on_click(move |_, window, cx| open(window, cx))
                .child(div().flex_1().min_w_0().text_color(rgb(TEXT)).child(c.title.clone()))
                .child(div().text_xs().text_color(rgb(MUTED)).child(format!("chat {} · {}", c.id, if n == 0 { "all done".into() } else { format!("{n} left") })));
            let plan = (!plan.is_empty()).then(|| {
                let meta = c.widget(widget::PLAN);
                let done = plan.iter().filter(|e| e.status == "completed").count();
                let list = List {
                    owner: c,
                    beside: c.id,
                    id: widget::PLAN,
                    title: meta.map(|w| w.title.clone()).filter(|t| !t.is_empty()).unwrap_or_else(|| "Plan".into()),
                    count: format!("{done} of {}", plan.len()),
                    collapsed: meta.is_some_and(|w| w.collapsed),
                    hidden: &c.todo_hidden,
                    pinned: meta.map_or(&[], |w| &w.pinned),
                    alone: true,
                    error: None,
                };
                self.list(list, plan.iter().enumerate().collect(), None, None, cx)
            });
            let widgets: Vec<AnyElement> = lists.into_iter().map(|w| self.widget_list(c.id, c, w, cx)).collect();
            div().flex().flex_col().gap_2().child(head).children(plan).children(widgets)
        });
        page.children(sections).into_any_element()
    }

    /// The todos page as a board: a column per status, each step a card
    /// with its chat's title; a click on one opens that chat.
    fn todos_board(&self, chats: &[(&Chat, &[PlanEntry], Vec<&Widget>, usize)], cx: &mut Context<Self>) -> gpui::Div {
        const COLUMNS: [(&str, u32); 3] = [("To do", SUBTLE), ("In progress", GOLD), ("Done", FOAM)];
        let mut columns: [Vec<AnyElement>; 3] = Default::default();
        for (c, plan, lists, _) in chats {
            let shown = plan.iter().filter(|e| !c.todo_hidden.contains(&e.content));
            for (n, e) in shown.chain(lists.iter().flat_map(|w| &w.items)).enumerate() {
                let column = match e.status.as_str() {
                    "in_progress" => 1,
                    "completed" => 2,
                    _ => 0,
                };
                let open = Self::act(cx, Action::Open { chat: c.id });
                let card = div()
                    .id(("todos-card", c.id * 10_000 + n))
                    .flex()
                    .flex_col()
                    .gap_1()
                    .px_3()
                    .py_2()
                    .rounded_lg()
                    .bg(white(0x08))
                    .cursor_pointer()
                    .hover(|s| s.bg(white(0x10)))
                    .on_click(move |_, window, cx| open(window, cx))
                    .child(div().text_sm().text_color(rgb(if e.status == "failed" { LOVE } else { TEXT })).child(e.content.clone()))
                    .child(div().text_xs().text_color(rgb(MUTED)).truncate().child(c.title.clone()));
                columns[column].push(card.into_any_element());
            }
        }
        div().flex().gap_3().items_start().children(columns.into_iter().zip(COLUMNS).map(|(cards, (name, color))| {
            div()
                .flex_1()
                .min_w_0()
                .flex()
                .flex_col()
                .gap_2()
                .child(div().text_xs().text_color(rgb(color)).child(format!("{name} · {}", cards.len())))
                .children(cards)
        }))
    }

    /// Sets what `set` gives of chat `chat`'s widget `id`, adding it if there
    /// is none; the rest stays.
    pub(super) fn set_widget(&mut self, chat: usize, id: String, set: action::WidgetSet, cx: &mut Context<Self>) -> Result<(), String> {
        self.put_widget(chat, id, set, None, cx)
    }

    /// The same; with `passed`, its items are what the list's `before` hook let
    /// in, and they are its first ones if it is true.
    fn put_widget(&mut self, chat: usize, id: String, set: action::WidgetSet, passed: Option<bool>, cx: &mut Context<Self>) -> Result<(), String> {
        let id = id.trim().to_string();
        if id.is_empty() {
            return Err("a widget needs an id".into());
        }
        let plan = id == widget::PLAN;
        self.chat(chat).ok_or("no such chat")?;
        if set.shared == Some(true) {
            self.use_widget(chat, &id, true)?;
        }
        let c = self.chat(chat).expect("checked");
        let now = c.widget(&id).map(|w| self.shown(w));
        let old = if plan { c.todo().unwrap_or_default().to_vec() } else { now.map(|w| w.items.clone()).unwrap_or_default() };
        let mut read = match (set.items, set.text, set.patch) {
            (Some(mut items), None, None) => {
                widget::keep_ages(&mut items, &old);
                Some(widget::Read { items, ..Default::default() })
            }
            (None, Some(text), None) => Some(widget::read(&text, &old, false)),
            (None, None, Some(text)) => Some(widget::read(&text, &old, true)),
            (None, None, None) => None,
            _ => return Err("give one of text, patch or items".into()),
        };
        for entry in read.iter_mut().flat_map(|r| &mut r.items) {
            if plan && entry.status.is_empty() {
                entry.status = "pending".into();
            }
            // Said now, to the agent, rather than when the user clicks.
            if let Some(click) = &entry.click {
                clicked(click, chat).map_err(|e| format!("{}: {e}", entry.content))?;
            }
            for hook in entry.hooks.values() {
                check_hook(hook, chat).map_err(|e| format!("{}: {e}", entry.content))?;
            }
        }
        for (event, hook) in set.hooks.iter().flatten() {
            if !widget::HOOKS.contains(&event.as_str()) {
                return Err(format!("no hook {event:?}; they are {:?}", widget::HOOKS));
            }
            if event == "before" && !hook.trim().is_empty() && !hook.trim().starts_with('$') {
                return Err("before is a shell command: `$ grep -v WIP`".into());
            }
            check_hook(hook, chat)?;
        }
        // What fills a list that was not there is no news.
        let first = passed.unwrap_or(match now {
            _ if plan => c.todo().is_none(),
            Some(w) => w.command.is_some() && w.checked.is_none() && w.items.is_empty(),
            None => true,
        });
        let before = set.hooks.as_ref().and_then(|h| h.get("before")).or(now.and_then(|w| w.hooks.get("before")));
        let before = before.filter(|h| passed.is_none() && !h.trim().is_empty()).cloned();
        let held = before.zip(read.as_mut()).map(|(hook, read)| (hook, widget::hold(read, &old)));
        let listed = read.is_some();
        if plan {
            if set.command.is_some() {
                return Err("the plan is yours to keep: it runs no command".into());
            }
            let c = self.chat_mut(chat).expect("checked");
            if let Some(read) = read {
                c.todo_hidden.extend(read.hidden);
                if !read.pinned.is_empty() {
                    c.widget_mut(&id).pinned.extend(read.pinned);
                }
                c.apply(agent::Event::Plan(read.items));
            }
        } else {
            let w = self.content(chat, &id);
            if let Some(read) = read {
                w.items = read.items;
                // Hidden and pinned by text: an item that went takes its mark along.
                for (marked, more) in [(&mut w.hidden, read.hidden), (&mut w.pinned, read.pinned)] {
                    marked.extend(more);
                    marked.sort();
                    marked.dedup();
                    marked.retain(|text| w.items.iter().any(|e| e.content == *text));
                }
            }
            if let Some(command) = set.command {
                // Due at once; blank, it stops.
                w.command = Some(command).filter(|c| !c.trim().is_empty());
                (w.checked, w.error) = (None, None);
            }
            if let Some(every) = set.every.or((w.every == 0).then_some(*widget::EVERY.end())) {
                w.every = every.max(*widget::EVERY.start());
            }
        }
        if let Some(hooks) = set.hooks {
            let hooks_now = &mut self.content(chat, &id).hooks;
            hooks_now.extend(hooks);
            // A blank one stops it; `add` keeps the blank, as it has a default.
            hooks_now.retain(|event, hook| event == "add" || !hook.trim().is_empty());
        }
        if let Some(title) = set.title {
            self.content(chat, &id).title = title;
        }
        if set.order.is_some() || set.collapsed.is_some() {
            // The chat's own, a shared one's too: where it is in this sidebar, and its fold.
            let w = self.chat_mut(chat).expect("checked").widget_mut(&id);
            if !w.moved {
                w.order = set.order.unwrap_or(w.order);
            }
            w.collapsed = set.collapsed.unwrap_or(w.collapsed);
        }
        if listed && !first {
            self.list_changed(chat, &id, &old, false, cx);
        }
        if let Some((hook, lines)) = held.filter(|(_, lines)| !lines.is_empty()) {
            self.ask_before(chat, id, &hook, lines, first, cx);
        }
        cx.notify();
        // A scrollbar is drawn from the sizes of the frame before: once more,
        // so a list that just grew has its own.
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_millis(50)).await;
            this.update(cx, |_, cx| cx.notify()).ok();
        })
        .detach();
        Ok(())
    }

    /// Runs the `before` hook on `lines`, the items that wait on it: those it
    /// prints are let in, changed as it likes; the others are not.
    fn ask_before(&mut self, chat: usize, id: String, hook: &str, lines: String, first: bool, cx: &mut Context<Self>) {
        let out = self.hook_shell(chat, &id, "before", hook, String::new(), lines, cx);
        cx.spawn(async move |this, cx| {
            let out = out.await;
            this.update(cx, |d, cx| {
                let set = out.and_then(|text| match text.trim().is_empty() {
                    true => Ok(()),
                    false => d.put_widget(chat, id.clone(), action::WidgetSet { patch: Some(text), ..Default::default() }, Some(first), cx),
                });
                if let Err(e) = set {
                    d.show_toast(&format!("{id}, before: {e}"), cx);
                }
            })
            .ok();
        })
        .detach();
    }

    /// Runs shell hook `hook` (`$ command`) in chat `chat`'s folder, `lines` on
    /// its input: what it printed, or what went wrong.
    pub(super) fn hook_shell(&self, chat: usize, id: &str, event: &str, hook: &str, item: String, lines: String, cx: &Context<Self>) -> gpui::Task<Result<String, String>> {
        let mut command = std::process::Command::new("timeout");
        command.args(["30", "sh", "-c", hook.trim().trim_start_matches('$')]);
        command.envs([("DRAWER_CHAT", chat.to_string()), ("DRAWER_LIST", id.into()), ("DRAWER_EVENT", event.into()), ("DRAWER_ITEM", item)]);
        if let Some(c) = self.chat(chat) {
            command.current_dir(self.folder(c));
        }
        cx.background_executor().spawn(async move {
            use std::{io::Write as _, process::Stdio};
            let mut child = command.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(|e| e.to_string())?;
            // It may not read it all, or at all.
            let _ = child.stdin.take().expect("piped").write_all(lines.as_bytes());
            let out = child.wait_with_output().map_err(|e| e.to_string())?;
            let said = String::from_utf8_lossy(&out.stderr);
            match said.trim().lines().last() {
                // A filter that lets nothing through fails too (grep), but says nothing.
                Some(why) if !out.status.success() => Err(why.into()),
                _ if out.status.code() == Some(124) => Err("it took over 30 seconds".into()),
                _ => Ok(String::from_utf8_lossy(&out.stdout).into()),
            }
        })
    }

    /// Chat `chat`'s list `id` was `old`: runs its hooks, and its items', for
    /// what happened to it. The user's own changes (`by_user`) need no popup.
    pub(super) fn list_changed(&mut self, chat: usize, id: &str, old: &[PlanEntry], by_user: bool, cx: &mut Context<Self>) {
        // A hook that changes a list runs no more hooks, or it might never end.
        if self.hooking {
            return;
        }
        let Some(c) = self.chat(chat) else { return };
        let w = c.widget(id).map(|w| self.shown(w));
        let plan = id == widget::PLAN;
        let now = if plan { c.todo().unwrap_or_default() } else { w.map_or(&[][..], |w| &w.items) };
        let title = w.map(|w| w.title.clone()).filter(|t| !t.is_empty()).unwrap_or_else(|| if plan { "Plan".into() } else { id.into() });
        let mut runs = Vec::new();
        for (event, items) in widget::happened(old, now) {
            let default = (event == "add" && !by_user).then_some(widget::ON_ADD);
            let hook = w.and_then(|w| w.hooks.get(event)).map(String::as_str).or(default);
            runs.extend(hook.map(|hook| (hook.to_string(), event, items.clone())));
            runs.extend(items.iter().filter_map(|e| Some((e.hooks.get(event)?.clone(), event, vec![e.clone()]))));
        }
        self.hooking = true;
        for (hook, event, items) in runs.into_iter().filter(|(hook, ..)| !hook.trim().is_empty()) {
            self.run_hook(chat, id, &title, event, &hook, &items, cx);
        }
        self.hooking = false;
    }

    /// Runs one hook for `items`.
    fn run_hook(&mut self, chat: usize, id: &str, title: &str, event: &str, hook: &str, items: &[PlanEntry], cx: &mut Context<Self>) {
        let join = |f: &dyn Fn(&PlanEntry) -> &str, by: &str| items.iter().map(f).filter(|t| !t.is_empty()).collect::<Vec<_>>().join(by);
        let name = format!("{title}, on {event}");
        if hook.trim().starts_with('$') {
            let out = self.hook_shell(chat, id, event, hook, join(&|e| &e.content, "\n"), widget::to_text(items) + "\n", cx);
            cx.spawn(async move |this, cx| {
                if let Err(e) = out.await {
                    this.update(cx, |d, cx| d.show_toast(&format!("{name}: {e}"), cx)).ok();
                }
            })
            .detach();
            return;
        }
        let (item, note) = (join(&|e| &e.content, " · "), join(&|e| &e.note, " · "));
        let done = hook_action(hook, &[("{item}", &item), ("{note}", &note), ("{list}", title)], chat).and_then(|action| self.run(action, cx));
        if let Err(e) = done {
            self.show_toast(&format!("{name}: {e}"), cx);
        }
    }

    /// The lists in the sidebar chat `owner`'s widgets show in, in their
    /// order: each as its owner and id.
    fn lists_beside(&self, owner: usize) -> Vec<(usize, String)> {
        let beside = if self.widgets_beside(self.active).iter().any(|(c, _)| c.id == owner) { self.active } else { owner };
        let mut lists = vec![(self.chat(beside).and_then(|c| c.widget(widget::PLAN)).map_or(0, |w| w.order), beside, widget::PLAN.to_string())];
        lists.extend(self.widgets_beside(beside).into_iter().map(|(c, w)| (w.order, c.id, w.id.clone())));
        // Stable: of two the same, the plan, then as they were added, as drawn.
        lists.sort_by_key(|(order, _, _)| *order);
        lists.into_iter().map(|(_, owner, id)| (owner, id)).collect()
    }

    /// The id of the list one place up (`by` -1) or down from chat `owner`'s widget `id`.
    pub(super) fn list_beside(&self, owner: usize, id: &str, by: isize) -> Option<String> {
        let lists = self.lists_beside(owner);
        let at = lists.iter().position(|(o, w)| *o == owner && w == id)?;
        lists.get(at.checked_add_signed(by)?).map(|(_, w)| w.clone())
    }

    /// Puts chat `owner`'s widget `id` where list `to` is, as the user does:
    /// every list there gets its place, and keeps it against an agent's `order`.
    pub(super) fn move_widget(&mut self, owner: usize, id: &str, to: &str, cx: &mut Context<Self>) -> Result<(), String> {
        let mut lists = self.lists_beside(owner);
        let from = lists.iter().position(|(o, w)| *o == owner && w == id).ok_or(format!("no widget {id} in chat {owner}'s sidebar"))?;
        // shortcut: `to` by id alone; two chats of a tab with the same id take the first.
        let at = lists.iter().position(|(_, w)| w == to).ok_or(format!("no widget {to} beside it"))?;
        let moving = lists.remove(from);
        lists.insert(at, moving);
        for (i, (owner, id)) in lists.into_iter().enumerate() {
            if let Some(chat) = self.chat_mut(owner) {
                let w = chat.widget_mut(&id);
                (w.order, w.moved) = (i as i32, true);
            }
        }
        cx.notify();
        Ok(())
    }

    /// Does what a click on item `item` of chat `chat`'s widget `id` does.
    pub(super) fn click_item(&mut self, chat: usize, id: &str, item: &str, cx: &mut Context<Self>) -> Result<(), String> {
        let c = self.chat(chat).ok_or("no such chat")?;
        let related = self.related(chat).map(|w| w.items).unwrap_or_default();
        let items = match id {
            widget::PLAN => c.todo().unwrap_or_default(),
            widget::RELATED => &related,
            _ => &self.shown(c.widget(id).ok_or(format!("no widget {id}"))?).items,
        };
        let item = items.iter().find(|e| e.content == item).ok_or("no such item")?;
        let click = item.click.clone().ok_or("a click on it does nothing")?;
        let done = match clicked(&click, chat)? {
            None => {
                cx.open_url(&click);
                Ok(())
            }
            Some(action) => self.run(action, cx).map(|_| ()),
        };
        if let Err(e) = &done {
            self.show_toast(e, cx);
        }
        done
    }

    /// The "Related chats" list beside chat `id`, if it started any: each child with its state
    /// (`[~]` working, `[!]` waiting on the user, `[ ]` an answer not read yet, `[x]` done) and
    /// the last line of its latest reply; a click opens it. The fold, hidden and pinned items are
    /// the chat's own `related` widget's, kept as any widget's are.
    pub(super) fn related(&self, id: usize) -> Option<Widget> {
        let children = self.children(id);
        if children.is_empty() {
            return None;
        }
        let kept = self.chat(id)?.widget(widget::RELATED);
        let items = children
            .into_iter()
            .filter_map(|c| self.chat(c))
            .map(|c| {
                let (status, state) = match () {
                    _ if c.waiting() => ("failed", "waiting on you"),
                    _ if c.busy => ("in_progress", "working"),
                    _ if c.unread => ("pending", "unread"),
                    _ => ("completed", "done"),
                };
                let said = c.last_reply().and_then(|i| match &c.messages[i] {
                    Message::Agent(text) => text.lines().rev().map(str::trim).find(|l| !l.is_empty()).map(String::from),
                    _ => None,
                });
                PlanEntry {
                    content: format!("{} #{}", c.title, c.id),
                    status: status.into(),
                    note: said.map_or_else(|| state.to_string(), |s| format!("{state} · {s}")),
                    click: Some(format!("open {}", c.id)),
                    updated: c.updated.duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs()),
                    ..PlanEntry::default()
                }
            })
            .collect();
        Some(Widget {
            id: widget::RELATED.into(),
            title: "Related chats".into(),
            items,
            order: kept.map_or(0, |w| w.order),
            collapsed: kept.is_some_and(|w| w.collapsed),
            hidden: kept.map(|w| w.hidden.clone()).unwrap_or_default(),
            pinned: kept.map(|w| w.pinned.clone()).unwrap_or_default(),
            ..Widget::default()
        })
    }

    /// Runs the widgets' commands that are due, of the chats in the tab on
    /// screen, while there is a screen. Called on a timer.
    pub fn refresh_widgets(&mut self, cx: &mut Context<Self>) {
        if !self.visible {
            return;
        }
        if self.aged.elapsed() > AGES {
            self.aged = Instant::now();
            cx.notify();
        }
        // Due commands, each as its chat, list and whether that is shared; marked running.
        let due = |w: &mut Widget| {
            let due = w.checked.is_none_or(|at| at.elapsed() >= Duration::from_secs(w.every));
            let command = w.command.clone().filter(|_| due && !w.running)?;
            w.running = true;
            Some((w.id.clone(), command))
        };
        let on_screen = self.tab_chats(self.active);
        let mut jobs = Vec::new();
        for &id in &on_screen {
            let Some(chat) = self.chats.iter_mut().find(|c| c.id == id) else { continue };
            jobs.extend(chat.widgets.iter_mut().filter_map(due).map(|(name, command)| (id, name, command, false)));
        }
        // A shared one runs once, as the first chat on screen that shows it.
        for w in &mut self.shared_widgets {
            let Some(&id) = on_screen.iter().find(|&&c| users(&self.chats, &w.id).contains(&c)) else { continue };
            jobs.extend(due(w).map(|(name, command)| (id, name, command, true)));
        }
        for (id, name, command, shared) in jobs {
            let Some(folder) = self.chat(id).map(|c| self.folder(c)) else { continue };
            cx.spawn(async move |this, cx| {
                let run = command.clone();
                let out = cx
                    .background_executor()
                    .spawn(async move {
                        std::process::Command::new("timeout")
                            .args(["60", "sh", "-c", &run])
                            .current_dir(folder)
                            .env("DRAWER_CHAT", id.to_string())
                            .stdin(std::process::Stdio::null())
                            .output()
                    })
                    .await;
                this.update(cx, |d, cx| d.refreshed(id, &name, shared, &command, out, cx)).ok();
            })
            .detach();
        }
    }

    /// Chat `id`'s widget `name` ran `command`: its list, or why it failed.
    fn refreshed(&mut self, id: usize, name: &str, shared: bool, command: &str, out: std::io::Result<std::process::Output>, cx: &mut Context<Self>) {
        let text = match &out {
            Ok(out) if out.status.success() => Ok(String::from_utf8_lossy(&out.stdout).to_string()),
            Ok(out) => {
                let said = String::from_utf8_lossy(&out.stderr);
                Err(said.trim().lines().last().map_or_else(|| format!("its command failed: {}", out.status), String::from))
            }
            Err(e) => Err(e.to_string()),
        };
        // Removed meanwhile, or given another command: not this one's to fill.
        let Some(w) = self.slot(id, name, shared) else { return };
        w.running = false;
        if w.command.as_deref() != Some(command) {
            return;
        }
        // A shared one this chat stopped showing meanwhile: the next run is another's.
        if shared && !users(&self.chats, name).contains(&id) {
            return;
        }
        let set = text.and_then(|text| self.set_widget(id, name.into(), action::WidgetSet { text: Some(text), ..Default::default() }, cx));
        if let Some(w) = self.slot(id, name, shared) {
            (w.error, w.checked) = (set.err(), Some(Instant::now()));
        }
        cx.notify();
    }
}

impl Drawer {
    /// What chat widget `w` shows: for a shared one, the shared widget of its id.
    pub(super) fn shown<'a>(&'a self, w: &'a Widget) -> &'a Widget {
        match w.shared {
            true => self.shared_widgets.iter().find(|s| s.id == w.id).unwrap_or(w),
            false => w,
        }
    }

    /// Chat `chat`'s widget `id`, added if there is none: what it shows (the shared one for a
    /// shared one), to change it. The chat must be there.
    fn content(&mut self, chat: usize, id: &str) -> &mut Widget {
        let c = self.chats.iter_mut().find(|c| c.id == chat).expect("checked");
        c.widget_mut(id);
        Self::content_mut(&mut self.shared_widgets, c, id).expect("added")
    }

    /// The same of a chat borrowed apart from `shared`, the drawer's shared widgets.
    pub(super) fn content_mut<'a>(shared: &'a mut [Widget], chat: &'a mut Chat, id: &str) -> Option<&'a mut Widget> {
        let w = chat.widgets.iter_mut().find(|w| w.id == id)?;
        if w.shared { shared.iter_mut().find(|s| s.id == id) } else { Some(w) }
    }

    /// Where a command's list goes: the shared widget `name`, or chat `chat`'s own.
    fn slot(&mut self, chat: usize, name: &str, shared: bool) -> Option<&mut Widget> {
        match shared {
            true => self.shared_widgets.iter_mut().find(|w| w.id == name),
            false => self.chat_mut(chat)?.widgets.iter_mut().find(|w| w.id == name && !w.shared),
        }
    }

    /// Chat `chat` shows shared widget `id` (`used`), or no longer (`use_shared`).
    pub(super) fn use_widget(&mut self, chat: usize, id: &str, used: bool) -> Result<(), String> {
        use_shared(&mut self.chats, &mut self.shared_widgets, chat, id, used)
    }

    /// Deletes the shared widgets no chat shows any more.
    pub(super) fn forget_unused_widgets(&mut self) {
        let chats = &self.chats;
        self.shared_widgets.retain(|w| !users(chats, &w.id).is_empty());
    }
}

/// Chat `chat` shows shared widget `id` (`used`), or no longer. Shown, it takes the place of the
/// chat's own list of that id, which becomes the shared one if there is none yet. One no chat
/// shows any more is deleted.
fn use_shared(chats: &mut [Chat], shared: &mut Vec<Widget>, chat: usize, id: &str, used: bool) -> Result<(), String> {
    if id == widget::PLAN || id == widget::RELATED {
        return Err(format!("{id} is each chat's own: it cannot be shared"));
    }
    let c = chats.iter_mut().find(|c| c.id == chat).ok_or("no such chat")?;
    let at = c.widgets.iter().position(|w| w.id == id);
    if !used {
        at.filter(|&i| c.widgets[i].shared).ok_or(format!("chat {chat} does not show shared widget {id}"))?;
        c.widgets.retain(|w| w.id != id);
        shared.retain(|w| !users(chats, &w.id).is_empty());
        return Ok(());
    }
    if at.is_some_and(|i| c.widgets[i].shared) {
        return Ok(());
    }
    let mut own = at.map(|i| c.widgets.remove(i)).unwrap_or_else(|| Widget { id: id.into(), order: 1, ..Widget::default() });
    let stub = Widget { id: id.into(), order: own.order, moved: own.moved, collapsed: own.collapsed, shared: true, ..Widget::default() };
    c.widgets.insert(at.unwrap_or(c.widgets.len()), stub);
    if !shared.iter().any(|w| w.id == id) {
        (own.order, own.moved, own.collapsed, own.checked, own.running) = (0, false, false, None, false);
        shared.push(own);
    }
    Ok(())
}

/// The chats of `chats` that show shared widget `id`.
pub(super) fn users(chats: &[Chat], id: &str) -> Vec<usize> {
    chats.iter().filter(|c| c.widget(id).is_some_and(|w| w.shared)).map(|c| c.id).collect()
}

/// A list as it is drawn: whose it is, which chat it is beside, and its state.
struct List<'a> {
    owner: &'a Chat,
    beside: usize,
    id: &'a str,
    title: String,
    count: String,
    collapsed: bool,
    hidden: &'a [String],
    pinned: &'a [String],
    /// The sidebar's only list: it takes all the room it wants, and the
    /// sidebar scrolls; else each scrolls within its share.
    alone: bool,
    error: Option<&'a str>,
}

/// What clicking an item that says `click` runs: nothing for a URL, which is
/// opened, else the action its words make, as `drawer ctl` reads them. It is
/// for chat `chat` unless it names another.
fn clicked(click: &str, chat: usize) -> Result<Option<Action>, String> {
    if widget::url(click) {
        return Ok(None);
    }
    action_of(&widget::words(click), chat).map(Some)
}

/// The action hook `hook` runs, with what `fill` names filled in.
/// Whether widget `w` is a todo list, for the todos page ("custom widgets
/// where the widget type is TODO/plan or something").
// shortcut: by its id or title, as widgets have no type; add a `kind` to widgets if this misses lists.
fn is_todo_list(w: &Widget) -> bool {
    w.id != widget::PLAN && [&w.id, &w.title].iter().any(|t| ["todo", "plan", "task", "checklist"].iter().any(|k| t.to_lowercase().contains(k)))
}

pub(super) fn hook_action(hook: &str, fill: &[(&str, &str)], chat: usize) -> Result<Action, String> {
    action_of(&widget::filled(hook, fill)?, chat)
}

/// Whether hook `hook` can run at all: said when it is set, not when it runs.
fn check_hook(hook: &str, chat: usize) -> Result<(), String> {
    match hook.trim() {
        "" => Ok(()),
        hook if hook.starts_with('$') => Ok(()),
        hook => hook_action(hook, &[("{item}", "a"), ("{note}", "b"), ("{list}", "c")], chat).map(|_| ()),
    }
}

/// The action `words` make, as `drawer ctl` reads them, for chat `chat`
/// unless they name another.
fn action_of(words: &[String], chat: usize) -> Result<Action, String> {
    let (mut request, _) = instance::ctl_request(words)?;
    let plain = Request::parse(&request.to_string());
    if request.get("chat").is_none() {
        request["chat"] = chat.into();
    }
    // Those that are not about a chat (hide, tab_bar) take no `chat`.
    match Request::parse(&request.to_string()).or(plain)? {
        Request::Action(action) => Ok(action),
        Request::Query(_) => Err("it has to be an action, not a query".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_click_picks_one_filter_and_shift_more() {
        let now = ["user".to_string(), "tool".to_string()];
        assert_eq!(conversation::picked(&now, "agent", false), ["agent"]);
        assert_eq!(conversation::picked(&now, "user", false), ["user"]);
        assert_eq!(conversation::picked(&now, "agent", true), ["user", "tool", "agent"]);
        assert_eq!(conversation::picked(&now, "user", true), ["tool"]);
    }

    #[test]
    fn todo_lists_are_known_by_their_name() {
        let w = |id: &str, title: &str| Widget { id: id.into(), title: title.into(), ..Default::default() };
        assert!(is_todo_list(&w("tasks", "")));
        assert!(is_todo_list(&w("x", "Release checklist")));
        assert!(!is_todo_list(&w("prs", "Open PRs")));
        assert!(!is_todo_list(&w(widget::PLAN, "Plan")), "the plan is shown as the plan");
    }

    #[test]
    fn hooks_are_checked_when_they_are_set() {
        assert!(check_hook(widget::ON_ADD, 3).is_ok());
        assert!(check_hook("$ anything at all", 3).is_ok());
        assert!(check_hook("fly away", 3).is_err());
        assert!(check_hook("shell \"rm {item}\"", 3).is_err());
        let action = hook_action(widget::ON_ADD, &[("{item}", "#4 \"Fix\""), ("{list}", "PRs")], 3);
        assert_eq!(action, Ok(Action::Notify { chat: Some(3), text: "New in PRs: #4 \"Fix\"".into() }));
    }

    #[test]
    fn a_shared_widget_is_kept_once_and_goes_with_its_last_chat() {
        let mut chats = vec![Chat::new(1), Chat::new(2)];
        chats[0].widgets = vec![Widget { id: "linear".into(), title: "Mine".into(), order: 5, ..Default::default() }];
        let mut shared = Vec::new();
        // Chat 1's own list becomes the shared one; it keeps its place there.
        use_shared(&mut chats, &mut shared, 1, "linear", true).unwrap();
        assert_eq!((shared.len(), shared[0].title.as_str()), (1, "Mine"));
        assert!(chats[0].widgets[0].shared && chats[0].widgets[0].items.is_empty() && chats[0].widgets[0].order == 5);
        use_shared(&mut chats, &mut shared, 2, "linear", true).unwrap();
        assert_eq!((shared.len(), users(&chats, "linear")), (1, vec![1, 2]));
        assert!(use_shared(&mut chats, &mut shared, 2, widget::PLAN, true).is_err());
        use_shared(&mut chats, &mut shared, 1, "linear", false).unwrap();
        assert_eq!(shared.len(), 1, "chat 2 still shows it");
        assert!(use_shared(&mut chats, &mut shared, 1, "linear", false).is_err());
        use_shared(&mut chats, &mut shared, 2, "linear", false).unwrap();
        assert!(shared.is_empty(), "no chat shows it: deleted");
    }

    #[test]
    fn a_click_is_a_page_or_an_action() {
        assert_eq!(clicked("https://x.io/1", 3), Ok(None));
        let send = Action::Send { chat: Some(3), text: Some("Fix it".into()), files: vec![] };
        assert_eq!(clicked("send \"Fix it\"", 3), Ok(Some(send)));
        assert_eq!(clicked("open 7", 3), Ok(Some(Action::Open { chat: 7 })));
        assert_eq!(clicked("hide", 3), Ok(Some(Action::Hide)));
        assert!(clicked("state", 3).is_err());
        assert!(clicked("fly away", 3).is_err());
    }
}

/// A list being dragged to another place in the sidebar, and its preview.
#[derive(Clone)]
struct DraggedWidget {
    owner: usize,
    id: String,
    title: SharedString,
}

impl Render for DraggedWidget {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .px_3()
            .py_1()
            .rounded_full()
            .bg(glass())
            .border_1()
            .border_color(white(0x24))
            .text_xs()
            .text_color(rgb(TEXT))
            .child(self.title.clone())
    }
}
