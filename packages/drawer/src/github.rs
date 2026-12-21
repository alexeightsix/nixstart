//! A GitHub pull request as a list (`github {pr}`, SPEC 3.4a): `drawer gh-pr
//! owner/repo#N`, the shared widget's command, prints its rows from the `gh` CLI.

use std::process::Command;

use serde_json::Value;

/// `owner/repo#N`, or a pull request's URL, as (`owner/repo`, N). Only names
/// GitHub allows: the repo goes into the widget's shell command.
pub fn pr(text: &str) -> Option<(String, u64)> {
    let text = text.trim();
    let bare = text.strip_prefix("https://").or_else(|| text.strip_prefix("http://")).unwrap_or(text);
    let (repo, number) = match bare.strip_prefix("github.com/") {
        Some(path) => {
            let mut parts = path.split('/');
            let (owner, name) = (parts.next()?, parts.next()?);
            (parts.next()? == "pull").then_some(())?;
            (format!("{owner}/{name}"), parts.next()?.split(['#', '?']).next()?)
        }
        None => {
            let (repo, number) = text.split_once('#')?;
            (repo.to_string(), number)
        }
    };
    let name = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_alphanumeric() || "-_.".contains(c));
    let (owner, rest) = repo.split_once('/')?;
    (name(owner) && name(rest)).then_some(())?;
    Some((repo, number.parse().ok().filter(|n| *n > 0)?))
}

/// The widget's id, title and command for a pull request.
pub fn widget(repo: &str, number: u64) -> (String, String, String) {
    (format!("gh:{repo}#{number}"), format!("{repo}#{number}"), format!("drawer gh-pr '{repo}#{number}'"))
}

/// `drawer gh-pr <pr>`: prints the list, or one row saying what went wrong.
pub fn main(args: &[String]) -> i32 {
    let Some((repo, number)) = args.first().and_then(|a| pr(a)) else {
        println!("[!] Not a pull request | owner/repo#N or its URL");
        return 0;
    };
    let gh = |args: &[&str]| Command::new("gh").args(args).output();
    let fields = "title,state,url,commits,comments,reviews,statusCheckRollup";
    let view = match gh(&["pr", "view", &number.to_string(), "-R", &repo, "--json", fields]) {
        Err(_) => {
            println!("[!] gh is not installed | the GitHub CLI, on PATH");
            return 0;
        }
        Ok(out) if !out.status.success() => {
            println!("{}", failure(&String::from_utf8_lossy(&out.stderr), &repo, number));
            return 0;
        }
        Ok(out) => serde_json::from_slice(&out.stdout).unwrap_or(Value::Null),
    };
    // --paginate prints one array per page, back to back.
    let review_comments: Vec<Value> = gh(&["api", "--paginate", &format!("repos/{repo}/pulls/{number}/comments")])
        .map(|out| serde_json::Deserializer::from_slice(&out.stdout).into_iter::<Value>().flatten().flat_map(array).collect())
        .unwrap_or_default();
    print!("{}", rows(&view, &review_comments));
    0
}

/// The row for a `gh` that failed, from what it said.
fn failure(said: &str, repo: &str, number: u64) -> String {
    let said = said.lines().map(str::trim).find(|l| !l.is_empty()).unwrap_or("gh failed").replace('|', "¦");
    if said.contains("auth login") || said.contains("not logged") {
        "[!] gh is not logged in | run gh auth login".into()
    } else if said.contains("Could not resolve") || said.contains("Not Found") {
        format!("[!] {repo}#{number} not found | {said}")
    } else {
        format!("[!] gh failed | {said}")
    }
}

fn array(value: Value) -> Vec<Value> {
    match value {
        Value::Array(items) => items,
        _ => Vec::new(),
    }
}

fn text<'a>(value: &'a Value, path: &str) -> &'a str {
    value.pointer(path).and_then(Value::as_str).unwrap_or("")
}

/// A body's first line that has text, short, and safe in a line of the list.
fn first_line(body: &str) -> String {
    let line = body.lines().map(str::trim).find(|l| !l.is_empty()).unwrap_or("");
    line.chars().take(100).collect::<String>().replace('|', "¦")
}

/// The list: the pull request pinned first, its commits, then its comments,
/// reviews and review comments, oldest first.
fn rows(view: &Value, review_comments: &[Value]) -> String {
    let url = text(view, "/url");
    let empty = Vec::new();
    let list = |key: &str| view.get(key).and_then(Value::as_array).unwrap_or(&empty);
    let (mut passed, mut failed, mut running) = (0, 0, 0);
    for check in list("statusCheckRollup") {
        // A check run has a status and a conclusion; a commit status, a state.
        let result = Some(text(check, "/conclusion")).filter(|c| !c.is_empty()).unwrap_or(text(check, "/state"));
        match result {
            _ if !matches!(text(check, "/status"), "" | "COMPLETED") => running += 1,
            "" | "PENDING" | "EXPECTED" => running += 1,
            "SUCCESS" | "NEUTRAL" | "SKIPPED" => passed += 1,
            _ => failed += 1,
        }
    }
    let state = text(view, "/state");
    let mark = match state {
        "MERGED" => "[x] ",
        "CLOSED" => "",
        _ if failed > 0 => "[!] ",
        _ if running > 0 => "[~] ",
        _ => "[ ] ",
    };
    let checks = match (passed, failed, running) {
        (0, 0, 0) => "no checks".to_string(),
        _ => [(passed, "passed"), (failed, "failed"), (running, "running")]
            .iter()
            .filter(|(n, _)| *n > 0)
            .map(|(n, what)| format!("{n} {what}"))
            .collect::<Vec<_>>()
            .join(", "),
    };
    let number = url.rsplit('/').next().unwrap_or("");
    let title = first_line(text(view, "/title"));
    let mut out = format!("{mark}#{number} {title} | {} · checks: {checks} | {url} | pinned\n", state.to_lowercase());
    for commit in list("commits") {
        let oid = text(commit, "/oid");
        let author = Some(text(commit, "/authors/0/login")).filter(|a| !a.is_empty()).unwrap_or(text(commit, "/authors/0/name"));
        let line = first_line(text(commit, "/messageHeadline"));
        let at = text(commit, "/committedDate");
        out += &format!("{} {line} | {author} | @{at} | {url}/commits/{oid}\n", oid.get(..7).unwrap_or(oid));
    }
    // (when, line), sorted: ISO times in UTC sort as text.
    let mut said: Vec<(&str, String)> = Vec::new();
    for c in list("comments") {
        let link = Some(text(c, "/url")).filter(|l| !l.is_empty()).unwrap_or(url);
        let at = text(c, "/createdAt");
        said.push((at, format!("{}: {} | comment | @{at} | {link}", text(c, "/author/login"), first_line(text(c, "/body")))));
    }
    for r in list("reviews") {
        let (body, state) = (first_line(text(r, "/body")), text(r, "/state").to_lowercase().replace('_', " "));
        // An empty "commented" review only holds review comments, listed below.
        if body.is_empty() && state == "commented" {
            continue;
        }
        let body = if body.is_empty() { state.clone() } else { body };
        let at = text(r, "/submittedAt");
        said.push((at, format!("{}: {body} | review, {state} | @{at} | {url}", text(r, "/author/login"))));
    }
    for c in review_comments {
        let at = text(c, "/created_at");
        let (who, body, path) = (text(c, "/user/login"), first_line(text(c, "/body")), text(c, "/path"));
        said.push((at, format!("{who}: {body} | on {path} | @{at} | {}", text(c, "/html_url"))));
    }
    said.sort_by(|a, b| a.0.cmp(b.0));
    for (_, line) in said {
        out += &line;
        out.push('\n');
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn reads_a_pull_request() {
        let want = Some(("o/r".to_string(), 12));
        assert_eq!(pr("o/r#12"), want);
        assert_eq!(pr(" https://github.com/o/r/pull/12/files#diff "), want);
        assert_eq!(pr("github.com/o/r/pull/12"), want);
        assert_eq!(pr("o/r"), None);
        assert_eq!(pr("o/r#0"), None);
        assert_eq!(pr("https://github.com/o/r/issues/12"), None);
        // It goes into a shell command.
        assert_eq!(pr("o/r';rm -rf ~;'#1"), None);
        assert_eq!(widget("o/r", 12).2, "drawer gh-pr 'o/r#12'");
    }

    #[test]
    fn lists_the_pull_request() {
        let view = json!({
            "title": "Fix | login", "state": "OPEN", "url": "https://github.com/o/r/pull/12",
            "statusCheckRollup": [
                {"status": "COMPLETED", "conclusion": "SUCCESS"},
                {"status": "IN_PROGRESS", "conclusion": ""},
                {"state": "FAILURE"},
            ],
            "commits": [{"oid": "abcdef0123", "messageHeadline": "Fix it", "authors": [{"login": "", "name": "Ann"}], "committedDate": "2026-12-01T10:00:00Z"}],
            "comments": [{"author": {"login": "bo"}, "body": "\nLooks good\nmore", "createdAt": "2026-12-03T00:00:00Z", "url": "https://github.com/o/r/pull/12#issuecomment-1"}],
            "reviews": [
                {"author": {"login": "cy"}, "body": "", "state": "APPROVED", "submittedAt": "2026-12-02T00:00:00Z"},
                {"author": {"login": "cy"}, "body": "", "state": "COMMENTED", "submittedAt": "2026-12-02T00:00:00Z"},
            ],
        });
        let review = [json!({"user": {"login": "di"}, "body": "Typo", "path": "a.rs", "created_at": "2026-12-04T00:00:00Z", "html_url": "https://github.com/o/r/pull/12#discussion_r1"})];
        let lines: Vec<String> = rows(&view, &review).lines().map(String::from).collect();
        assert_eq!(lines, [
            "[!] #12 Fix ¦ login | open · checks: 1 passed, 1 failed, 1 running | https://github.com/o/r/pull/12 | pinned",
            "abcdef0 Fix it | Ann | @2026-12-01T10:00:00Z | https://github.com/o/r/pull/12/commits/abcdef0123",
            "cy: approved | review, approved | @2026-12-02T00:00:00Z | https://github.com/o/r/pull/12",
            "bo: Looks good | comment | @2026-12-03T00:00:00Z | https://github.com/o/r/pull/12#issuecomment-1",
            "di: Typo | on a.rs | @2026-12-04T00:00:00Z | https://github.com/o/r/pull/12#discussion_r1",
        ]);
        // Each reads back as the widget's line format.
        let read = crate::widget::read(&lines.join("\n"), &[], false);
        assert_eq!(read.pinned, ["#12 Fix ¦ login"]);
        assert_eq!(read.items[1].click.as_deref(), Some("https://github.com/o/r/pull/12/commits/abcdef0123"));
    }

    #[test]
    fn says_what_went_wrong() {
        assert_eq!(failure("To get started with GitHub CLI, please run:  gh auth login", "o/r", 1), "[!] gh is not logged in | run gh auth login");
        assert!(failure("GraphQL: Could not resolve to a PullRequest with the number of 9.", "o/r", 9).starts_with("[!] o/r#9 not found | "));
    }
}
