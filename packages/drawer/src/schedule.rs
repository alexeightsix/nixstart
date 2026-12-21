//! Scheduled chats ("add scheduled chats (cron)"): a message sent to a chat
//! at the times a cron line gives, in local time. The drawer checks once a
//! minute (`Drawer::run_schedules`); a time missed while the laptop slept or
//! the drawer was not running is made up once, if it was in the last day.

use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

/// A chat's schedule.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
pub struct Schedule {
    /// Five fields, as cron has them: minute, hour, day of the month, month,
    /// day of the week (0 or 7 Sunday); `*`, `a-b`, `*/n`, `a,b`, names such
    /// as `mon` or `jan`; or `@hourly`, `@daily`, `@weekly`, `@monthly`.
    pub cron: String,
    /// What is sent each time.
    pub text: String,
    #[serde(default)]
    pub paused: bool,
    /// When it last ran, or when it was set (Unix seconds): the times between
    /// that and now are the ones still to run.
    pub since: u64,
}

/// One time a schedule sent its message, or tried to (the schedules page).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Run {
    /// When it was sent, and when its turn ended (Unix seconds): none while
    /// it runs, or for one never sent or lost.
    pub at: u64,
    pub end: Option<u64>,
    pub status: RunStatus,
    /// Tokens read and written, and the cost at API prices in USD: how much
    /// the chat's totals grew since it was sent.
    pub input: u64,
    pub output: u64,
    pub cost: f64,
    /// The chat's totals when it was sent: input, output, cost.
    pub from: (u64, u64, f64),
    /// What it used of the machine and of Claude's windows.
    #[serde(default)]
    pub load: Load,
}

/// What a run used of the machine ("stats on ram/cpu usage during") and of
/// Claude's subscription windows (to tell whether the next one fits).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Load {
    /// CPU time of the chat's processes during the run, in seconds.
    pub cpu: f64,
    /// The most resident memory they held at once, in bytes.
    pub peak: u64,
    /// Claude's 5-hour and weekly windows (used, 0–1) when it was sent, and how much of each it used since.
    pub window: Option<(f64, f64)>,
    pub share: Option<(f64, f64)>,
    /// Each process seen: its CPU ticks when first seen, and the latest.
    #[serde(skip)]
    pids: std::collections::HashMap<u32, (u64, u64)>,
}

/// CPU ticks a second.
// shortcut: Linux's USER_HZ is 100 on every common build; read sysconf(_SC_CLK_TCK) if one differs.
const TICKS: f64 = 100.;

impl Load {
    /// Takes in a sample of the run's processes (pid, CPU ticks, resident
    /// bytes). Those there at its `first` sample count from then; those that
    /// start later, from 0.
    pub fn sample(&mut self, procs: &[(u32, u64, u64)], first: bool) {
        for &(pid, ticks, _) in procs {
            self.pids.entry(pid).or_insert((if first { ticks } else { 0 }, ticks)).1 = ticks;
        }
        self.cpu = self.pids.values().map(|(from, to)| to.saturating_sub(*from)).sum::<u64>() as f64 / TICKS;
        self.peak = self.peak.max(procs.iter().map(|p| p.2).sum());
    }

    /// "CPU 3.5s · 840 MB": what it used of the machine; none if it was never sampled.
    pub fn text(&self) -> Option<String> {
        let mb = self.peak as f64 / (1024. * 1024.);
        let memory = if mb >= 1024. { format!("{:.1} GB", mb / 1024.) } else { format!("{mb:.0} MB") };
        (self.peak > 0).then(|| format!("CPU {:.1}s · {memory}", self.cpu))
    }
}

/// The processes of chat `chat`'s agent: all those with `DRAWER_CHAT=<chat>`
/// in their environment (the agent and what it runs), as (pid, CPU ticks, resident bytes).
pub fn processes(chat: usize) -> Vec<(u32, u64, u64)> {
    let tag = format!("DRAWER_CHAT={chat}");
    let Ok(dir) = std::fs::read_dir("/proc") else { return Vec::new() };
    dir.flatten()
        .filter_map(|e| {
            let pid: u32 = e.file_name().to_str()?.parse().ok()?;
            let env = std::fs::read(format!("/proc/{pid}/environ")).ok()?;
            env.split(|&b| b == 0).any(|v| v == tag.as_bytes()).then_some(())?;
            // After the command's closing paren, utime and stime are the 12th and 13th fields.
            let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
            let fields: Vec<&str> = stat.rsplit_once(')')?.1.split_whitespace().collect();
            let ticks = fields.get(11)?.parse::<u64>().ok()? + fields.get(12)?.parse::<u64>().ok()?;
            let status = std::fs::read_to_string(format!("/proc/{pid}/status")).ok()?;
            let kb = status.lines().find_map(|l| l.strip_prefix("VmRSS:"))?.trim().trim_end_matches("kB").trim().parse::<u64>().ok()?;
            Some((pid, ticks, kb * 1024))
        })
        .collect()
}

/// Whether a run fits in what is left of Claude's 5-hour and weekly
/// windows (`used`, 0–1), if it takes what the last one did (`last`,
/// unknown: nothing more); why not, if it does not.
pub fn fits(used: (f64, f64), last: Option<(f64, f64)>) -> Result<(), String> {
    let need = last.unwrap_or_default();
    for (name, used, need) in [("5-hour", used.0, need.0), ("weekly", used.1, need.1)] {
        if used >= 1. || used + need > 1. {
            return Err(format!("the {name} window is {:.0}% used and the last run took {:.0}%", used * 100., need * 100.));
        }
    }
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RunStatus {
    Running,
    Done,
    /// It ended on an error, or the message could not be sent.
    Failed,
    /// The chat was still working on the run before.
    Skipped,
    /// The drawer stopped while it ran.
    Lost,
    /// Never sent: Claude's windows had too little left for it, at every try.
    NoTokens,
}

/// How many runs a chat keeps, the oldest dropped first: a month of hourly ones.
pub const RUNS: usize = 750;

/// A chat's runs as saved: one still running when the drawer stopped never
/// ends now, so it was lost.
pub fn restored<'de, D: serde::Deserializer<'de>>(saved: D) -> Result<Vec<Run>, D::Error> {
    let mut runs = Vec::<Run>::deserialize(saved)?;
    for run in runs.iter_mut().filter(|r| r.status == RunStatus::Running) {
        run.status = RunStatus::Lost;
    }
    Ok(runs)
}

/// Ready-made times, for the card that sets a schedule: label, cron.
pub const PRESETS: [(&str, &str); 5] = [
    ("Every hour", "0 * * * *"),
    ("Every morning", "0 9 * * *"),
    ("Weekdays 9:00", "0 9 * * 1-5"),
    ("Mondays 9:00", "0 9 * * 1"),
    ("1st of the month", "0 9 1 * *"),
];

/// How far back a missed time is still made up.
const CATCH_UP: u64 = 24 * 3600;

/// What a cron line allows, field by field, as bit sets.
struct Cron {
    minute: u64,
    hour: u64,
    dom: u64,
    month: u64,
    dow: u64,
    /// Day of the month and of the week both given: either will do, as in cron.
    either: bool,
}

/// A local time, as cron reads it.
#[derive(Debug, PartialEq)]
struct Local {
    minute: u32,
    hour: u32,
    day: u32,
    month: u32,
    weekday: u32,
}

/// Whether `cron` is a cron line this understands; why not, if not.
pub fn check(cron: &str) -> Result<(), String> {
    parse(cron).map(|_| ())
}

fn parse(cron: &str) -> Result<Cron, String> {
    let line = match cron.trim() {
        "@hourly" => "0 * * * *",
        "@daily" | "@midnight" => "0 0 * * *",
        "@weekly" => "0 0 * * 0",
        "@monthly" => "0 0 1 * *",
        "@yearly" | "@annually" => "0 0 1 1 *",
        line => line,
    };
    let fields: Vec<&str> = line.split_whitespace().collect();
    let [minute, hour, dom, month, dow] = fields[..] else {
        return Err(format!("{cron:?} has {} fields; cron has 5: minute hour day month weekday", fields.len()));
    };
    const MONTHS: [&str; 12] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
    const DAYS: [&str; 7] = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
    let mut dow = field(dow, 0, 7, &DAYS, 0)?;
    // 7 is Sunday too.
    if dow & 1 << 7 != 0 {
        dow |= 1;
    }
    Ok(Cron {
        minute: field(minute, 0, 59, &[], 0)?,
        hour: field(hour, 0, 23, &[], 0)?,
        dom: field(dom, 1, 31, &[], 0)?,
        month: field(month, 1, 12, &MONTHS, 1)?,
        dow,
        either: dom != "*" && fields[4] != "*",
    })
}

/// One field as a bit set: lists of `*`, `n`, `a-b`, each with an optional `/step`.
fn field(text: &str, min: u32, max: u32, names: &[&str], first: u32) -> Result<u64, String> {
    let value = |v: &str| -> Result<u32, String> {
        let lower = v.to_ascii_lowercase();
        let n = names.iter().position(|n| *n == lower).map(|i| i as u32 + first).or_else(|| v.parse().ok());
        n.filter(|n| (min..=max).contains(n)).ok_or_else(|| format!("{v:?} is not between {min} and {max}"))
    };
    let mut bits = 0;
    for part in text.split(',') {
        let (range, step) = match part.split_once('/') {
            Some((range, step)) => (range, step.parse::<u32>().ok().filter(|s| *s > 0).ok_or(format!("bad step in {part:?}"))?),
            None => (part, 1),
        };
        let (from, to) = match range {
            "*" => (min, max),
            _ => match range.split_once('-') {
                Some((a, b)) => (value(a)?, value(b)?),
                // `5/15` runs from 5 to the end, as cron has it.
                None if step > 1 => (value(range)?, max),
                None => (value(range)?, value(range)?),
            },
        };
        if from > to {
            return Err(format!("{range:?} runs backwards"));
        }
        for n in (from..=to).step_by(step as usize) {
            bits |= 1 << n;
        }
    }
    Ok(bits)
}

impl Cron {
    fn matches(&self, t: &Local) -> bool {
        let has = |set: u64, n: u32| set & 1 << n != 0;
        let day = if self.either { has(self.dom, t.day) || has(self.dow, t.weekday) } else { has(self.dom, t.day) && has(self.dow, t.weekday) };
        has(self.minute, t.minute) && has(self.hour, t.hour) && has(self.month, t.month) && day
    }
}

/// Unix seconds as a local time, `offset` seconds east of UTC.
fn local(secs: u64, offset: i64) -> Local {
    let secs = secs as i64 + offset;
    let days = secs.div_euclid(86400);
    let of_day = secs.rem_euclid(86400);
    // Howard Hinnant's days-to-civil.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    Local {
        minute: (of_day / 60 % 60) as u32,
        hour: (of_day / 3600) as u32,
        day,
        month,
        // 1970-01-01 was a Thursday.
        weekday: (days + 4).rem_euclid(7) as u32,
    }
}

pub fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

/// The local time's offset from UTC, in seconds, as `date` knows it (the
/// zone and its summer time); 0 if it cannot say.
pub fn offset() -> i64 {
    let out = std::process::Command::new("date").arg("+%z").output();
    let text = out.map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()).unwrap_or_default();
    let (sign, digits) = match text.split_at_checked(1) {
        Some(("-", d)) => (-1, d),
        Some((_, d)) => (1, d),
        None => return 0,
    };
    let (h, m) = (digits.get(..2).and_then(|h| h.parse::<i64>().ok()), digits.get(2..4).and_then(|m| m.parse::<i64>().ok()));
    h.zip(m).map_or(0, |(h, m)| sign * (h * 3600 + m * 60))
}

impl Schedule {
    /// Whether a time it gives came after `since` and up to `now`, within the last day.
    pub fn due(&self, now: u64, offset: i64) -> bool {
        let Ok(cron) = parse(&self.cron) else { return false };
        let from = self.since.max(now.saturating_sub(CATCH_UP)) / 60 + 1;
        !self.paused && (from..=now / 60).any(|minute| cron.matches(&local(minute * 60, offset)))
    }

    /// The next time it runs, within a week and a day (Unix seconds).
    pub fn next(&self, now: u64, offset: i64) -> Option<u64> {
        let cron = parse(&self.cron).ok()?;
        (now / 60 + 1..now / 60 + 8 * 1440).find(|m| cron.matches(&local(m * 60, offset))).map(|m| m * 60)
    }
}

/// A time as "today 9:00", "tomorrow 9:00", "yesterday 9:00", "Mon 9:00"
/// within a week, or "Dec 3 9:00" before that.
pub fn when(at: u64, now: u64, offset: i64) -> String {
    let t = local(at, offset);
    let day = (at as i64 + offset).div_euclid(86400) - (now as i64 + offset).div_euclid(86400);
    let day = match day {
        0 => "today".to_string(),
        1 => "tomorrow".to_string(),
        -1 => "yesterday".to_string(),
        d if d < -6 => {
            let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][t.month as usize - 1];
            format!("{month} {}", t.day)
        }
        _ => ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][t.weekday as usize].to_string(),
    };
    format!("{day} {}:{:02}", t.hour, t.minute)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_time_from_unix_seconds() {
        // 2026-12-17 13:05 UTC, a Thursday; 08:05 in Toronto (UTC-5).
        let at = 1_797_512_700;
        assert_eq!(local(at, 0), Local { minute: 5, hour: 13, day: 17, month: 12, weekday: 4 });
        assert_eq!(local(at, -5 * 3600), Local { minute: 5, hour: 8, day: 17, month: 12, weekday: 4 });
        // 2024-02-29, a Thursday, and a New Year's Eve night across the offset.
        assert_eq!(local(1_709_208_000, 0), Local { minute: 0, hour: 12, day: 29, month: 2, weekday: 4 });
        assert_eq!(local(1_798_765_200, -5 * 3600), Local { minute: 0, hour: 20, day: 31, month: 12, weekday: 4 });
    }

    #[test]
    fn cron_lines() {
        let at = |cron: &str, t: Local| parse(cron).unwrap().matches(&t);
        let thu9 = || Local { minute: 0, hour: 9, day: 17, month: 12, weekday: 4 };
        assert!(at("0 9 * * 1-5", thu9()));
        assert!(!at("0 9 * * sat,sun", thu9()));
        assert!(at("*/15 8-10 * dec thu", thu9()));
        assert!(at("@daily", Local { hour: 0, ..thu9() }));
        // Day of the month or of the week, when both are given.
        assert!(at("0 9 1 * 4", thu9()));
        assert!(!at("0 9 1 * 5", thu9()));
        assert!(at("0 9 * * 7", Local { weekday: 0, ..thu9() }));
        assert!(at("5/20 * * * *", Local { minute: 45, ..thu9() }));
        for bad in ["0 9 * *", "61 * * * *", "0 9 * * 1-", "0 9 5-1 * *", "*/0 * * * *", "0 9 * * funday"] {
            assert!(check(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn due_once_for_a_missed_time_and_next() {
        let nine = 1_797_516_000; // 14:00 UTC on Thu 2026-12-17: 9:00 in Toronto
        let toronto = -5 * 3600;
        let s = Schedule { cron: "0 9 * * 1-5".into(), text: "hi".into(), paused: false, since: nine - 3600 };
        assert!(!s.due(nine - 60, toronto));
        assert!(s.due(nine, toronto));
        // Asleep at 9:00, awake at 11:00: it still runs, once.
        assert!(s.due(nine + 7200, toronto));
        assert!(!Schedule { since: nine, ..s.clone() }.due(nine + 7200, toronto));
        assert!(!Schedule { paused: true, ..s.clone() }.due(nine, toronto));
        // Missed by more than a day: not made up.
        let mondays = Schedule { cron: "0 9 * * mon".into(), since: nine - 4 * 86400, ..s.clone() };
        assert!(!mondays.due(nine, toronto));
        assert_eq!(s.next(nine, toronto), Some(nine + 86400));
        assert_eq!(when(nine + 86400, nine, toronto), "tomorrow 9:00");
        // Friday 9:00 is next, then Monday.
        assert_eq!(when(s.next(nine + 86400, toronto).unwrap(), nine + 86400, toronto), "Mon 9:00");
        // Past runs, on the schedules page.
        assert_eq!(when(nine - 86400, nine, toronto), "yesterday 9:00");
        assert_eq!(when(nine - 14 * 86400, nine, toronto), "Dec 3 9:00");
    }

    #[test]
    fn a_run_fits_if_the_last_one_would() {
        assert!(fits((0.5, 0.2), Some((0.3, 0.05))).is_ok());
        assert_eq!(fits((0.8, 0.2), Some((0.3, 0.05))).unwrap_err(), "the 5-hour window is 80% used and the last run took 30%");
        assert!(fits((0.5, 0.98), Some((0.1, 0.05))).unwrap_err().starts_with("the weekly window"));
        // Nothing known of the last run: only a full window stops it.
        assert!(fits((0.99, 0.5), None).is_ok());
        assert!(fits((1.0, 0.5), None).is_err());
    }

    #[test]
    fn a_runs_load_counts_from_its_start() {
        let mut load = Load::default();
        load.sample(&[(1, 500, 100)], true);
        // The agent worked 2 s, and a tool it started 1.5 s before it ended.
        load.sample(&[(1, 700, 300), (2, 150, 200)], false);
        load.sample(&[(1, 700, 100)], false);
        assert_eq!((load.cpu, load.peak), (3.5, 500));
        assert_eq!(Load { cpu: 12.34, peak: 3 << 29, ..Load::default() }.text().as_deref(), Some("CPU 12.3s · 1.5 GB"));
        assert_eq!(Load::default().text(), None);
    }
}
