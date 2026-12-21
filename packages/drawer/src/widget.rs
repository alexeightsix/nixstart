//! The lists in the sidebar: the plan (the chat's todo list) and the ones
//! agents add. Each is rows of `PlanEntry`, written a line each in a short
//! text form agents and the list's editor share:
//!
//! ```text
//! [~] #412 Fix the login | 2 checks left | @12m | https://github.com/o/r/pull/412
//! ```
//!
//! A mark (`[ ]` to do, `[~]` doing, `[x]` done, `[!]` failed, none for a
//! plain row), the text, then in any order after " | ": a description, an age
//! (`@5m`, `@2h`, `@3d`, a Unix time or an ISO one), what a click does (a
//! URL, or `> send "Fix it"`: what would follow `drawer ctl`), `hidden` or
//! `pinned`, and hooks of its own (`on done > notify "Merged"`).
//! `[-]` drops the row.

use std::{
    collections::BTreeMap,
    time::{Instant, SystemTime},
};

use serde::{Deserialize, Serialize};

use crate::agent::PlanEntry;

/// The id the plan goes by among a chat's widgets.
pub const PLAN: &str = "todo";
/// The id of the list of a chat's related chats, which the drawer fills itself
/// (`Drawer::related`); the widget keeps only the user's fold, hidden and pinned items.
pub const RELATED: &str = "related";
/// What a list's hooks run at: `before` items are added or changed, and after
/// items are added, changed, done, failed or removed. An item's own hooks are
/// at all but the first two.
pub const HOOKS: [&str; 6] = ["before", "add", "change", "done", "fail", "remove"];
/// What a list does with new items unless told otherwise.
pub const ON_ADD: &str = "notify \"New in {list}: {item}\"";
/// The seconds between runs of a widget's command, at least and by default.
pub const EVERY: std::ops::RangeInclusive<u64> = 5..=60;

const MARKS: [(&str, &str); 6] =
    [("[ ]", "pending"), ("[~]", "in_progress"), ("[x]", "completed"), ("[X]", "completed"), ("[!]", "failed"), ("[-]", "drop")];

/// A list an agent put in the sidebar. The plan has one too once its title,
/// place or folding was set, without items: those are the chat's todo list.
#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Widget {
    pub id: String,
    pub title: String,
    pub items: Vec<PlanEntry>,
    /// Its place: smallest first, the plan at 0 unless set.
    pub order: i32,
    /// The user placed it (a drag, Move up or down): an agent's `order` no longer moves it.
    pub moved: bool,
    /// Only its title line shows.
    pub collapsed: bool,
    /// In a chat's widgets: it shows the shared widget of its id (`Drawer::shared_widgets`),
    /// and holds only the chat's own `order`, `moved` and `collapsed`.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub shared: bool,
    /// Items not shown, by their text.
    pub hidden: Vec<String>,
    /// Items kept at the top, by their text.
    pub pinned: Vec<String>,
    /// Run every `every` seconds in the chat's folder; what it prints is the list.
    pub command: Option<String>,
    pub every: u64,
    /// What runs at each of `HOOKS`: an action as in a click, with `{item}`,
    /// `{note}` and `{list}` filled in, or `$ ` and a shell command.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub hooks: BTreeMap<String, String>,
    /// Why the command's last run failed.
    pub error: Option<String>,
    /// When it last ran; none when it is due at once.
    #[serde(skip)]
    pub checked: Option<Instant>,
    #[serde(skip)]
    pub running: bool,
}

/// A line of a list, read.
struct Line {
    entry: PlanEntry,
    hidden: bool,
    pinned: bool,
    drop: bool,
}

/// A list read from text, and the items the text hides or pins.
#[derive(Default)]
pub struct Read {
    pub items: Vec<PlanEntry>,
    pub hidden: Vec<String>,
    pub pinned: Vec<String>,
}

fn now() -> u64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

fn line(text: &str) -> Option<Line> {
    let text = text.trim();
    let text = text.strip_prefix("- ").or_else(|| text.strip_prefix("* ")).unwrap_or(text).trim();
    let (status, rest) = MARKS.iter().find_map(|(m, s)| text.strip_prefix(m).map(|rest| (*s, rest))).unwrap_or(("", text));
    let mut parts = rest.split(" | ").map(str::trim);
    let content = parts.next().filter(|c| !c.is_empty())?;
    let mut found = Line {
        entry: PlanEntry { content: content.into(), status: status.into(), ..Default::default() },
        hidden: false,
        pinned: false,
        drop: status == "drop",
    };
    for part in parts.filter(|p| !p.is_empty()) {
        let entry = &mut found.entry;
        if part.starts_with("https://") || part.starts_with("http://") {
            entry.click = Some(part.into());
        } else if let Some(action) = part.strip_prefix('>') {
            entry.click = Some(action.trim().into());
        } else if let Some((event, hook)) = part.strip_prefix("on ").and_then(|p| p.split_once('>')).filter(|(e, _)| HOOKS[2..].contains(&e.trim())) {
            entry.hooks.insert(event.trim().into(), hook.trim().into());
        } else if part == "hidden" {
            found.hidden = true;
        } else if part == "pinned" {
            found.pinned = true;
        } else if let Some(at) = part.strip_prefix('@').and_then(|at| time(at, now())) {
            entry.updated = at;
        } else if entry.note.is_empty() {
            entry.note = part.into();
        } else {
            entry.note = format!("{} · {part}", entry.note);
        }
    }
    Some(found)
}

/// The lines of `text`; a one-line text may have its breaks as `\n`, as a
/// shell's double quotes leave them.
fn lines(text: &str) -> Vec<Line> {
    let text = if text.contains('\n') { text.to_string() } else { text.replace("\\n", "\n") };
    text.lines().filter_map(line).collect()
}

/// An age back from `now` (`5m`), a Unix time, or an ISO one (read as UTC), in Unix seconds.
fn time(text: &str, now: u64) -> Option<u64> {
    if let Ok(at) = text.parse::<u64>() {
        return Some(at);
    }
    if let Some((i, unit)) = text.char_indices().last()
        && let Ok(n) = text[..i].parse::<u64>()
    {
        let seconds = match unit {
            's' => 1,
            'm' => 60,
            'h' => 3600,
            'd' => 86400,
            'w' => 604_800,
            _ => return None,
        };
        return Some(now.saturating_sub(n.saturating_mul(seconds)));
    }
    // 2026-12-15T10:30:00Z, or the day alone.
    let number = |range: std::ops::Range<usize>| text.get(range)?.parse::<i64>().ok();
    let (year, month, day) = (number(0..4)?, number(5..7)?, number(8..10)?);
    if text.get(4..5) != Some("-") || !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    // Days since 1970 in the Gregorian calendar, years counted from March.
    let (y, m) = if month > 2 { (year, month - 3) } else { (year - 1, month + 9) };
    let days = 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 1 - 719_468;
    let seconds = number(11..13).unwrap_or(0) * 3600 + number(14..16).unwrap_or(0) * 60 + number(17..19).unwrap_or(0);
    u64::try_from(days * 86400 + seconds).ok()
}

/// A list as lines, as `lines` reads them (ages left out: they are kept).
pub fn to_text(entries: &[PlanEntry]) -> String {
    let line = |e: &PlanEntry| {
        let mark = MARKS.iter().find(|(_, s)| *s == e.status).map_or(String::new(), |(m, _)| format!("{m} "));
        let note = if e.note.is_empty() { String::new() } else { format!(" | {}", e.note) };
        let click = e.click.as_ref().map_or(String::new(), |c| if url(c) { format!(" | {c}") } else { format!(" | > {c}") });
        let hooks: String = e.hooks.iter().map(|(event, hook)| format!(" | on {event} > {hook}")).collect();
        format!("{mark}{}{note}{click}{hooks}", e.content)
    };
    entries.iter().map(line).collect::<Vec<_>>().join("\n")
}

/// Whether a click opens a web page rather than running an action.
pub fn url(click: &str) -> bool {
    click.starts_with("https://") || click.starts_with("http://")
}

/// What the sidebar's collapsed strip shows of a list.
#[derive(Debug, PartialEq)]
pub struct Preview {
    /// "done/total" of its marked items; the number of items in a list with none marked.
    pub count: String,
    /// The share of its marked items done, 0 to 1; none when none is marked.
    pub done: Option<f32>,
    pub failed: usize,
    pub doing: usize,
    /// Its tooltip: its title and counts, then the steps in progress and those that failed.
    pub tip: String,
}

/// What the collapsed strip says of list `title`.
pub fn preview(title: &str, items: &[PlanEntry]) -> Preview {
    let of = |status: &str| items.iter().filter(|e| e.status == status).collect::<Vec<_>>();
    let (done, doing, failed) = (of("completed"), of("in_progress"), of("failed"));
    let marked = items.iter().filter(|e| !e.status.is_empty()).count();
    let (count, share) = match marked {
        0 => (items.len().to_string(), None),
        n => (format!("{}/{n}", done.len()), Some(done.len() as f32 / n as f32)),
    };
    let mut tip = match marked {
        0 => format!("{title} · {}", items.len()),
        n => format!("{title} · {} of {n} done", done.len()),
    };
    if !failed.is_empty() {
        tip += &format!(" · {} failed", failed.len());
    }
    // shortcut: three of each, then "+N more"; the whole list is a click away.
    for (label, list) in [("Now", &doing), ("Failed", &failed)] {
        for e in list.iter().take(3) {
            tip += &format!("\n{label}: {}", e.content);
        }
        if list.len() > 3 {
            tip += &format!("\n+{} more", list.len() - 3);
        }
    }
    Preview { count, done: share, failed: failed.len(), doing: doing.len(), tip }
}

/// Gives each entry without a time the one it had, if it did not change, or now.
pub fn keep_ages(entries: &mut [PlanEntry], old: &[PlanEntry]) {
    for e in entries.iter_mut().filter(|e| e.updated == 0) {
        let same = old.iter().find(|o| o.content == e.content && o.status == e.status && o.note == e.note);
        e.updated = same.map_or_else(now, |o| o.updated);
    }
}

/// What `text` makes of the list `items`: the whole of it, or (`patch`)
/// changes to it, each line the item of that text with what it gives, or a
/// new one at the end.
pub fn read(text: &str, items: &[PlanEntry], patch: bool) -> Read {
    let mut list = if patch { items.to_vec() } else { Vec::new() };
    let mut read = Read::default();
    for Line { entry, hidden, pinned, drop } in lines(text) {
        if hidden {
            read.hidden.push(entry.content.clone());
        }
        if pinned {
            read.pinned.push(entry.content.clone());
        }
        if drop {
            list.retain(|e| e.content != entry.content);
        } else if let Some(old) = list.iter_mut().find(|e| patch && e.content == entry.content) {
            let mut hooks = std::mem::take(&mut old.hooks);
            hooks.extend(entry.hooks);
            hooks.retain(|_, hook| !hook.is_empty());
            *old = PlanEntry {
                hooks,
                // A line with no mark keeps the one there was.
                status: if entry.status.is_empty() { old.status.clone() } else { entry.status },
                note: if entry.note.is_empty() { old.note.clone() } else { entry.note },
                click: entry.click.or(old.click.take()),
                ..entry
            };
        } else {
            list.push(entry);
        }
    }
    keep_ages(&mut list, items);
    Read { items: list, ..read }
}

/// What turned the list `old` into `new`: each event of `HOOKS` that took
/// place, with its items.
pub fn happened(old: &[PlanEntry], new: &[PlanEntry]) -> Vec<(&'static str, Vec<PlanEntry>)> {
    let was = |e: &PlanEntry| old.iter().find(|o| o.content == e.content);
    let became = |e: &PlanEntry, status: &str| e.status == status && was(e).is_some_and(|o| o.status != status);
    let of = |f: &dyn Fn(&PlanEntry) -> bool| new.iter().filter(|e| f(e)).cloned().collect::<Vec<_>>();
    let gone = old.iter().filter(|o| !new.iter().any(|e| e.content == o.content)).cloned().collect();
    [
        ("add", of(&|e| was(e).is_none())),
        ("change", of(&|e| was(e).is_some_and(|o| changed(o, e)))),
        ("done", of(&|e| became(e, "completed"))),
        ("fail", of(&|e| became(e, "failed"))),
        ("remove", gone),
    ]
    .into_iter()
    .filter(|(_, items)| !items.is_empty())
    .collect()
}

fn changed(old: &PlanEntry, new: &PlanEntry) -> bool {
    (&old.status, &old.note) != (&new.status, &new.note)
}

/// Takes out of `read`'s items those not in `old`, and puts back those that
/// changed, for the `before` hook to let in: they come back as its lines.
pub fn hold(read: &mut Read, old: &[PlanEntry]) -> String {
    let mut held = String::new();
    read.items = std::mem::take(&mut read.items)
        .into_iter()
        .filter_map(|e| {
            let was = old.iter().find(|o| o.content == e.content);
            if was.is_some_and(|o| !changed(o, &e)) {
                return Some(e);
            }
            held += &format!("{} | @{}", to_text(std::slice::from_ref(&e)), e.updated);
            for (marked, mark) in [(&read.hidden, "hidden"), (&read.pinned, "pinned")] {
                if marked.contains(&e.content) {
                    held += &format!(" | {mark}");
                }
            }
            held.push('\n');
            was.cloned()
        })
        .collect();
    held
}

/// The words of hook `hook` with `fill`'s names (`{item}`) replaced. What an
/// item says may come from anyone (a pull request's title), so it goes only
/// where it is read, never where it would run.
pub fn filled(hook: &str, fill: &[(&str, &str)]) -> Result<Vec<String>, String> {
    let mut words = words(hook);
    let has = |word: &str| fill.iter().any(|(name, _)| word.contains(name));
    let action = words.first().cloned().unwrap_or_default();
    let safe = |word: &String| match action.as_str() {
        "notify" | "say" => true,
        // A message that starts with "!" is a shell command.
        "send" => !word.trim_start().starts_with('{'),
        _ => false,
    };
    if words.iter().any(|w| has(w) && !safe(w)) {
        return Err(format!("{action} cannot take an item's text here: use `$ command`, which has it in $DRAWER_ITEM"));
    }
    for word in &mut words {
        // In one pass, so text that holds "{note}" stays as it is.
        let mut out = String::new();
        let mut rest = word.as_str();
        while let Some((at, name, value)) = fill.iter().filter_map(|(n, v)| rest.find(n).map(|at| (at, *n, *v))).min() {
            out = out + &rest[..at] + value;
            rest = &rest[at + name.len()..];
        }
        *word = out + rest;
    }
    Ok(words)
}

/// `line` split as a shell would: on spaces, quoted stretches whole.
pub fn words(line: &str) -> Vec<String> {
    let mut words = Vec::new();
    let (mut word, mut quote, mut any) = (String::new(), None, false);
    for c in line.chars() {
        match quote {
            Some(q) if c == q => quote = None,
            Some(_) => word.push(c),
            None if c == '"' || c == '\'' => (quote, any) = (Some(c), true),
            None if c.is_whitespace() => {
                if any || !word.is_empty() {
                    words.push(std::mem::take(&mut word));
                }
                any = false;
            }
            None => word.push(c),
        }
    }
    if any || !word.is_empty() {
        words.push(word);
    }
    words
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_is_read_whole() {
        let Read { items: list, hidden, pinned } = read("[~] #412 Fix login | 2 checks left | @1700000000 | https://x.io/412\nPlain | > send \"Fix it\" --chat 3 | hidden | pinned", &[], false);
        assert_eq!(
            list[0],
            PlanEntry {
                content: "#412 Fix login".into(),
                status: "in_progress".into(),
                note: "2 checks left".into(),
                click: Some("https://x.io/412".into()),
                hooks: BTreeMap::new(),
                updated: 1_700_000_000,
            }
        );
        assert_eq!((list[1].status.as_str(), list[1].click.as_deref()), ("", Some("send \"Fix it\" --chat 3")));
        assert_eq!((hidden, pinned), (vec!["Plain".to_string()], vec!["Plain".to_string()]));
        // What it writes reads back the same.
        assert_eq!(read(&to_text(&list), &list, false).items.iter().map(|e| &e.note).collect::<Vec<_>>(), ["2 checks left", ""]);
        // A shell's double quotes leave \n as it is.
        assert_eq!(read(r"[x] a\n[ ] b", &[], false).items.len(), 2);
    }

    #[test]
    fn a_patch_changes_only_what_it_names() {
        let list = read("[ ] a | why | @100 | https://x.io\n[ ] b | @100\nc | @100", &[], false).items;
        let list = read("[x] a\n[-] b\n[!] d", &list, true).items;
        let short: Vec<_> = list.iter().map(|e| (e.content.as_str(), e.status.as_str())).collect();
        assert_eq!(short, [("a", "completed"), ("c", ""), ("d", "failed")]);
        assert_eq!((list[0].note.as_str(), list[0].click.as_deref()), ("why", Some("https://x.io")));
        assert!(list[0].updated > 100, "it changed, so its age starts over");
        assert_eq!(list[1].updated, 100);
    }

    #[test]
    fn items_carry_hooks() {
        let list = read("[ ] a | on done > notify \"Yes\" | on fail > $ beep\nb | on call > 5", &[], false).items;
        assert_eq!(list[0].hooks["done"], "notify \"Yes\"");
        assert_eq!((list[1].hooks.len(), list[1].note.as_str()), (0, "on call > 5"));
        assert_eq!(read(&to_text(&list), &list, false).items, list);
        let list = read("[x] a | on fail >", &list, true).items;
        assert_eq!(list[0].hooks.keys().collect::<Vec<_>>(), ["done"]);
    }

    #[test]
    fn what_happened_to_a_list_is_told() {
        let old = read("[ ] a\n[ ] b\nc", &[], false).items;
        let new = read("[x] a\n[ ] b | soon\nd", &old, false).items;
        let told: Vec<_> = happened(&old, &new).into_iter().map(|(e, i)| format!("{e}:{}", i.iter().map(|e| e.content.as_str()).collect::<String>())).collect();
        assert_eq!(told, ["add:d", "change:ab", "done:a", "remove:c"]);
        assert!(happened(&new, &new).is_empty());
    }

    #[test]
    fn before_holds_back_what_is_new_or_changed() {
        let old = read("[ ] a | @100\n[ ] b | @100", &[], false).items;
        let mut new = read("[x] a | @200\n[ ] b\nc | @300 | pinned", &old, false);
        assert_eq!(hold(&mut new, &old), "[x] a | @200\nc | @300 | pinned\n");
        assert_eq!(new.items, old);
    }

    #[test]
    fn an_items_text_never_runs() {
        let fill = [("{item}", "!rm {note}"), ("{note}", "n")];
        assert_eq!(filled("notify \"New: {item} {note}\"", &fill).unwrap(), ["notify", "New: !rm {note} n"]);
        assert!(filled("send \"Look at {item}\"", &fill).is_ok());
        assert!(filled("send {item}", &fill).is_err());
        assert!(filled("shell \"echo {item}\"", &fill).is_err());
        assert!(filled("open 3", &fill).is_ok());
    }

    #[test]
    fn times_are_read_in_every_form() {
        assert_eq!(time("5m", 1000), Some(700));
        assert_eq!(time("2h", 1000), Some(0));
        assert_eq!(time("1970-01-02", 0), Some(86400));
        assert_eq!(time("2026-12-15T10:30:05Z", 0), Some(1_797_330_605));
        assert_eq!(time("2024-02-29T00:00:00Z", 0), Some(1_709_164_800));
        assert_eq!((time("alice", 0), time("5x", 0), time("é", 0)), (None, None, None));
    }

    #[test]
    fn words_split_as_in_a_shell() {
        assert_eq!(words(r#"send "Fix it, please" --chat 3 '' "#), ["send", "Fix it, please", "--chat", "3", ""]);
    }

    #[test]
    fn a_preview_counts_and_names_the_steps() {
        let list = read("[x] a\n[~] b\n[!] c\n[ ] d\nplain", &[], false).items;
        let p = preview("CI", &list);
        assert_eq!((p.count.as_str(), p.done, p.failed, p.doing), ("1/4", Some(0.25), 1, 1));
        assert_eq!(p.tip, "CI · 1 of 4 done · 1 failed\nNow: b\nFailed: c");
        // A list with no step marked: its size alone.
        let p = preview("Links", &read("a\nb", &[], false).items);
        assert_eq!((p.count.as_str(), p.done, p.tip.as_str()), ("2", None, "Links · 2"));
        let many = read("[!] 1\n[!] 2\n[!] 3\n[!] 4\n[!] 5", &[], false).items;
        assert!(preview("x", &many).tip.ends_with("Failed: 3\n+2 more"));
    }
}
