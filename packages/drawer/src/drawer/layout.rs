//! Tabs and how each is split. A tab holds one or more open chats (each
//! says which tab it is in: `Chat::tab`), and lays some of them out as
//! panes: a tree of splits, as tmux has, so a split divides only the pane
//! it is made in. Plain data, no drawing: panes.rs and tab_bar.rs draw it.

use serde::{Deserialize, Serialize};

use super::Direction;
use crate::chat::Chat;

/// The smallest share of its split a pane is dragged down to.
const MIN_SHARE: f32 = 0.08;
/// Two edges this close touch: shares are halved and rescaled as floats.
const TOUCHING: f32 = 0.001;

#[derive(Debug, Serialize, Deserialize)]
pub struct Tab {
    pub id: usize,
    /// The user's name for it; without one it goes by its first chat's title.
    #[serde(default)]
    pub name: Option<String>,
    /// The chat last focused in it, always one of its panes.
    pub active: usize,
    pub layout: Layout,
    /// The focused pane alone fills the tab (Ctrl+B z).
    #[serde(skip)]
    pub zoomed: bool,
}

/// A pane, or a split: its parts side by side, or (`down`) one under the
/// other, each with its share of the room. A part is never a split the same
/// way: that one's parts are its parent's.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum Layout {
    Chat(usize),
    Split { down: bool, parts: Vec<(f32, Layout)> },
}

impl Layout {
    /// The panes' chats, left to right and top to bottom.
    pub fn chats(&self) -> Vec<usize> {
        self.rects().into_iter().map(|(id, _)| id).collect()
    }

    /// Each pane's chat and place, as shares of the whole: x, y, width, height.
    pub fn rects(&self) -> Vec<(usize, [f32; 4])> {
        match self {
            Self::Chat(id) => vec![(*id, [0., 0., 1., 1.])],
            Self::Split { down, parts } => {
                let mut at = 0.;
                let mut all = Vec::new();
                for (share, part) in parts {
                    all.extend(part.rects().into_iter().map(|(id, [x, y, w, h])| {
                        (id, if *down { [x, at + y * share, w, h * share] } else { [at + x * share, y, w * share, h] })
                    }));
                    at += share;
                }
                all
            }
        }
    }

    pub fn replace(&mut self, old: usize, new: usize) {
        match self {
            Self::Chat(id) if *id == old => *id = new,
            Self::Chat(_) => {}
            Self::Split { parts, .. } => parts.iter_mut().for_each(|(_, p)| p.replace(old, new)),
        }
    }

    /// Chat `new` takes the right (or lower) half of chat `at`'s pane.
    pub fn split(&mut self, at: usize, new: usize, down: bool) {
        match self {
            Self::Chat(id) if *id == at => {
                *self = Self::Split { down, parts: vec![(0.5, Self::Chat(at)), (0.5, Self::Chat(new))] };
            }
            Self::Chat(_) => {}
            Self::Split { down: d, parts } => match parts.iter().position(|(_, p)| *p == Self::Chat(at)) {
                Some(i) if *d == down => {
                    let half = parts[i].0 / 2.;
                    parts[i].0 = half;
                    parts.insert(i + 1, (half, Self::Chat(new)));
                }
                _ => parts.iter_mut().for_each(|(_, p)| p.split(at, new, down)),
            },
        }
    }

    /// The layout with only the chats `keep` wants; a pane that goes leaves
    /// its room to the one before it, or after it when first.
    pub fn retain(self, keep: &impl Fn(usize) -> bool) -> Option<Self> {
        let Self::Split { down, parts } = self else {
            return matches!(self, Self::Chat(id) if keep(id)).then_some(self);
        };
        let mut kept: Vec<(f32, Self)> = Vec::new();
        let mut freed = 0.;
        for (share, part) in parts {
            match (part.retain(keep), kept.last_mut()) {
                (Some(Self::Split { down: d, parts }), _) if d == down => kept.extend(parts.into_iter().map(|(s, p)| (s * share, p))),
                (Some(part), _) => kept.push((share, part)),
                (None, Some(before)) => before.0 += share,
                (None, None) => freed += share,
            }
        }
        kept.first_mut()?.0 += freed;
        Some(if kept.len() == 1 { kept.remove(0).1 } else { Self::Split { down, parts: kept } })
    }

    /// The pane touching chat `id`'s on that side, the one most in line with it.
    pub fn neighbour(&self, id: usize, to: Direction) -> Option<usize> {
        let all = self.rects();
        let (_, [x, y, w, h]) = *all.iter().find(|(c, _)| *c == id)?;
        let overlap = |a: f32, along: f32, b: f32, blong: f32| (a + along).min(b + blong) - a.max(b);
        // Reversed: of two as much in line, max_by keeps the last, so the first pane.
        all.iter()
            .rev()
            .filter_map(|&(c, [cx, cy, cw, ch])| {
                let (gap, inline) = match to {
                    Direction::Left => (cx + cw - x, overlap(y, h, cy, ch)),
                    Direction::Right => (x + w - cx, overlap(y, h, cy, ch)),
                    Direction::Up => (cy + ch - y, overlap(x, w, cx, cw)),
                    Direction::Down => (y + h - cy, overlap(x, w, cx, cw)),
                };
                (gap.abs() < TOUCHING && inline > TOUCHING).then_some((c, inline))
            })
            .max_by(|a, b| a.1.total_cmp(&b.1))
            .map(|(c, _)| c)
    }

    /// The innermost split (down, or side by side) holding chat `id`: the way
    /// to it from the top, and which of its parts has the chat.
    pub fn split_of(&self, id: usize, down: bool) -> Option<(Vec<usize>, usize)> {
        let Self::Split { down: d, parts } = self else { return None };
        let i = parts.iter().position(|(_, p)| p.chats().contains(&id))?;
        match parts[i].1.split_of(id, down) {
            Some((mut path, at)) => {
                path.insert(0, i);
                Some((path, at))
            }
            None => (*d == down).then(|| (Vec::new(), i)),
        }
    }

    /// The shares of the split at `path`.
    pub fn shares(&self, path: &[usize]) -> Vec<f32> {
        match (self, path) {
            (Self::Split { parts, .. }, []) => parts.iter().map(|(s, _)| *s).collect(),
            (Self::Split { parts, .. }, [i, rest @ ..]) => parts.get(*i).map(|(_, p)| p.shares(rest)).unwrap_or_default(),
            _ => Vec::new(),
        }
    }

    /// Part `i` of the split at `path` takes share `to`; the part after it,
    /// or before it when last, gives or takes the difference.
    pub fn resize(&mut self, path: &[usize], i: usize, to: f32) {
        let Self::Split { parts, .. } = self else { return };
        if let [first, rest @ ..] = path {
            if let Some((_, part)) = parts.get_mut(*first) {
                part.resize(rest, i, to);
            }
            return;
        }
        let Some(n) = (if i + 1 < parts.len() { Some(i + 1) } else { i.checked_sub(1) }) else { return };
        let pair = parts[i].0 + parts[n].0;
        let min = MIN_SHARE.min(pair / 2.);
        parts[i].0 = to.clamp(min, pair - min);
        parts[n].0 = pair - parts[i].0;
    }
}

/// The open chats in tab `id`, in order.
pub fn members(chats: &[Chat], id: usize) -> impl DoubleEndedIterator<Item = &Chat> + Clone {
    chats.iter().filter(move |c| c.open && c.tab == id)
}

/// Makes the tabs match the chats after any of them opened, closed or
/// moved: every open chat has a tab (a new one if it names none), a tab
/// with no chat goes, and each tab lays out only its own chats.
pub fn sync(tabs: &mut Vec<Tab>, chats: &mut [Chat]) {
    tabs.retain(|t| members(chats, t.id).next().is_some());
    // Closed chats forget a tab that is gone too: its id is given out again.
    for chat in chats.iter_mut().filter(|c| !tabs.iter().any(|t| t.id == c.tab)) {
        chat.tab = 0;
    }
    for chat in chats.iter_mut().filter(|c| c.open && c.tab == 0) {
        chat.tab = tabs.iter().map(|t| t.id).max().unwrap_or(0) + 1;
        tabs.push(Tab { id: chat.tab, name: None, active: chat.id, layout: Layout::Chat(chat.id), zoomed: false });
    }
    for tab in tabs {
        let own: Vec<usize> = members(chats, tab.id).map(|c| c.id).collect();
        let layout = std::mem::replace(&mut tab.layout, Layout::Chat(own[0]));
        tab.layout = layout.retain(&|id| own.contains(&id)).unwrap_or(Layout::Chat(own[0]));
        let panes = tab.layout.chats();
        if !panes.contains(&tab.active) {
            tab.active = panes[0];
        }
    }
}

/// Saves from before tabs held several chats had one grid for the drawer,
/// rows of chats: those become one tab.
// shortcut: their dragged sizes are not kept, the panes are even again.
pub fn from_rows(tabs: &mut Vec<Tab>, chats: &mut [Chat], rows: &[Vec<usize>], active: usize) {
    if !tabs.is_empty() || rows.iter().flatten().count() < 2 {
        return;
    }
    let even = |down: bool, mut parts: Vec<Layout>| match parts.len() {
        1 => parts.remove(0),
        n => Layout::Split { down, parts: parts.into_iter().map(|p| (1. / n as f32, p)).collect() },
    };
    let rows: Vec<Layout> =
        rows.iter().filter(|r| !r.is_empty()).map(|row| even(false, row.iter().map(|&id| Layout::Chat(id)).collect())).collect();
    let layout = even(true, rows);
    let panes = layout.chats();
    chats.iter_mut().filter(|c| panes.contains(&c.id)).for_each(|c| c.tab = 1);
    tabs.push(Tab { id: 1, name: None, active, layout, zoomed: false });
}

/// The chat on screen at startup: the saved one if it is still open, else
/// the newest open one. A chat is made only when none is open at all, so
/// starting the drawer ($mod+Shift+a with it not running) never adds one.
/// That one empty chat is because the drawer always has a chat on screen;
/// closing the last tab makes one the same way (chats.rs, after_removing).
pub fn starting_chat(chats: &mut Vec<Chat>, active: usize) -> usize {
    if chats.iter().any(|c| c.id == active && c.open) {
        return active;
    }
    if let Some(open) = chats.iter().filter(|c| c.open).map(|c| c.id).max() {
        return open;
    }
    let id = chats.iter().map(|c| c.id).max().unwrap_or(0) + 1;
    chats.push(Chat::new(id));
    id
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn starting_takes_an_open_chat_before_making_one() {
        let closed = |id| Chat { open: false, ..Chat::new(id) };
        let mut chats = vec![Chat::new(1), Chat::new(2), closed(3)];
        assert_eq!(starting_chat(&mut chats, 1), 1);
        // The saved one closed: the newest open one, no new chat.
        assert_eq!(starting_chat(&mut chats, 3), 2);
        assert_eq!(chats.len(), 3);
        // None open: one is made, after the highest id.
        let mut chats = vec![closed(4)];
        assert_eq!(starting_chat(&mut chats, 4), 5);
        assert_eq!(chats.len(), 2);
        assert_eq!(starting_chat(&mut Vec::new(), 0), 1);
    }

    /// 1 | 2
    ///   | 3
    fn three() -> Layout {
        let mut l = Layout::Chat(1);
        l.split(1, 2, false);
        l.split(2, 3, true);
        l
    }

    #[test]
    fn a_split_divides_only_its_own_pane() {
        let l = three();
        assert_eq!(l.rects(), [(1, [0., 0., 0.5, 1.]), (2, [0.5, 0., 0.5, 0.5]), (3, [0.5, 0.5, 0.5, 0.5])]);
        // The same way again: one split of three parts, the halved one's room shared.
        let mut l = Layout::Chat(1);
        l.split(1, 2, false);
        l.split(1, 3, false);
        assert_eq!(l.shares(&[]), [0.25, 0.25, 0.5]);
        assert_eq!(l.chats(), [1, 3, 2]);
    }

    #[test]
    fn focus_moves_to_the_pane_beside() {
        let l = three();
        assert_eq!(l.neighbour(1, Direction::Right), Some(2));
        assert_eq!(l.neighbour(3, Direction::Left), Some(1));
        assert_eq!(l.neighbour(2, Direction::Down), Some(3));
        assert_eq!(l.neighbour(3, Direction::Up), Some(2));
        assert_eq!(l.neighbour(1, Direction::Down), None);
        assert_eq!(l.neighbour(2, Direction::Right), None);
    }

    #[test]
    fn a_closed_pane_leaves_its_room_and_no_empty_split() {
        let l = three().retain(&|id| id != 2).unwrap();
        assert_eq!(l.rects(), [(1, [0., 0., 0.5, 1.]), (3, [0.5, 0., 0.5, 1.])]);
        assert_eq!(l.clone().retain(&|id| id != 1), Some(Layout::Chat(3)));
        assert_eq!(l.retain(&|_| false), None);
        // 1 over (2 | 3), without 1: the split inside takes its place.
        let mut l = Layout::Chat(1);
        l.split(1, 2, true);
        l.split(2, 3, false);
        assert_eq!(l.retain(&|id| id != 1).unwrap().rects(), [(2, [0., 0., 0.5, 1.]), (3, [0.5, 0., 0.5, 1.])]);
    }

    #[test]
    fn a_share_moves_against_its_neighbour_only() {
        let mut l = three();
        assert_eq!(l.split_of(3, true), Some((vec![1], 1)));
        assert_eq!(l.split_of(3, false), Some((vec![], 1)));
        assert_eq!(l.split_of(1, true), None);
        l.resize(&[1], 0, 0.75);
        assert_eq!(l.shares(&[1]), [0.75, 0.25]);
        assert_eq!(l.shares(&[]), [0.5, 0.5]);
        // Dragged past the neighbour: it keeps its minimum.
        l.resize(&[], 0, 1.);
        assert!((l.shares(&[])[1] - MIN_SHARE).abs() < 1e-6);
    }

    #[test]
    fn tabs_follow_their_chats() {
        let mut chats: Vec<Chat> = (1..=3).map(Chat::new).collect();
        let mut tabs = Vec::new();
        sync(&mut tabs, &mut chats);
        // An old save: every open chat has a tab of its own.
        assert_eq!(tabs.iter().map(|t| (t.id, t.active)).collect::<Vec<_>>(), [(1, 1), (2, 2), (3, 3)]);
        // Chat 2 moves in with chat 1, split; its own tab goes.
        chats[1].tab = 1;
        tabs[0].layout.split(1, 2, false);
        sync(&mut tabs, &mut chats);
        assert_eq!(tabs.iter().map(|t| t.id).collect::<Vec<_>>(), [1, 3]);
        assert_eq!(tabs[0].layout.chats(), [1, 2]);
        // Chat 1 closes: the tab stays with chat 2, and chat 1 knows its way back.
        chats[0].open = false;
        sync(&mut tabs, &mut chats);
        assert_eq!((tabs[0].active, chats[0].tab), (2, 1));
        chats[1].open = false;
        sync(&mut tabs, &mut chats);
        assert_eq!((tabs.len(), chats[0].tab), (1, 0));
    }

    #[test]
    fn a_chat_made_behind_gets_a_tab_and_moves_no_pane() {
        let mut chats: Vec<Chat> = (1..=2).map(Chat::new).collect();
        let mut tabs = Vec::new();
        sync(&mut tabs, &mut chats);
        // In a tab of its own (new_chat --background): a new tab, the others as they were.
        chats.push(Chat::new(3));
        sync(&mut tabs, &mut chats);
        assert_eq!(tabs.iter().map(|t| (t.id, t.active, t.layout.chats())).collect::<Vec<_>>(), [(1, 1, vec![1]), (2, 2, vec![2]), (3, 3, vec![3])]);
        // In the tab on screen (`here`): one of its chats, but no pane of it.
        chats.push(Chat { tab: 1, ..Chat::new(4) });
        sync(&mut tabs, &mut chats);
        assert_eq!(members(&chats, 1).map(|c| c.id).collect::<Vec<_>>(), [1, 4]);
        assert_eq!((tabs[0].active, tabs[0].layout.chats()), (1, vec![1]));
    }

    #[test]
    fn the_old_grid_becomes_one_tab() {
        let mut chats: Vec<Chat> = (1..=4).map(Chat::new).collect();
        let mut tabs = Vec::new();
        from_rows(&mut tabs, &mut chats, &[vec![1, 2], vec![3]], 2);
        sync(&mut tabs, &mut chats);
        assert_eq!(tabs.len(), 2);
        assert_eq!((tabs[0].active, tabs[0].layout.chats()), (2, vec![1, 2, 3]));
        // It loads back as it was saved.
        let saved = serde_json::to_string(&tabs[0]).unwrap();
        assert_eq!(serde_json::from_str::<Tab>(&saved).unwrap().layout, tabs[0].layout);
    }
}
