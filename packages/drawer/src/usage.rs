//! What both agents have used, read from the records they keep themselves:
//! Claude Code's transcripts (~/.claude/projects) and Codex's
//! (~/.codex/sessions). So it counts terminal sessions too, not only the
//! drawer's. Reads only files changed in the last `DAYS`; takes a second or
//! two on a year of work, so call it off the UI thread.

use std::{
    collections::{BTreeMap, HashMap},
    fs::File,
    io::{BufRead, BufReader},
    path::{Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use serde::Serialize;
use serde_json::Value;

use crate::agent::Agent;

/// How many days it goes back, today included.
pub const DAYS: i64 = 30;

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
pub struct Tokens {
    /// Read for the first time (written to the cache or not).
    pub input: u64,
    /// Read again from the prompt cache, at a tenth of the price or so.
    pub cached: u64,
    pub output: u64,
}

impl Tokens {
    /// What is new in each request. The cache is left out: every request
    /// reads the whole conversation again, which would drown the rest.
    pub fn fresh(&self) -> u64 {
        self.input + self.output
    }

    pub fn add(&mut self, other: Tokens) {
        self.input += other.input;
        self.cached += other.cached;
        self.output += other.output;
    }
}

/// One of a subscription's usage windows.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Window {
    /// How long it is, in minutes.
    pub minutes: u64,
    /// How much is used, 0 to 1.
    pub used: f64,
    /// When it starts over, in Unix seconds.
    pub resets: Option<u64>,
}

#[derive(Clone, Debug, Default, Serialize)]
pub struct Usage {
    /// By day (days since the epoch, local time), agent and model.
    #[serde(serialize_with = "rows")]
    pub by_day: BTreeMap<(i64, Agent, String), Tokens>,
    pub today: i64,
    /// Codex's limits as of its last turn, and when that was.
    pub codex_limits: Vec<Window>,
    pub codex_limits_at: u64,
}

fn rows<S: serde::Serializer>(by_day: &BTreeMap<(i64, Agent, String), Tokens>, s: S) -> Result<S::Ok, S::Error> {
    s.collect_seq(by_day.iter().map(|((day, agent, model), tokens)| {
        serde_json::json!({ "date": date(*day), "agent": agent, "model": model, "tokens": tokens })
    }))
}

impl Usage {
    /// `agent`'s tokens (both agents' for None) in the last `days`, today included.
    pub fn total(&self, agent: Option<Agent>, days: i64) -> Tokens {
        let mut sum = Tokens::default();
        for ((day, a, _), tokens) in &self.by_day {
            if *day > self.today - days && agent.is_none_or(|agent| agent == *a) {
                sum.add(*tokens);
            }
        }
        sum
    }

    /// `agent`'s new tokens on `day`.
    pub fn on(&self, agent: Agent, day: i64) -> u64 {
        self.by_day.iter().filter(|((d, a, _), _)| *d == day && *a == agent).map(|(_, t)| t.fresh()).sum()
    }

    /// Every model used, the most used first.
    pub fn models(&self) -> Vec<(Agent, String, Tokens)> {
        let mut sums: BTreeMap<(Agent, &str), Tokens> = BTreeMap::new();
        for ((_, agent, model), tokens) in &self.by_day {
            sums.entry((*agent, model)).or_default().add(*tokens);
        }
        let mut models: Vec<_> = sums.into_iter().map(|((agent, model), tokens)| (agent, model.to_string(), tokens)).collect();
        models.sort_by_key(|(_, _, t)| std::cmp::Reverse(t.fresh()));
        models
    }
}

/// Reads both agents' records.
pub fn read() -> Usage {
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
    let folder = |var: &str, default: &str| std::env::var_os(var).map_or_else(|| home.join(default), PathBuf::from);
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs()) as i64;
    let offset = utc_offset();
    let mut usage = Usage { today: (now + offset).div_euclid(86400), ..Default::default() };
    let first = usage.today - DAYS + 1;
    // A message is written again as it grows, and again in a forked or resumed session: counted once.
    let mut messages: HashMap<String, (i64, String, Tokens)> = HashMap::new();
    each_line(&folder("CLAUDE_CONFIG_DIR", ".claude").join("projects"), &["\"usage\"", "\"assistant\""], |_, line| {
        if let Some((id, at, model, tokens)) = claude(&line) {
            messages.insert(id, ((at + offset).div_euclid(86400), model, tokens));
        }
    });
    for (day, model, tokens) in messages.into_values().filter(|(day, ..)| *day >= first) {
        usage.by_day.entry((day, Agent::Claude, model)).or_default().add(tokens);
    }
    // Codex reports its session's total so far, after the model of the turn.
    let mut sessions: HashMap<PathBuf, (String, Tokens)> = HashMap::new();
    each_line(&folder("CODEX_HOME", ".codex").join("sessions"), &["\"token_count\"", "\"turn_context\""], |file, line| {
        let payload = &line["payload"];
        let (model, before) = sessions.entry(file.to_path_buf()).or_insert_with(|| ("unknown".into(), Tokens::default()));
        if line["type"] == "turn_context" {
            *model = payload["model"].as_str().unwrap_or("unknown").to_string();
            return;
        }
        let Some(at) = line["timestamp"].as_str().and_then(epoch) else { return };
        if let Some(total) = codex(payload) {
            let new = Tokens {
                input: total.input.saturating_sub(before.input),
                cached: total.cached.saturating_sub(before.cached),
                output: total.output.saturating_sub(before.output),
            };
            *before = total;
            let day = (at + offset).div_euclid(86400);
            if day >= first && new != Tokens::default() {
                usage.by_day.entry((day, Agent::Codex, model.clone())).or_default().add(new);
            }
        }
        let windows = windows(&payload["rate_limits"]);
        if !windows.is_empty() && at as u64 >= usage.codex_limits_at {
            (usage.codex_limits, usage.codex_limits_at) = (windows, at as u64);
        }
    });
    usage
}

/// A line of Claude Code's: the message's id, when, its model and tokens.
fn claude(line: &Value) -> Option<(String, i64, String, Tokens)> {
    let message = &line["message"];
    let usage = message["usage"].as_object()?;
    let model = message["model"].as_str().filter(|m| *m != "<synthetic>")?;
    let n = |key: &str| usage.get(key).and_then(Value::as_u64).unwrap_or(0);
    let tokens = Tokens {
        input: n("input_tokens") + n("cache_creation_input_tokens"),
        cached: n("cache_read_input_tokens"),
        output: n("output_tokens"),
    };
    Some((message["id"].as_str()?.to_string(), epoch(line["timestamp"].as_str()?)?, model.to_string(), tokens))
}

/// The total so far in a `token_count` of Codex's, whose input includes the cached part.
fn codex(payload: &Value) -> Option<Tokens> {
    let total = payload["info"]["total_token_usage"].as_object()?;
    let n = |key: &str| total.get(key).and_then(Value::as_u64).unwrap_or(0);
    let cached = n("cached_input_tokens");
    Some(Tokens { input: n("input_tokens").saturating_sub(cached), cached, output: n("output_tokens") })
}

fn windows(limits: &Value) -> Vec<Window> {
    ["primary", "secondary"]
        .iter()
        .filter_map(|which| {
            let w = &limits[which];
            Some(Window {
                minutes: w["window_minutes"].as_u64()?,
                used: w["used_percent"].as_f64()? / 100.,
                resets: w["resets_at"].as_u64(),
            })
        })
        .collect()
}

/// Calls `f` with each JSON line holding one of `words`, in the .jsonl files
/// under `dir` changed in the last `DAYS`.
fn each_line(dir: &Path, words: &[&str], mut f: impl FnMut(&Path, Value)) {
    let since = SystemTime::now() - Duration::from_secs(DAYS as u64 * 86400);
    let mut dirs = vec![dir.to_path_buf()];
    while let Some(dir) = dirs.pop() {
        for entry in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
            let (path, Ok(meta)) = (entry.path(), entry.metadata()) else { continue };
            if meta.is_dir() {
                dirs.push(path);
            } else if path.extension().is_some_and(|e| e == "jsonl") && meta.modified().is_ok_and(|at| at >= since) {
                let Ok(file) = File::open(&path) else { continue };
                // A line being written, or cut short, is skipped.
                for line in BufReader::new(file).lines().map_while(Result::ok) {
                    if words.iter().any(|w| line.contains(w)) && let Ok(line) = serde_json::from_str(&line) {
                        f(&path, line);
                    }
                }
            }
        }
    }
}

/// How far local time is ahead of UTC, in seconds.
// shortcut: today's offset for every day, so an hour around midnight can land on
// the wrong day across a clock change; read the zone's rules if that matters.
fn utc_offset() -> i64 {
    let out = std::process::Command::new("date").arg("+%z").output();
    let text = out.map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()).unwrap_or_default();
    offset(&text).unwrap_or(0)
}

/// "-0530" in seconds.
fn offset(text: &str) -> Option<i64> {
    let n: i64 = text.parse().ok()?;
    Some((n / 100) * 3600 + (n % 100) * 60)
}

/// "2026-12-16T21:05:33.017Z" in Unix seconds.
fn epoch(text: &str) -> Option<i64> {
    let n = |range: std::ops::Range<usize>| text.get(range)?.parse::<i64>().ok();
    let (year, month, day) = (n(0..4)?, n(5..7)?, n(8..10)?);
    // Days from the civil date (Howard Hinnant's algorithm).
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
    let days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
    Some(days * 86400 + n(11..13)? * 3600 + n(14..16)? * 60 + n(17..19)?)
}

/// A day since the epoch as "2026-12-16".
pub fn date(day: i64) -> String {
    let z = day + 719468;
    let era = z.div_euclid(146097);
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    format!("{:04}-{m:02}-{d:02}", yoe + era * 400 + i64::from(m <= 2))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dates_go_both_ways() {
        assert_eq!(epoch("1970-01-02T00:00:01.5Z"), Some(86401));
        for text in ["2024-02-29", "2026-12-16", "2027-01-01", "2000-03-01"] {
            assert_eq!(date(epoch(&format!("{text}T12:00:00Z")).unwrap() / 86400), text);
        }
        assert_eq!((offset("-0530"), offset("+0200")), (Some(-19800), Some(7200)));
        assert_eq!(epoch("soon"), None);
    }

    #[test]
    fn records_of_both_are_read() {
        let line = serde_json::json!({ "type": "assistant", "timestamp": "2026-12-07T15:37:47.022Z", "message": {
            "id": "m1", "model": "claude-opus-5-5",
            "usage": { "input_tokens": 2, "cache_creation_input_tokens": 100, "cache_read_input_tokens": 5000, "output_tokens": 646 } } });
        let (id, _, model, tokens) = claude(&line).unwrap();
        assert_eq!((id.as_str(), model.as_str()), ("m1", "claude-opus-5-5"));
        assert_eq!(tokens, Tokens { input: 102, cached: 5000, output: 646 });
        // Codex counts the cached part in its input.
        let payload = serde_json::json!({ "info": { "total_token_usage": { "input_tokens": 1000, "cached_input_tokens": 400, "output_tokens": 50 } },
            "rate_limits": { "primary": { "used_percent": 12.5, "window_minutes": 300, "resets_at": 9 }, "secondary": null } });
        assert_eq!(codex(&payload), Some(Tokens { input: 600, cached: 400, output: 50 }));
        assert_eq!(windows(&payload["rate_limits"]), [Window { minutes: 300, used: 0.125, resets: Some(9) }]);
    }

    #[test]
    fn totals_count_the_days_asked_for() {
        let t = |n| Tokens { input: n, cached: 1000, output: 0 };
        let by_day = [((10, Agent::Claude, "opus".to_string()), t(1)), ((10, Agent::Codex, "gpt".into()), t(2)), ((4, Agent::Claude, "opus".into()), t(4))];
        let usage = Usage { by_day: by_day.into(), today: 10, ..Default::default() };
        assert_eq!(usage.total(None, 1).fresh(), 3);
        assert_eq!(usage.total(Some(Agent::Claude), 7).fresh(), 5);
        assert_eq!(usage.total(Some(Agent::Claude), 6).fresh(), 1);
        assert_eq!(usage.models()[0].1, "opus");
        assert_eq!(usage.on(Agent::Codex, 10), 2);
    }
}
