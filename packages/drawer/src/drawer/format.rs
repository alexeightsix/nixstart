//! Numbers, times and names as the drawer writes them.

use std::{path::Path, time::SystemTime};

/// "claude-opus-5-5" as "Opus 5.5", "gpt-6.3-astra" as "GPT-6.3 Astra".
pub(super) fn model_name(model: &str) -> String {
    if let Some(model) = model.strip_prefix("gpt-") {
        let words = model.split('-').enumerate().map(|(i, w)| if i > 0 { w.get(..1).unwrap_or("").to_uppercase() + w.get(1..).unwrap_or("") } else { w.into() });
        return format!("GPT-{}", words.collect::<Vec<_>>().join(" "));
    }
    let parts: Vec<&str> = model.trim_start_matches("claude-").split('-').collect();
    let (version, name): (Vec<&str>, Vec<&str>) = parts.iter().partition(|p| p.chars().all(|c| c.is_ascii_digit()));
    let mut name = name.join(" ");
    if let Some(first) = name.get(..1) {
        name = first.to_uppercase() + &name[1..];
    }
    if version.is_empty() { name } else { format!("{name} {}", version.join(".")) }
}

/// A token count, short: 950, 12.3k, 1M.
pub(super) fn tokens(n: u64) -> String {
    match n {
        n if n >= 1_000_000_000 => format!("{}B", trim(n as f64 / 1e9)),
        n if n >= 1_000_000 => format!("{}M", trim(n as f64 / 1e6)),
        n if n >= 1_000 => format!("{}k", trim(n as f64 / 1e3)),
        n => n.to_string(),
    }
}

/// One decimal, dropped when it is zero or the number is large.
fn trim(x: f64) -> String {
    if x >= 100. || (x.fract() * 10.).round() == 0. || (x.fract() * 10.).round() == 10. {
        format!("{}", x.round())
    } else {
        format!("{x:.1}")
    }
}

/// "1 message", "3 messages".
pub(super) fn count(n: usize, noun: &str) -> String {
    format!("{n} {noun}{}", if n == 1 { "" } else { "s" })
}

/// How long ago, roughly: "just now", "5m ago", "3h ago", "2d ago".
pub(super) fn ago(when: SystemTime) -> String {
    match age(when).as_str() {
        "now" => "just now".into(),
        age => format!("{age} ago"),
    }
}

/// The same for a narrow list: "now", "5m", "3h", "2d".
pub(super) fn age(when: SystemTime) -> String {
    match when.elapsed().map_or(0, |d| d.as_secs()) {
        s if s < 60 => "now".into(),
        s if s < 3600 => format!("{}m", s / 60),
        s if s < 86400 => format!("{}h", s / 3600),
        s => format!("{}d", s / 86400),
    }
}

/// `path` with the home folder as "~".
pub(super) fn tilde(path: &Path) -> String {
    let home = std::env::var("HOME").unwrap_or_default();
    path.display().to_string().replacen(&home, "~", 1)
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    #[test]
    fn counts_and_ages_read_naturally() {
        assert_eq!(count(1, "message"), "1 message");
        assert_eq!(count(3, "message"), "3 messages");
        assert_eq!(ago(SystemTime::now()), "just now");
        let two_hours = SystemTime::now() - Duration::from_secs(7300);
        assert_eq!(ago(two_hours), "2h ago");
    }

    #[test]
    fn models_and_tokens_read_short() {
        assert_eq!(model_name("claude-opus-5-5"), "Opus 5.5");
        assert_eq!(model_name("claude-haiku-5-5"), "Haiku 5.5");
        assert_eq!(model_name("gpt-6.3-astra"), "GPT-6.3 Astra");
        assert_eq!(model_name("gpt-5.5"), "GPT-5.5");
        assert_eq!(tokens(950), "950");
        assert_eq!(tokens(33_700), "33.7k");
        assert_eq!(tokens(1_000_000), "1M");
        assert_eq!(tokens(2_795_000_000), "2.8B");
        assert_eq!(tokens(200_000), "200k");
    }
}
