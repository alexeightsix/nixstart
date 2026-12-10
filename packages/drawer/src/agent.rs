//! The agent: Claude Code through claude-agent-acp, the Agent Client Protocol
//! adapter (agentclientprotocol.com), on the subscription login. One process
//! per chat, JSON-RPC over its stdin and stdout.
//!
//! The adapter does the protocol's edge cases (permission choices, modes,
//! models, resuming, titles, context and rate limits); this turns what it
//! says into `Event`s and what the drawer wants into requests. A reader
//! thread owns the protocol; nothing here blocks the UI.

use std::{
    collections::HashSet,
    io::{self, BufRead, BufReader, Read, Write},
    path::{Path, PathBuf},
    process::{Child, ChildStdin, Command, Stdio},
    sync::{
        Arc, Mutex,
        mpsc::{self, Receiver, Sender},
    },
    thread,
};

use serde_json::{Value, json};

/// What Claude is told about where it runs.
const SYSTEM_PROMPT: &str = "You are running in a side drawer on the user's Linux desktop, not \
in a terminal. There is no terminal for a sudo password: run elevated commands as \
`sudo -A ...`, which asks the user for their password in a dialog.";

pub struct Options {
    pub cwd: PathBuf,
    /// A session id from an earlier `Event::SessionStarted`, to continue it.
    pub resume: Option<String>,
    /// Continue a copy of `resume` instead, leaving it as it was.
    pub fork: bool,
}

impl Default for Options {
    fn default() -> Self {
        Self { cwd: std::env::var_os("HOME").map_or_else(|| "/".into(), PathBuf::from), resume: None, fork: false }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    SessionStarted { id: String },
    /// The session's settings (model, effort, mode…), whenever they change.
    Settings(Vec<Setting>),
    /// The agent's own title for the conversation.
    Title(String),
    TextDelta(String),
    /// A tool call, new or updated: merge by id, `None` fields unchanged.
    Tool(ToolCall),
    /// The agent asks before running a tool. Answer with `Session::answer`.
    Permission { request: Value, tool: ToolCall, choices: Vec<Choice> },
    /// How full the context is, and the subscription's rate limits.
    Context { used: u64, size: u64, model: Option<String>, limits: Option<Limits> },
    /// The turn ended, with the tokens it read and wrote.
    TurnDone { stop_reason: String, input: u64, output: u64 },
    Error(String),
    /// The process ended; its stderr, if any.
    Exited { stderr: Option<String> },
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ToolCall {
    pub id: String,
    pub title: Option<String>,
    /// "execute", "edit", "read", "search", "fetch", "think", …
    pub kind: Option<String>,
    /// "pending", "in_progress", "completed", "failed".
    pub status: Option<String>,
    /// The input on one line: a command, a path, a pattern.
    pub input: Option<String>,
    pub output: Option<String>,
    pub diff: Option<Diff>,
}

#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Diff {
    pub path: String,
    pub old: String,
    pub new: String,
}

/// One answer to a permission request ("Yes", "Always", "No").
#[derive(Clone, Debug, PartialEq)]
pub struct Choice {
    pub id: String,
    pub name: String,
    /// "allow_once", "allow_always", "reject_once", "reject_always".
    pub kind: String,
}

/// A session setting and its possible values, as (value, name).
#[derive(Clone, Debug, PartialEq)]
pub struct Setting {
    pub id: String,
    pub name: String,
    pub current: String,
    pub options: Vec<(String, String)>,
}

/// The subscription's usage windows, 0–1.
#[derive(Clone, Copy, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Limits {
    pub five_hour: f64,
    pub seven_day: f64,
}

pub struct Session {
    child: Child,
    out: Arc<Mutex<Writer>>,
}

/// Writes to the agent. Session calls made before the session exists wait
/// in `queued` until it does.
struct Writer {
    stdin: ChildStdin,
    next_id: u64,
    session: Option<String>,
    queued: Vec<(String, Value, bool)>,
    /// Ids of `session/prompt` requests, whose answers end a turn.
    prompts: HashSet<u64>,
}

impl Writer {
    fn write(&mut self, message: Value) -> io::Result<()> {
        writeln!(self.stdin, "{message}")?;
        self.stdin.flush()
    }

    fn request(&mut self, method: &str, params: Value) -> io::Result<u64> {
        self.next_id += 1;
        let id = self.next_id;
        self.write(json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params }))?;
        Ok(id)
    }

    /// A request (or, with `notify`, a notification) about the session.
    fn session_call(&mut self, method: &str, mut params: Value, notify: bool) -> io::Result<()> {
        let Some(session) = self.session.clone() else {
            self.queued.push((method.into(), params, notify));
            return Ok(());
        };
        params["sessionId"] = session.into();
        if notify {
            self.write(json!({ "jsonrpc": "2.0", "method": method, "params": params }))
        } else {
            let id = self.request(method, params)?;
            if method == "session/prompt" {
                self.prompts.insert(id);
            }
            Ok(())
        }
    }

    fn start_session(&mut self, id: String) -> io::Result<()> {
        self.session = Some(id);
        for (method, params, notify) in std::mem::take(&mut self.queued) {
            self.session_call(&method, params, notify)?;
        }
        Ok(())
    }
}

impl Session {
    pub fn start(opts: &Options) -> io::Result<(Session, Receiver<Event>)> {
        let mut child = Command::new("claude-agent-acp")
            // With ANTHROPIC_API_KEY set, Claude bills the key per token instead
            // of using the subscription login, so it is never passed on.
            .env_remove("ANTHROPIC_API_KEY")
            .current_dir(&opts.cwd)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()?;
        let stdout = child.stdout.take().expect("piped");
        let mut stderr = child.stderr.take().expect("piped");
        let out = Arc::new(Mutex::new(Writer {
            stdin: child.stdin.take().expect("piped"),
            next_id: 0,
            session: None,
            queued: Vec::new(),
            prompts: HashSet::new(),
        }));
        let (tx, rx) = mpsc::channel();

        // Drained on its own thread, so a chatty stderr cannot stall the agent.
        let stderr = thread::spawn(move || {
            let mut text = String::new();
            stderr.read_to_string(&mut text).ok();
            text
        });
        let init = out.lock().unwrap().request("initialize", json!({ "protocolVersion": 1, "clientCapabilities": {} }))?;
        let reader = Reader { out: out.clone(), tx: tx.clone(), cwd: opts.cwd.clone(), resume: opts.resume.clone(), fork: opts.fork, init, opening: None };
        thread::spawn(move || {
            reader.run(stdout);
            let stderr = stderr.join().unwrap_or_default().trim().to_string();
            // The adapter logs its progress to stderr; only a failure's last words matter.
            let stderr = (!stderr.is_empty()).then(|| stderr.lines().rev().take(5).collect::<Vec<_>>().into_iter().rev().collect::<Vec<_>>().join("\n"));
            tx.send(Event::Exited { stderr }).ok();
        });
        Ok((Session { child, out }, rx))
    }

    /// Sends a message. Images go inline; other files go as links for Claude
    /// to open with its own tools.
    pub fn send(&mut self, text: &str, files: &[PathBuf]) -> io::Result<()> {
        let mut prompt = vec![json!({ "type": "text", "text": text })];
        for path in files {
            let path = std::path::absolute(path)?;
            prompt.push(match image_type(&path) {
                // shortcut: images are not resized; one over ~5 MB fails the turn.
                Some(mime) => json!({ "type": "image", "mimeType": mime, "data": base64(&std::fs::read(&path)?) }),
                None => json!({
                    "type": "resource_link",
                    "uri": format!("file://{}", path.display()),
                    "name": path.file_name().map_or_else(String::new, |n| n.to_string_lossy().into_owned()),
                }),
            });
        }
        self.out.lock().unwrap().session_call("session/prompt", json!({ "prompt": prompt }), false)
    }

    /// Stops the turn; it ends with `TurnDone { stop_reason: "cancelled", .. }`.
    pub fn cancel(&mut self) -> io::Result<()> {
        self.out.lock().unwrap().session_call("session/cancel", json!({}), true)
    }

    /// Answers a permission request with one of its choices, or cancels it.
    pub fn answer(&mut self, request: &Value, choice: Option<&str>) -> io::Result<()> {
        let outcome = match choice {
            Some(id) => json!({ "outcome": "selected", "optionId": id }),
            None => json!({ "outcome": "cancelled" }),
        };
        let reply = json!({ "jsonrpc": "2.0", "id": request, "result": { "outcome": outcome } });
        self.out.lock().unwrap().write(reply)
    }

    /// Changes a setting from `Event::Settings`.
    pub fn set(&mut self, setting: &str, value: &str) -> io::Result<()> {
        let params = json!({ "configId": setting, "value": value });
        self.out.lock().unwrap().session_call("session/set_config_option", params, false)
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.child.kill().ok();
        self.child.wait().ok();
    }
}

struct Reader {
    out: Arc<Mutex<Writer>>,
    tx: Sender<Event>,
    cwd: PathBuf,
    resume: Option<String>,
    fork: bool,
    init: u64,
    /// The `session/new` or `session/resume` request, and whether it resumes.
    opening: Option<(u64, bool)>,
}

impl Reader {
    fn run(mut self, stdout: impl Read) {
        for line in BufReader::new(stdout).lines() {
            let Ok(line) = line else { break };
            let Ok(message) = serde_json::from_str::<Value>(&line) else { continue };
            let events = self.handle(message).unwrap_or_else(|e| vec![Event::Error(e.to_string())]);
            for event in events {
                if self.tx.send(event).is_err() {
                    return;
                }
            }
        }
    }

    fn open(&mut self, resume: Option<String>) -> io::Result<()> {
        let mut params = json!({
            "cwd": self.cwd,
            "mcpServers": [],
            "_meta": { "systemPrompt": { "append": SYSTEM_PROMPT } },
        });
        let method = match &resume {
            Some(id) => {
                params["sessionId"] = id.clone().into();
                if self.fork { "session/fork" } else { "session/resume" }
            }
            None => "session/new",
        };
        let id = self.out.lock().unwrap().request(method, params)?;
        self.opening = Some((id, resume.is_some()));
        Ok(())
    }

    fn handle(&mut self, message: Value) -> io::Result<Vec<Event>> {
        let id = message["id"].as_u64();
        // A request from the agent.
        if let Some(method) = message["method"].as_str().filter(|_| !message["id"].is_null()) {
            return Ok(match method {
                "session/request_permission" => vec![permission(&message)],
                _ => {
                    let error = json!({ "code": -32601, "message": format!("{method} is not supported") });
                    self.out.lock().unwrap().write(json!({ "jsonrpc": "2.0", "id": message["id"], "error": error }))?;
                    vec![]
                }
            });
        }
        if message["method"] == "session/update" {
            return Ok(update(&message["params"]["update"]).into_iter().collect());
        }
        // A response to one of ours.
        let Some(id) = id else { return Ok(vec![]) };
        if id == self.init {
            let resume = self.resume.take();
            self.open(resume)?;
            return Ok(vec![]);
        }
        if let Some((_, resuming)) = self.opening.filter(|(opening, _)| *opening == id) {
            self.opening = None;
            if !message["error"].is_null() && resuming {
                // The session is gone (deleted, or from another machine): start afresh.
                self.open(None)?;
                return Ok(vec![Event::Error("Could not continue the earlier session; this is a new one.".into())]);
            }
            let result = &message["result"];
            let Some(session) = result["sessionId"].as_str().map(String::from) else {
                return Ok(vec![Event::Error(error_text(&message["error"]))]);
            };
            self.out.lock().unwrap().start_session(session.clone())?;
            return Ok(vec![Event::SessionStarted { id: session }, Event::Settings(settings(result))]);
        }
        let prompt = self.out.lock().unwrap().prompts.remove(&id);
        let mut events = Vec::new();
        if !message["error"].is_null() {
            events.push(Event::Error(error_text(&message["error"])));
        }
        if prompt {
            events.push(turn_done(&message));
        } else if message["result"]["configOptions"].is_array() {
            events.push(Event::Settings(settings(&message["result"])));
        }
        Ok(events)
    }
}

fn error_text(error: &Value) -> String {
    let message = error["message"].as_str().unwrap_or("The agent failed.");
    match error["data"].as_str().or(error["data"]["details"].as_str()) {
        Some(data) => format!("{message}: {data}"),
        None => message.to_string(),
    }
}

/// The session's settings from a session/new result or config_option_update.
fn settings(v: &Value) -> Vec<Setting> {
    let options = v["configOptions"].as_array().map_or(&[][..], |o| o);
    options
        .iter()
        .filter(|o| o["type"] == "select")
        .map(|o| Setting {
            id: str_of(&o["id"]),
            name: str_of(&o["name"]),
            current: str_of(&o["currentValue"]),
            options: o["options"]
                .as_array()
                .map_or(&[][..], |a| a)
                .iter()
                .map(|v| (str_of(&v["value"]), str_of(&v["name"])))
                .collect(),
        })
        .collect()
}

fn str_of(v: &Value) -> String {
    v.as_str().unwrap_or_default().to_string()
}

/// A session/update notification's event.
fn update(u: &Value) -> Option<Event> {
    match u["sessionUpdate"].as_str()? {
        "agent_message_chunk" => u["content"]["text"].as_str().map(|t| Event::TextDelta(t.into())),
        "tool_call" | "tool_call_update" => Some(Event::Tool(tool_call(u))),
        "usage_update" => {
            let window = |name: &str| u["_meta"]["_claude/rateLimit"]["unifiedWindows"][name]["utilization"].as_f64();
            Some(Event::Context {
                used: u["used"].as_u64()?,
                size: u["size"].as_u64()?,
                model: u["_meta"]["_claude/model"].as_str().map(String::from),
                limits: window("five_hour").zip(window("seven_day")).map(|(five_hour, seven_day)| Limits { five_hour, seven_day }),
            })
        }
        "session_info_update" => u["title"].as_str().map(|t| Event::Title(t.into())),
        "config_option_update" => Some(Event::Settings(settings(u))),
        _ => None,
    }
}

fn tool_call(u: &Value) -> ToolCall {
    let text = |v: &Value| v.as_str().filter(|s| !s.is_empty()).map(String::from);
    let content = u["content"].as_array().map_or(&[][..], |c| c);
    let diff = content.iter().find(|c| c["type"] == "diff").map(|d| Diff {
        path: str_of(&d["path"]),
        old: str_of(&d["oldText"]),
        new: str_of(&d["newText"]),
    });
    // A command's output, else whatever text the tool gave back.
    let response = &u["_meta"]["claudeCode"]["toolResponse"];
    let output = match (text(&response["stdout"]), text(&response["stderr"])) {
        (None, None) => content.iter().filter_map(|c| text(&c["content"]["text"])).last(),
        (out, err) => Some([out, err].into_iter().flatten().collect::<Vec<_>>().join("\n")),
    };
    // A completed command with nothing to say.
    let output = output.or_else(|| (response["noOutputExpected"] == true).then(|| "done".into()));
    ToolCall {
        id: str_of(&u["toolCallId"]),
        title: text(&u["title"]),
        kind: text(&u["kind"]),
        status: text(&u["status"]),
        input: u["rawInput"].as_object().filter(|o| !o.is_empty()).map(|_| input_summary(&u["rawInput"])),
        output,
        diff,
    }
}

fn permission(request: &Value) -> Event {
    let params = &request["params"];
    let choices = params["options"].as_array().map_or(&[][..], |o| o);
    Event::Permission {
        request: request["id"].clone(),
        tool: tool_call(&params["toolCall"]),
        choices: choices
            .iter()
            .map(|c| Choice { id: str_of(&c["optionId"]), name: str_of(&c["name"]), kind: str_of(&c["kind"]) })
            .collect(),
    }
}

fn turn_done(response: &Value) -> Event {
    let usage = &response["result"]["usage"];
    let n = |key: &str| usage[key].as_u64().unwrap_or(0);
    Event::TurnDone {
        stop_reason: response["result"]["stopReason"].as_str().unwrap_or("error").into(),
        input: n("inputTokens") + n("cachedReadTokens") + n("cachedWriteTokens"),
        output: n("outputTokens"),
    }
}

/// A tool's input on one line: its command, path, pattern or URL, else JSON.
fn input_summary(input: &Value) -> String {
    let keys = ["command", "file_path", "path", "pattern", "url", "query", "description", "prompt"];
    let text = keys.iter().find_map(|k| input[k].as_str()).map_or_else(|| input.to_string(), String::from);
    let line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if line.chars().count() > 400 { line.chars().take(400).chain(['…']).collect() } else { line }
}

fn image_type(path: &Path) -> Option<&'static str> {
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
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |n, (i, b)| n | (*b as u32) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= chunk.len() { ALPHABET[(n >> (18 - 6 * i) & 63) as usize] as char } else { '=' });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    // Lines as claude-agent-acp 0.112 sent them, paths shortened.
    fn parse(line: &str) -> Value {
        serde_json::from_str(line).unwrap()
    }

    #[test]
    fn text_title_and_context_updates() {
        let chunk = parse(r#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Hi"}}"#);
        assert_eq!(update(&chunk), Some(Event::TextDelta("Hi".into())));
        let title = parse(r#"{"sessionUpdate":"session_info_update","title":"Three-word greeting"}"#);
        assert_eq!(update(&title), Some(Event::Title("Three-word greeting".into())));
        let usage = parse(
            r#"{"sessionUpdate":"usage_update","used":27568,"size":1000000,"_meta":{"_claude/rateLimit":{"unifiedWindows":{"five_hour":{"utilization":0.47},"seven_day":{"utilization":0.14}}},"_claude/model":"claude-haiku-5-5"}}"#,
        );
        assert_eq!(
            update(&usage),
            Some(Event::Context {
                used: 27568,
                size: 1_000_000,
                model: Some("claude-haiku-5-5".into()),
                limits: Some(Limits { five_hour: 0.47, seven_day: 0.14 }),
            })
        );
    }

    #[test]
    fn tool_calls_and_their_updates() {
        let start = parse(r#"{"toolCallId":"t1","sessionUpdate":"tool_call","rawInput":{},"status":"pending","title":"Terminal","kind":"execute","content":[]}"#);
        let Some(Event::Tool(call)) = update(&start) else { panic!() };
        assert_eq!((call.kind.as_deref(), call.status.as_deref(), call.input), (Some("execute"), Some("pending"), None));
        let input = parse(r#"{"toolCallId":"t1","sessionUpdate":"tool_call_update","rawInput":{"command":"touch /p/x.txt"},"title":"touch /p/x.txt"}"#);
        let Some(Event::Tool(call)) = update(&input) else { panic!() };
        assert_eq!(call.input.as_deref(), Some("touch /p/x.txt"));
        let done = parse(r#"{"_meta":{"claudeCode":{"toolResponse":{"stdout":"a\nb","stderr":""}}},"toolCallId":"t1","sessionUpdate":"tool_call_update"}"#);
        let Some(Event::Tool(call)) = update(&done) else { panic!() };
        assert_eq!(call.output.as_deref(), Some("a\nb"));
        let edit = parse(r#"{"toolCallId":"t2","sessionUpdate":"tool_call","kind":"edit","content":[{"type":"diff","path":"/p/f","oldText":"a","newText":"b"}]}"#);
        let Some(Event::Tool(call)) = update(&edit) else { panic!() };
        assert_eq!(call.diff, Some(Diff { path: "/p/f".into(), old: "a".into(), new: "b".into() }));
    }

    #[test]
    fn permission_requests_carry_their_choices() {
        let request = parse(
            r#"{"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"toolCall":{"toolCallId":"t1","rawInput":{"command":"sudo -A ls"},"title":"sudo -A ls","kind":"execute"},"options":[{"optionId":"allow-once","name":"Yes","kind":"allow_once"},{"optionId":"reject","name":"No","kind":"reject_once"}],"sessionId":"s"}}"#,
        );
        let Event::Permission { request, tool, choices } = permission(&request) else { panic!() };
        assert_eq!(request, json!(0));
        assert_eq!(tool.input.as_deref(), Some("sudo -A ls"));
        assert_eq!(choices.iter().map(|c| c.kind.as_str()).collect::<Vec<_>>(), ["allow_once", "reject_once"]);
    }

    #[test]
    fn settings_and_turns() {
        let new = parse(
            r#"{"sessionId":"s","configOptions":[{"id":"model","name":"Model","type":"select","currentValue":"haiku","options":[{"value":"opus","name":"Opus 5.5"},{"value":"haiku","name":"Haiku"}]},{"id":"mode","name":"Mode","type":"select","currentValue":"auto","options":[{"value":"default","name":"Manual"}]}]}"#,
        );
        let s = settings(&new);
        assert_eq!((s[0].id.as_str(), s[0].current.as_str(), s[0].options.len()), ("model", "haiku", 2));
        assert_eq!(s[1].options[0], ("default".into(), "Manual".into()));
        let done = parse(r#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":2,"outputTokens":10,"cachedReadTokens":11839,"cachedWriteTokens":15723}}}"#);
        assert_eq!(turn_done(&done), Event::TurnDone { stop_reason: "end_turn".into(), input: 27564, output: 10 });
    }

    #[test]
    fn base64_matches_rfc_4648() {
        for (raw, encoded) in [("", ""), ("f", "Zg=="), ("fo", "Zm8="), ("foo", "Zm9v"), ("foobar", "Zm9vYmFy")] {
            assert_eq!(base64(raw.as_bytes()), encoded);
        }
    }

    /// `cargo test -- --ignored`: a real turn on the subscription.
    #[test]
    #[ignore]
    fn live_say_hi() {
        let (mut session, events) = Session::start(&Options::default()).unwrap();
        session.send("Say hi in two words.", &[]).unwrap();
        let mut text = String::new();
        for event in events {
            match event {
                Event::TextDelta(t) => text.push_str(&t),
                Event::TurnDone { .. } => break,
                Event::Exited { stderr } => panic!("exited: {stderr:?}"),
                _ => {}
            }
        }
        assert!(!text.is_empty());
    }
}
