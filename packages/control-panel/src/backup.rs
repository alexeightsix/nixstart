//! The Backup tab's data: what `backup-dev` (packages/backup-dev, the one-way
//! backup of ~/dev from this laptop to the VM) recorded about its runs, and
//! when its timer fires next. The panel only reads these and starts the
//! user service; the backup itself is the script's.
//!
//! The script writes $XDG_STATE_HOME/backup-dev/: status.json (the last run),
//! history.jsonl (one line per finished run, newest last) and last.log.

use std::{
    path::PathBuf,
    process::Command,
    time::{SystemTime, UNIX_EPOCH},
};

use serde_json::Value;

/// The user service the timer starts, and "Back up now" too.
pub const SERVICE: &str = "backup-dev.service";
const TIMER: &str = "backup-dev.timer";

/// One run, as the script records it. Every field may be missing.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Run {
    pub state: String,
    pub message: String,
    pub destination: String,
    pub snapshot: Option<String>,
    pub started: Option<u64>,
    pub started_local: String,
    pub finished: Option<u64>,
    pub finished_local: String,
    pub duration: Option<u64>,
    pub files_total: Option<u64>,
    pub files_sent: Option<u64>,
    pub bytes_total: Option<u64>,
    pub bytes_sent: Option<u64>,
}

impl Run {
    fn from_json(v: &Value) -> Self {
        let s = |k: &str| v.get(k).and_then(Value::as_str).unwrap_or_default().to_string();
        let n = |k: &str| v.get(k).and_then(Value::as_u64);
        Run {
            state: s("state"),
            message: s("message"),
            destination: s("destination"),
            snapshot: v.get("snapshot").and_then(Value::as_str).map(str::to_string),
            started: n("started"),
            started_local: s("started_local"),
            finished: n("finished"),
            finished_local: s("finished_local"),
            duration: n("duration"),
            files_total: n("files_total"),
            files_sent: n("files_sent"),
            bytes_total: n("bytes_total"),
            bytes_sent: n("bytes_sent"),
        }
    }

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
    /// Newest first.
    pub history: Vec<Run>,
    /// When the timer fires next, Unix seconds.
    pub next: Option<u64>,
    /// The end of rsync's output, when the last run failed.
    pub log_tail: Vec<String>,
}

impl Backup {
    pub fn running(&self) -> bool {
        self.last.as_ref().is_some_and(Run::running)
    }

    pub fn failed(&self) -> bool {
        self.last.as_ref().is_some_and(|r| r.state == "failed")
    }

    /// The newest snapshot's folder name, "2026-12-21_101500".
    pub fn newest_snapshot(&self) -> Option<String> {
        self.history
            .iter()
            .find_map(|r| r.snapshot.clone())
            .and_then(|p| p.rsplit('/').next().map(str::to_string))
    }
}

fn state_dir() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/state"))
        .join("backup-dev")
}

/// Read the script's files and the timer. Cheap: three small files and one
/// systemctl call.
pub fn read() -> Backup {
    let dir = state_dir();
    let last = std::fs::read_to_string(dir.join("status.json"))
        .ok()
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .map(|v| Run::from_json(&v));
    let mut history: Vec<Run> = std::fs::read_to_string(dir.join("history.jsonl"))
        .unwrap_or_default()
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .map(|v| Run::from_json(&v))
        .collect();
    history.reverse();
    history.truncate(20);
    let log_tail = if last.as_ref().is_some_and(|r| r.state == "failed") {
        let log = std::fs::read_to_string(dir.join("last.log")).unwrap_or_default();
        let lines: Vec<String> = log.lines().filter(|l| !l.trim().is_empty()).map(str::to_string).collect();
        lines[lines.len().saturating_sub(6)..].to_vec()
    } else {
        Vec::new()
    };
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

    #[test]
    fn a_run_reads_from_the_scripts_json() {
        let v: Value = serde_json::from_str(
            r#"{"state":"ok","message":"Backed up to x","files_sent":1,"bytes_sent":3,"files_total":41233,"bytes_total":2000,"snapshot":"/mnt/backup/hosts/xps/dev/2026-12-21_101500","duration":3}"#,
        )
        .unwrap();
        let r = Run::from_json(&v);
        assert!(r.ok());
        assert_eq!(sent_text(&r).unwrap(), "1 file (3 B) copied · 41,233 files, 2.0 KB in all");
        let b = Backup { history: vec![r], ..Default::default() };
        assert_eq!(b.newest_snapshot().as_deref(), Some("2026-12-21_101500"));
    }
}
