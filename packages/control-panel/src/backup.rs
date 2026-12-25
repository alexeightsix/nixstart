//! The Backup tab's data: what `backup-dev` (packages/backup-dev, the one-way
//! rsync of ~/dev from this laptop to the server) did, read from rsync's own log,
//! and when its timer fires next. The panel only reads these and starts the
//! user service; the backup itself is the script's.
//!
//! The log is $XDG_STATE_HOME/backup-dev/rsync.log: rsync's --stats for each
//! run, between the script's own lines in the same format,
//!   2026/12/21 10:00:00 [4242] backup-dev: started @1797872400 SRC -> DEST
//!   2026/12/21 10:00:09 [4313] Number of regular files transferred: 3
//!   2026/12/21 10:00:09 [4242] backup-dev: finished @1797872409 exit 0

use std::{
    path::PathBuf,
    process::Command,
    time::{SystemTime, UNIX_EPOCH},
};

/// The user service the timer starts, and "Back up now" too.
pub const SERVICE: &str = "backup-dev.service";
const TIMER: &str = "backup-dev.timer";

/// One run, as read from the log. State is "running", "ok" or "failed".
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Run {
    pub state: String,
    /// "Backed up", or what went wrong.
    pub message: String,
    pub destination: String,
    pub started: Option<u64>,
    /// "21 Dec 10:00", from the log's own timestamp.
    pub started_local: String,
    pub finished: Option<u64>,
    pub finished_local: String,
    pub duration: Option<u64>,
    pub files_total: Option<u64>,
    pub files_sent: Option<u64>,
    pub bytes_total: Option<u64>,
    pub bytes_sent: Option<u64>,
    /// Its lines that report trouble, for the tab when it failed.
    pub errors: Vec<String>,
}

impl Run {
    pub fn ok(&self) -> bool {
        self.state == "ok"
    }

    pub fn running(&self) -> bool {
        self.state == "running"
    }
}

/// Everything the tab shows.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Backup {
    pub last: Option<Run>,
    /// Newest first, the last run included.
    pub history: Vec<Run>,
    /// When the timer fires next, Unix seconds.
    pub next: Option<u64>,
    /// What went wrong in the last run, when it failed.
    pub log_tail: Vec<String>,
}

impl Backup {
    pub fn running(&self) -> bool {
        self.last.as_ref().is_some_and(Run::running)
    }

    pub fn failed(&self) -> bool {
        self.last.as_ref().is_some_and(|r| r.state == "failed")
    }
}

fn log_path() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/state"))
        .join("backup-dev/rsync.log")
}

/// "2026/12/21 10:00:09 [4242] text" as ("2026/12/21 10:00", 4242, "text").
fn split_line(line: &str) -> Option<(&str, u32, &str)> {
    let (stamp, rest) = (line.get(..19)?, line.get(20..)?);
    let rest = rest.strip_prefix('[')?;
    let (pid, text) = rest.split_once("] ")?;
    Some((&stamp[..16], pid.parse().ok()?, text))
}

/// "2026/12/21 10:00" as "21 Dec 10:00".
fn local_text(stamp: &str) -> String {
    const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    let month = stamp.get(5..7).and_then(|m| m.parse::<usize>().ok()).filter(|m| (1..=12).contains(m));
    match (stamp.get(8..10), month, stamp.get(11..16)) {
        (Some(day), Some(m), Some(time)) => format!("{} {} {time}", day.trim_start_matches('0'), MONTHS[m - 1]),
        _ => stamp.to_string(),
    }
}

/// The number after "label: ", commas dropped: "Number of files: 41,233 (reg…" is 41233.
fn number_after(text: &str, label: &str) -> Option<u64> {
    let rest = text.strip_prefix(label)?.strip_prefix(": ")?;
    rest.chars().take_while(|c| c.is_ascii_digit() || *c == ',').filter(char::is_ascii_digit).collect::<String>().parse().ok()
}

/// The runs in a log, oldest first. `alive` says whether a pid is still
/// running, for a run with no "finished" line: running if so, else it was
/// cut off.
fn parse(log: &str, alive: impl Fn(u32) -> bool) -> Vec<Run> {
    let mut runs: Vec<(u32, Run)> = Vec::new();
    for line in log.lines() {
        let Some((stamp, pid, text)) = split_line(line) else { continue };
        if let Some(rest) = text.strip_prefix("backup-dev: started @") {
            let (at, what) = rest.split_once(' ').unwrap_or((rest, ""));
            runs.push((pid, Run {
                state: "running".into(),
                destination: what.split(" -> ").nth(1).unwrap_or_default().to_string(),
                started: at.parse().ok(),
                started_local: local_text(stamp),
                ..Default::default()
            }));
            continue;
        }
        let Some((script, run)) = runs.last_mut() else { continue };
        if let Some(rest) = text.strip_prefix("backup-dev: finished @") {
            if pid != *script {
                continue;
            }
            let (at, exit) = rest.split_once(" exit ").unwrap_or((rest, ""));
            let exit: i32 = exit.trim().parse().unwrap_or(-1);
            run.finished = at.parse().ok();
            run.finished_local = local_text(stamp);
            run.duration = run.finished.zip(run.started).map(|(f, s)| f.saturating_sub(s));
            if exit == 0 || exit == 24 {
                run.state = "ok".into();
                run.message = if exit == 0 { "Backed up".into() } else { "Backed up (some files changed while it ran)".into() };
            } else {
                run.state = "failed".into();
                run.message = run.errors.last().cloned().unwrap_or_else(|| format!("rsync failed (exit {exit})"));
            }
        } else if let Some(n) = number_after(text, "Number of files") {
            run.files_total = Some(n);
        } else if let Some(n) = number_after(text, "Number of regular files transferred") {
            run.files_sent = Some(n);
        } else if let Some(n) = number_after(text, "Total file size") {
            run.bytes_total = Some(n);
        } else if let Some(n) = number_after(text, "Total transferred file size") {
            run.bytes_sent = Some(n);
        } else if let Some(e) = text.strip_prefix("backup-dev: error: ") {
            let mut e = e.to_string();
            if let Some(c) = e.get_mut(..1) {
                c.make_ascii_uppercase();
            }
            run.errors.push(e);
        } else if text.contains("error") || text.starts_with("rsync:") || text.starts_with("backup-dev: rsync:") {
            run.errors.push(text.trim_start_matches("backup-dev: ").to_string());
        }
    }
    runs.into_iter()
        .map(|(pid, mut run)| {
            if run.running() && !alive(pid) {
                run.state = "failed".into();
                run.message = "Cut off before it finished".into();
            }
            run
        })
        .collect()
}

/// Read the log and the timer. Cheap: one file and one systemctl call.
pub fn read() -> Backup {
    let log = std::fs::read_to_string(log_path()).unwrap_or_default();
    let mut history = parse(&log, |pid| std::path::Path::new(&format!("/proc/{pid}")).exists());
    history.reverse();
    history.truncate(20);
    let last = history.first().cloned();
    let log_tail = last.as_ref().filter(|r| r.state == "failed").map(|r| r.errors.clone()).unwrap_or_default();
    Backup { last, history, next: next_run(), log_tail }
}

/// The timer's next elapse, from systemd ("@1797872400" with --timestamp=unix).
fn next_run() -> Option<u64> {
    let out = Command::new("systemctl")
        .args(["--user", "show", TIMER, "--property=NextElapseUSecRealtime", "--value", "--timestamp=unix"])
        .output()
        .ok()?;
    String::from_utf8_lossy(&out.stdout).trim().trim_start_matches('@').parse().ok()
}

/// Start a backup now: the same user service the timer starts.
pub fn start() -> Result<(), String> {
    let out = Command::new("systemctl")
        .args(["--user", "start", "--no-block", SERVICE])
        .output()
        .map_err(|e| format!("systemctl: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

pub fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

/// "less than a minute", "4 min", "3 h 12 min", "2 days": a span, rounded.
pub fn span(secs: u64) -> String {
    match secs {
        0..60 => "less than a minute".into(),
        60..3_600 => format!("{} min", secs / 60),
        3_600..86_400 => match (secs / 3_600, secs % 3_600 / 60) {
            (h, 0) => format!("{h} h"),
            (h, m) => format!("{h} h {m} min"),
        },
        _ => match secs / 86_400 {
            1 => "1 day".into(),
            d => format!("{d} days"),
        },
    }
}

/// "just now", "12 min ago".
pub fn ago(t: u64) -> String {
    let s = span(now().saturating_sub(t));
    if s.starts_with("less") { "just now".into() } else { format!("{s} ago") }
}

/// "2 s", "1 min 5 s": how long a run took.
pub fn took(secs: u64) -> String {
    if secs < 60 { format!("{secs} s") } else { format!("{} min {} s", secs / 60, secs % 60) }
}

/// "812 B", "4.2 MB", "5.1 GB".
pub fn bytes(n: u64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"];
    let mut v = n as f64;
    let mut i = 0;
    while v >= 1000. && i < units.len() - 1 {
        v /= 1000.;
        i += 1;
    }
    if i == 0 { format!("{n} B") } else { format!("{v:.1} {}", units[i]) }
}

/// "41,233": thousands separated.
pub fn count(n: u64) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push(',');
        }
        out.push(c);
    }
    out
}

fn plural(n: u64, one: &str) -> String {
    format!("{} {one}{}", count(n), if n == 1 { "" } else { "s" })
}

/// "3 files (4.2 MB) copied · 41,240 files, 5.1 GB in all".
pub fn sent_text(r: &Run) -> Option<String> {
    let sent = r.files_sent?;
    let mut t = if sent == 0 {
        "Nothing changed".to_string()
    } else {
        format!("{} ({}) copied", plural(sent, "file"), bytes(r.bytes_sent.unwrap_or(0)))
    };
    if let (Some(files), Some(total)) = (r.files_total, r.bytes_total) {
        t.push_str(&format!(" · {} files, {} in all", count(files), bytes(total)));
    }
    Some(t)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spans_round_to_the_largest_units() {
        assert_eq!(span(5), "less than a minute");
        assert_eq!(span(4 * 60 + 59), "4 min");
        assert_eq!(span(3 * 3600), "3 h");
        assert_eq!(span(3 * 3600 + 12 * 60), "3 h 12 min");
        assert_eq!(span(2 * 86_400 + 5), "2 days");
    }

    #[test]
    fn sizes_and_counts_read_like_a_file_manager() {
        assert_eq!(bytes(812), "812 B");
        assert_eq!(bytes(4_200_000), "4.2 MB");
        assert_eq!(bytes(5_100_000_000), "5.1 GB");
        assert_eq!(count(7), "7");
        assert_eq!(count(41_233), "41,233");
        assert_eq!(count(1_234_567), "1,234,567");
    }

    const LOG: &str = "\
2026/12/21 09:00:00 [100] backup-dev: started @1000 /home/alex/dev -> root@server:/mnt/backup/hosts/laptop/dev
2026/12/21 09:00:01 [101] building file list
2026/12/21 09:01:04 [101] Number of files: 41,233 (reg: 40,000, dir: 1,233)
2026/12/21 09:01:04 [101] Number of regular files transferred: 41,233
2026/12/21 09:01:04 [101] Total file size: 5,100,000,000 bytes
2026/12/21 09:01:04 [101] Total transferred file size: 5,100,000,000 bytes
2026/12/21 09:01:04 [100] backup-dev: finished @1064 exit 0
2026/12/21 10:00:00 [200] backup-dev: started @4600 /home/alex/dev -> root@server:/mnt/backup/hosts/laptop/dev
2026/12/21 10:00:01 [200] backup-dev: error: the server (root@server) is not reachable
2026/12/21 10:00:01 [200] backup-dev: finished @4601 exit 1
2026/12/21 11:00:00 [300] backup-dev: started @8200 /home/alex/dev -> root@server:/mnt/backup/hosts/laptop/dev
2026/12/21 11:00:01 [301] building file list
";

    #[test]
    fn runs_read_from_rsyncs_log() {
        let runs = parse(LOG, |pid| pid == 300);
        assert_eq!(runs.len(), 3);
        let first = &runs[0];
        assert!(first.ok());
        assert_eq!(first.destination, "root@server:/mnt/backup/hosts/laptop/dev");
        assert_eq!(first.started_local, "21 Dec 09:00");
        assert_eq!(first.duration, Some(64));
        assert_eq!(first.files_total, Some(41_233));
        assert_eq!(first.bytes_sent, Some(5_100_000_000));
        assert_eq!(sent_text(first).unwrap(), "41,233 files (5.1 GB) copied · 41,233 files, 5.1 GB in all");
        assert_eq!(runs[1].state, "failed");
        assert_eq!(runs[1].message, "The server (root@server) is not reachable");
        assert!(runs[2].running());
        // The same unfinished run, once its script is gone, was cut off.
        assert_eq!(parse(LOG, |_| false)[2].message, "Cut off before it finished");
    }
}
