//! Agent backend: one CLI subprocess per chat, spoken to over JSON lines.
//!
//! Only Claude Code (`claude -p` in stream-json mode) is implemented. Pi
//! (`pi --mode rpc`) would be a second `Backend` variant with its own
//! command line, message encoding and `parse_line`.

use serde_json::{Value, json};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::thread;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Backend {
    #[default]
    Claude,
}

#[derive(Clone, Debug)]
pub struct Options {
    pub backend: Backend,
    pub cwd: PathBuf,
    /// Session id from an earlier `Event::SessionStarted`, to continue that chat.
    pub resume: Option<String>,
    /// `manual` by default: reads, searches and read-only commands run on
    /// their own; anything else (edits, writes, other commands, sudo) asks,
    /// as `Event::Permission`, which `Session::answer` answers.
    /// `bypassPermissions` is unsafe: nothing would ever ask.
    pub permission_mode: String,
    /// `None` uses the CLI's configured model.
    pub model: Option<String>,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            backend: Backend::Claude,
            cwd: std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| "/".into()),
            resume: None,
            permission_mode: "manual".into(),
            model: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    /// Sent once per session; the id is what `Options::resume` takes.
    SessionStarted { id: String },
    /// A piece of the assistant's reply, to append to the current message.
    TextDelta(String),
    ToolUse { id: String, name: String, input_summary: String },
    ToolResult { id: String, summary: String, is_error: bool },
    /// The turn ended (finished, failed or interrupted), with what it used.
    /// The CLI's `total_cost_usd` is left out: it is a list-price estimate,
    /// not billed on a subscription.
    TurnDone { is_error: bool, usage: Option<Usage> },
    /// The agent asks to run a tool: answer with `Session::answer`, passing
    /// `input` back unchanged.
    Permission { request_id: String, tool_use_id: String, tool: String, summary: String, input: Value },
    Error(String),
    /// The process ended; carries its stderr if it wrote any.
    Exited { stderr: Option<String> },
}

/// What a turn used, from the `result` line.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Usage {
    pub model: String,
    /// Tokens in the context after the turn's last call, and its limit.
    pub context: u64,
    pub context_window: u64,
    /// Tokens read (cached or not) and written over the turn.
    pub input: u64,
    pub output: u64,
}

impl Usage {
    fn from_result(v: &Value) -> Option<Usage> {
        let n = |v: &Value, key: &str| v[key].as_u64().unwrap_or(0);
        let total = &v["usage"];
        let input = |u: &Value| n(u, "input_tokens") + n(u, "cache_read_input_tokens") + n(u, "cache_creation_input_tokens");
        let last = total["iterations"].as_array().and_then(|i| i.last()).unwrap_or(total);
        let (model, limits) = v["modelUsage"].as_object()?.iter().next()?;
        Some(Usage {
            model: model.clone(),
            context: input(last) + n(last, "output_tokens"),
            context_window: n(limits, "contextWindow"),
            input: input(total),
            output: n(total, "output_tokens"),
        })
    }
}

/// What Claude is told about where it runs.
const SYSTEM_PROMPT: &str = "You are running in a side drawer on the user's Linux desktop, not \
in a terminal. Every command that changes something is shown to the user to allow or deny \
first. There is no terminal for a sudo password: run elevated commands as `sudo -A ...`, \
which asks the user for their password in a dialog.";

pub struct Session {
    child: Child,
    stdin: ChildStdin,
    next_request: u64,
}

impl Session {
    pub fn start(opts: &Options) -> io::Result<(Session, Receiver<Event>)> {
        let Backend::Claude = opts.backend;
        let mut cmd = Command::new("claude");
        cmd.args(["-p", "--input-format", "stream-json", "--output-format", "stream-json"])
            // stream-json output requires --verbose; partial messages give text deltas.
            .args(["--verbose", "--include-partial-messages"])
            .args(["--permission-mode", &opts.permission_mode])
            // Permission prompts come to us over stdout instead of being denied.
            .args(["--permission-prompt-tool", "stdio", "--permission-prompts", "host"])
            .args(["--append-system-prompt", SYSTEM_PROMPT]);
        if let Some(id) = &opts.resume {
            cmd.args(["--resume", id]);
        }
        if let Some(model) = &opts.model {
            cmd.args(["--model", model]);
        }
        // With ANTHROPIC_API_KEY set the CLI bills the API key per token
        // instead of using the subscription login, so never pass it on.
        cmd.env_remove("ANTHROPIC_API_KEY")
            .current_dir(&opts.cwd)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        let mut child = cmd.spawn()?;
        let stdin = child.stdin.take().expect("piped stdin");
        let stdout = child.stdout.take().expect("piped stdout");
        let mut stderr = child.stderr.take().expect("piped stderr");
        let (tx, rx) = mpsc::channel();

        // Drained on its own thread so a chatty stderr cannot fill the pipe and stall the child.
        let stderr_thread = thread::spawn(move || {
            let mut s = String::new();
            let _ = stderr.read_to_string(&mut s);
            s
        });
        thread::spawn(move || {
            let mut session_id = None;
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                for event in parse_line(&line) {
                    // The CLI repeats its init message at the start of every turn.
                    if let Event::SessionStarted { id } = &event {
                        if session_id.as_ref() == Some(id) {
                            continue;
                        }
                        session_id = Some(id.clone());
                    }
                    if tx.send(event).is_err() {
                        return;
                    }
                }
            }
            let stderr = stderr_thread.join().unwrap_or_default();
            let stderr = Some(stderr.trim().to_string()).filter(|s| !s.is_empty());
            let _ = tx.send(Event::Exited { stderr });
        });

        Ok((Session { child, stdin, next_request: 0 }, rx))
    }

    /// Sends a user message. Images go inline as base64 image blocks; any
    /// other file (audio, PDFs, text) is listed by absolute path for Claude
    /// to open with its own tools.
    pub fn send(&mut self, text: &str, attachments: &[PathBuf]) -> io::Result<()> {
        let mut text = text.to_string();
        let mut images = Vec::new();
        for path in attachments {
            let path = std::path::absolute(path)?;
            match image_media_type(&path) {
                // shortcut: no resizing; the API rejects images over ~5 MB, which shows up as a turn error.
                Some(media_type) => images.push(json!({
                    "type": "image",
                    "source": { "type": "base64", "media_type": media_type, "data": base64(&std::fs::read(&path)?) },
                })),
                None => text.push_str(&format!("\n\nAttached file: {}", path.display())),
            }
        }
        let mut content = vec![json!({ "type": "text", "text": text })];
        content.extend(images);
        self.write(json!({ "type": "user", "message": { "role": "user", "content": content } }))
    }

    /// Stops the current turn; the session stays usable. The turn ends with
    /// `TurnDone { is_error: true, .. }`.
    pub fn interrupt(&mut self) -> io::Result<()> {
        self.next_request += 1;
        let id = format!("interrupt-{}", self.next_request);
        self.write(json!({ "type": "control_request", "request_id": id, "request": { "subtype": "interrupt" } }))
    }

    /// Answers an `Event::Permission`.
    pub fn answer(&mut self, request_id: &str, input: &Value, allow: bool) -> io::Result<()> {
        let response = if allow {
            json!({ "behavior": "allow", "updatedInput": input })
        } else {
            json!({ "behavior": "deny", "message": "The user denied this." })
        };
        self.write(json!({
            "type": "control_response",
            "response": { "subtype": "success", "request_id": request_id, "response": response },
        }))
    }

    fn write(&mut self, msg: Value) -> io::Result<()> {
        writeln!(self.stdin, "{msg}")?;
        self.stdin.flush()
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// Turns one stdout line of `claude --output-format stream-json` into events.
/// Unknown or uninteresting lines (hooks, status, rate limits, thinking) give none.
pub fn parse_line(line: &str) -> Vec<Event> {
    let Ok(v) = serde_json::from_str::<Value>(line) else { return vec![] };
    // Lines from inside a subagent; its Task tool use and result already show at the top level.
    if !v["parent_tool_use_id"].is_null() {
        return vec![];
    }
    let str_of = |v: &Value| v.as_str().unwrap_or_default().to_string();
    match v["type"].as_str() {
        Some("system") if v["subtype"] == "init" => vec![Event::SessionStarted { id: str_of(&v["session_id"]) }],
        Some("stream_event") => {
            let delta = &v["event"]["delta"];
            match delta["type"].as_str() {
                Some("text_delta") => vec![Event::TextDelta(str_of(&delta["text"]))],
                _ => vec![],
            }
        }
        // Text already arrived as deltas; the complete message is only needed
        // for tool calls, whose input it carries whole.
        Some("assistant") => blocks(&v)
            .filter(|b| b["type"] == "tool_use")
            .map(|b| Event::ToolUse {
                id: str_of(&b["id"]),
                name: str_of(&b["name"]),
                input_summary: input_summary(&b["input"]),
            })
            .collect(),
        Some("user") => blocks(&v)
            .filter(|b| b["type"] == "tool_result")
            .map(|b| Event::ToolResult {
                id: str_of(&b["tool_use_id"]),
                summary: result_summary(&b["content"]),
                is_error: b["is_error"].as_bool().unwrap_or(false),
            })
            .collect(),
        Some("control_request") if v["request"]["subtype"] == "can_use_tool" => {
            let request = &v["request"];
            vec![Event::Permission {
                request_id: str_of(&v["request_id"]),
                tool_use_id: str_of(&request["tool_use_id"]),
                tool: str_of(&request["tool_name"]),
                summary: input_summary(&request["input"]),
                input: request["input"].clone(),
            }]
        }
        Some("result") => {
            let is_error = v["is_error"].as_bool().unwrap_or(false);
            let mut events = Vec::new();
            // Failed turns (usage limit, auth, API errors) put the reason in `result`;
            // an interrupted turn has none.
            if let (true, Some(msg)) = (is_error, v["result"].as_str()) {
                events.push(Event::Error(msg.to_string()));
            }
            events.push(Event::TurnDone { is_error, usage: Usage::from_result(&v) });
            events
        }
        _ => vec![],
    }
}

fn blocks(v: &Value) -> impl Iterator<Item = &Value> {
    v["message"]["content"].as_array().into_iter().flatten()
}

/// The one input field that says what a tool call does, else the input as JSON.
fn input_summary(input: &Value) -> String {
    let key = ["command", "file_path", "path", "pattern", "url", "query", "description", "prompt"]
        .into_iter()
        .find_map(|k| input[k].as_str());
    one_line(&key.map_or_else(|| input.to_string(), str::to_string))
}

fn result_summary(content: &Value) -> String {
    let text = match content {
        Value::String(s) => s.clone(),
        Value::Array(parts) => parts
            .iter()
            .map(|p| p["text"].as_str().unwrap_or(if p["type"] == "image" { "[image]" } else { "" }))
            .collect::<Vec<_>>()
            .join(" "),
        _ => String::new(),
    };
    one_line(&text)
}

fn one_line(s: &str) -> String {
    const MAX: usize = 200;
    let s = s.split_whitespace().collect::<Vec<_>>().join(" ");
    match s.char_indices().nth(MAX) {
        Some((i, _)) => format!("{}…", &s[..i]),
        None => s,
    }
}

fn image_media_type(path: &Path) -> Option<&'static str> {
    let ext = path.extension()?.to_str()?.to_ascii_lowercase();
    Some(match ext.as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        _ => return None,
    })
}

fn base64(bytes: &[u8]) -> String {
    const ABC: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |n, (i, &b)| n | (b as u32) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= chunk.len() { ABC[(n >> (18 - 6 * i)) as usize & 63] as char } else { '=' });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(fixture: &str) -> Vec<Event> {
        fixture.lines().flat_map(parse_line).collect()
    }

    fn text(events: &[Event]) -> String {
        events.iter().filter_map(|e| if let Event::TextDelta(t) = e { Some(t.as_str()) } else { None }).collect()
    }

    #[test]
    fn say_hi() {
        let events = parse(include_str!("agent_fixtures/say_hi.jsonl"));
        assert_eq!(events[0], Event::SessionStarted { id: "b64e26dc-a8a4-4fa4-ae74-9836fe08a61a".into() });
        assert_eq!(text(&events), "Hi! What can I help you with today?");
        let Some(Event::TurnDone { is_error: false, usage: Some(usage) }) = events.last() else { panic!("no usage") };
        assert_eq!(usage.model, "claude-haiku-5-5");
        assert_eq!(usage.context_window, 1_000_000);
        assert_eq!((usage.input, usage.output), (2 + 21552 + 11839, 14));
        assert!(usage.context > 30_000);
        assert!(!events.iter().any(|e| matches!(e, Event::ToolUse { .. } | Event::Error(_))));
    }

    #[test]
    fn tool_use_and_result() {
        let events = parse(include_str!("agent_fixtures/tool_use.jsonl"));
        let id = "toolu_01PqowmnKgb6mU9fnNiwmpWs".to_string();
        assert!(events.contains(&Event::ToolUse { id: id.clone(), name: "Bash".into(), input_summary: "ls /tmp | head -3".into() }));
        let result = events.iter().find(|e| matches!(e, Event::ToolResult { .. })).unwrap();
        assert!(matches!(result, Event::ToolResult { id: i, is_error: false, summary } if *i == id && summary.split(' ').count() == 3));
        assert!(text(&events).starts_with("I saw 3 entries."));
        assert!(matches!(events.last(), Some(Event::TurnDone { is_error: false, .. })));
    }

    #[test]
    fn interrupted_turn() {
        let events = parse(include_str!("agent_fixtures/interrupt.jsonl"));
        assert_eq!(text(&events), "1");
        assert!(!events.iter().any(|e| matches!(e, Event::Error(_))));
        assert!(matches!(events.last(), Some(Event::TurnDone { is_error: true, .. })));
    }

    #[test]
    fn denied_tool_is_an_error_result() {
        let events = parse(include_str!("agent_fixtures/image_denied.jsonl"));
        assert!(events.contains(&Event::ToolUse {
            id: "toolu_01RXtQQK3KAWJbV8vZfvVy7y".into(),
            name: "Write".into(),
            input_summary: "/tmp/drawer-agent-test-color.txt".into(),
        }));
        assert!(events.iter().any(|e| matches!(e, Event::ToolResult { is_error: true, summary, .. } if summary.starts_with("Permission to use Write has been denied"))));
        assert!(text(&events).contains("red"));
    }

    #[test]
    fn permission_requests_are_events() {
        // As captured from claude 2.1.336 with --permission-prompt-tool stdio.
        let line = r#"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"sudo -A ls /root","description":"List root"},"tool_use_id":"t1"}}"#;
        let [Event::Permission { request_id, tool_use_id, tool, summary, input }] = &parse_line(line)[..] else {
            panic!("not a permission request")
        };
        assert_eq!((request_id.as_str(), tool_use_id.as_str(), tool.as_str()), ("r1", "t1", "Bash"));
        assert_eq!(summary, "sudo -A ls /root");
        assert_eq!(input["command"], "sudo -A ls /root");
    }

    #[test]
    fn failed_turn_reports_its_reason() {
        let line = r#"{"type":"result","subtype":"success","is_error":true,"result":"Claude usage limit reached","total_cost_usd":0}"#;
        assert_eq!(
            parse_line(line),
            vec![Event::Error("Claude usage limit reached".into()), Event::TurnDone { is_error: true, usage: None }]
        );
    }

    #[test]
    fn skips_noise() {
        assert!(parse_line("not json").is_empty());
        assert!(parse_line(r#"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed"}}"#).is_empty());
        assert!(parse_line(r#"{"type":"stream_event","parent_tool_use_id":"toolu_x","event":{"delta":{"type":"text_delta","text":"sub"}}}"#).is_empty());
    }

    #[test]
    fn summaries() {
        assert_eq!(input_summary(&json!({ "pattern": "fn main", "path": "/src" })), "/src");
        assert_eq!(input_summary(&json!({ "n": 1 })), r#"{"n":1}"#);
        assert_eq!(result_summary(&json!([{ "type": "text", "text": "a\n b" }, { "type": "image" }])), "a b [image]");
        assert_eq!(one_line(&"é".repeat(300)).chars().count(), 201);
    }

    #[test]
    fn base64_matches_rfc4648() {
        for (raw, enc) in [("", ""), ("f", "Zg=="), ("fo", "Zm8="), ("foo", "Zm9v"), ("foobar", "Zm9vYmFy")] {
            assert_eq!(base64(raw.as_bytes()), enc);
        }
    }

    /// Uses subscription quota: `cargo test -- --ignored live`.
    #[test]
    #[ignore]
    fn live_say_hi() {
        let (mut session, rx) = Session::start(&Options { model: Some("haiku".into()), ..Default::default() }).unwrap();
        session.send("say hi", &[]).unwrap();
        let mut events = Vec::new();
        for event in rx.iter() {
            let done = matches!(event, Event::TurnDone { .. } | Event::Exited { .. });
            events.push(event);
            if done {
                break;
            }
        }
        assert!(matches!(events[0], Event::SessionStarted { .. }), "{events:?}");
        assert!(!text(&events).is_empty(), "{events:?}");
        assert!(matches!(events.last(), Some(Event::TurnDone { is_error: false, .. })), "{events:?}");
    }
}
