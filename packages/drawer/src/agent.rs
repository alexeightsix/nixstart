//! The agents: Claude Code through claude-agent-acp and Codex through
//! codex-acp, the Agent Client Protocol adapters (agentclientprotocol.com),
//! on the subscription logins. One process per chat, JSON-RPC over its stdin
//! and stdout.
//!
//! The adapter does the protocol's edge cases (permission choices, modes,
//! models, resuming, titles, context and rate limits); this turns what it
//! says into `Event`s and what the drawer wants into requests. A reader
//! thread owns the protocol; nothing here blocks the UI.

use std::{
    collections::{HashMap, HashSet},
    io::{self, BufRead, BufReader, Read, Write},
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::{
        Arc, Mutex,
        atomic::{AtomicU32, Ordering},
        mpsc::{self, Receiver, Sender},
    },
    thread,
};

use serde_json::{Value, json};

/// Which agent answers a chat.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord, serde::Serialize, serde::Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum Agent {
    #[default]
    Claude,
    /// OpenAI's models.
    Codex,
}

impl Agent {
    pub const ALL: [Agent; 2] = [Agent::Claude, Agent::Codex];

    pub fn name(self) -> &'static str {
        match self {
            Agent::Claude => "Claude",
            Agent::Codex => "Codex",
        }
    }

    /// Its adapter's program.
    fn program(self) -> &'static str {
        match self {
            Agent::Claude => "claude-agent-acp",
            Agent::Codex => "codex-acp",
        }
    }

    /// Its adapter's process. With an API key set the agent bills the key per
    /// token instead of using the subscription login, so none is passed on.
    fn command(self) -> Command {
        let mut command = Command::new(self.program());
        for key in API_KEYS {
            command.env_remove(key);
        }
        command
    }
}

/// Keys that would bill the agent per token instead of the subscription.
const API_KEYS: [&str; 3] = ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "CODEX_API_KEY"];

impl Agent {
}

/// Codex's Stop hook, the one Claude Code gets from home/dev/claude-plugins.nix.
const STOP_HOOK: &str = "drawer hook stop";

/// For Codex alone: its sandbox, which Claude Code does not have.
const CODEX_PROMPT: &str = "Your commands run in a sandbox. `drawer ctl state`, `messages`, `tag`, `change` and \
`widget todo` are let out of it when each is a command of its own, not in a pipe or with `&&`. Every other \
`drawer ctl` command, and `sudo -A`, needs `sandbox_permissions: require_escalated`.";

/// What the agent is told about where it runs.
const SYSTEM_PROMPT: &str = "You are running in a side drawer on the user's Linux desktop, not \
in a terminal. There is no terminal for a sudo password: run elevated commands as \
`sudo -A ...`, which asks the user for their password in a dialog.";

pub struct Options {
    pub agent: Agent,
    pub cwd: PathBuf,
    /// The model to start on, if not the agent's own choice.
    pub model: Option<String>,
    /// A session id from an earlier `Event::SessionStarted`, to continue it.
    pub resume: Option<String>,
    /// Continue a copy of `resume` instead, leaving it as it was.
    pub fork: bool,
    /// Load `resume` with its whole history replayed as events, as for a
    /// session started elsewhere (a terminal) and shown here first.
    pub load: bool,
    /// More for Claude's system prompt, after the drawer's own lines.
    pub instructions: String,
    /// The drawer chat it answers, as `DRAWER_CHAT` for its hooks (`drawer hook stop`).
    pub chat: Option<usize>,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            agent: Agent::Claude,
            model: None,
            cwd: std::env::var_os("HOME").map_or_else(|| "/".into(), PathBuf::from),
            resume: None,
            fork: false,
            load: false,
            instructions: String::new(),
            chat: None,
        }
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
    /// The agent's thinking, as it comes.
    ThoughtDelta(String),
    /// The agent's to-do list, whole, each time it changes.
    Plan(Vec<PlanEntry>),
    /// The slash commands and skills the agent takes.
    Commands(Vec<SlashCommand>),
    /// A message of the user's, from a loaded session's history, with its id.
    UserText { text: String, id: Option<String> },
    /// A point the session can be rewound to: before the user's latest message.
    Cursor(String),
    /// Claude (its AskUserQuestion tool) or an MCP server asks the user to
    /// fill in a form; `request` is the id to answer with `Session::reply`.
    Question { request: Value, form: Form },
    /// A tool call, new or updated: merge by id, `None` fields unchanged.
    Tool(ToolCall),
    /// The agent asks before running a tool. Answer with `Session::answer`.
    Permission { request: Value, tool: ToolCall, choices: Vec<Choice> },
    /// How full the context is, and the subscription's rate limits.
    Context { used: u64, size: u64, model: Option<String>, limits: Option<Limits> },
    /// What the session has cost so far at API prices, in USD, as Claude Code works it out.
    Cost(f64),
    /// The turn ended, with the tokens it read and wrote.
    TurnDone { stop_reason: String, input: u64, output: u64 },
    Error(String),
    /// The process ended; its stderr, if any.
    Exited { stderr: Option<String> },
    /// The events of its host's line `seq` (host.rs), together, so the
    /// chat never saves some of them without the number: what a drawer back
    /// from a restart asks to go on from.
    Host { seq: u64, events: Vec<Event> },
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
    /// More of the output, to go after what came before (Codex streams it).
    pub more: Option<String>,
    pub diff: Option<Diff>,
    /// The subagent's tool call (Task) this one ran under, if any.
    pub parent: Option<String>,
    /// The plan Claude asks to start on (ExitPlanMode), as markdown.
    pub plan: Option<String>,
}

/// A form to fill in: AskUserQuestion's questions, or an MCP server's.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Form {
    pub message: String,
    pub fields: Vec<Field>,
}

#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Field {
    /// The key its answer goes under.
    pub key: String,
    pub title: String,
    pub description: String,
    /// Choices (value, description); none for free text.
    pub options: Vec<(String, String)>,
    /// Several options may be picked.
    pub multi: bool,
}

impl Form {
    /// The fields of an `elicitation/create` request's JSON schema, in order.
    fn parse(params: &Value) -> Form {
        let text = |v: &Value| v.as_str().unwrap_or("").to_string();
        let properties = params["requestedSchema"]["properties"].as_object();
        let fields = properties
            .into_iter()
            .flatten()
            .map(|(key, field)| {
                let multi = field["type"] == "array";
                let choices = if multi { &field["items"]["anyOf"] } else { &field["oneOf"] };
                let mut options: Vec<(String, String)> = choices
                    .as_array()
                    .map_or(&[][..], |c| c)
                    .iter()
                    .map(|o| (text(&o["const"]), text(&o["description"])))
                    .collect();
                // A plain enum, as MCP servers may send.
                let plain = if multi { &field["items"]["enum"] } else { &field["enum"] };
                options.extend(plain.as_array().map_or(&[][..], |e| e).iter().map(|v| (text(v), String::new())));
                Field { key: key.clone(), title: text(&field["title"]), description: text(&field["description"]), options, multi }
            })
            .collect();
        Form { message: text(&params["message"]), fields }
    }
}

#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize, schemars::JsonSchema)]
pub struct PlanEntry {
    pub content: String,
    /// "pending", "in_progress", "completed"; in a widget also "failed", or "" for none.
    pub status: String,
    /// A description, under it.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub note: String,
    /// What a click on it does: a URL to open, or what would follow `drawer ctl`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub click: Option<String>,
    /// What runs when it changes, by event (`change`, `done`, `fail`, `remove`).
    #[serde(default, skip_serializing_if = "std::collections::BTreeMap::is_empty")]
    pub hooks: std::collections::BTreeMap<String, String>,
    /// When its text or status last changed, in Unix seconds; the drawer sets it.
    #[serde(default)]
    #[schemars(skip)]
    pub updated: u64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SlashCommand {
    pub name: String,
    pub description: String,
}

/// A session an agent has stored, from `list_sessions`.
#[derive(Clone, Debug)]
pub struct StoredSession {
    pub agent: Agent,
    pub id: String,
    pub cwd: PathBuf,
    pub title: String,
    /// ISO 8601.
    pub updated: String,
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
    agent: Agent,
    process: Process,
    out: Arc<Mutex<Writer>>,
}

/// Where the adapter runs: the drawer's child, or under Rex (host.rs), with
/// a number of its own in place of a process id.
enum Process {
    Child(Child),
    Host { chat: usize, id: u32 },
}

/// Numbers for hosted sessions, above any process id.
static HOSTED: AtomicU32 = AtomicU32::new(1 << 30);

/// Writes to the agent. Session calls made before the session exists wait
/// in `queued` until it does.
struct Writer {
    stdin: Box<dyn Write + Send>,
    next_id: u64,
    session: Option<String>,
    queued: Vec<(String, Value, bool)>,
    /// Ids of `session/prompt` requests not yet answered. A prompt sent
    /// during a turn joins it, so the turn ends with the last answer.
    prompts: HashSet<u64>,
    /// Messages steered into Codex's running turn and not yet taken, by request.
    steers: HashMap<u64, Value>,
    /// Why the last prompt ended, and the tokens of those answered so far in this turn.
    turn: (String, u64, u64),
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

    /// The turn's end, once nothing sent in it is still to be answered.
    fn turn_end(&mut self) -> Option<Event> {
        if !self.prompts.is_empty() || !self.steers.is_empty() || self.turn.0.is_empty() {
            return None;
        }
        let (stop_reason, input, output) = std::mem::take(&mut self.turn);
        Some(Event::TurnDone { stop_reason, input, output })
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
    /// Its process's id, which tells its events from those of the session before it.
    pub fn process(&self) -> u32 {
        match &self.process {
            Process::Child(child) => child.id(),
            Process::Host { id, .. } => *id,
        }
    }

    /// Starts the agent: under Rex when it is there (host.rs), so it
    /// outlives the drawer, else as the drawer's own child, saying why.
    pub fn start(opts: &Options) -> io::Result<(Session, Receiver<Event>)> {
        let mut env = Vec::new();
        if opts.agent == Agent::Codex {
            let hook = json!({ "type": "command", "command": STOP_HOOK, "timeout": 10 });
            env.push(("CODEX_CONFIG".to_string(), json!({ "hooks": { "Stop": [{ "hooks": [hook] }] } }).to_string()));
        }
        if let Some(chat) = opts.chat {
            env.push(("DRAWER_CHAT".into(), chat.to_string()));
            let spec = crate::host::Spec {
                chat,
                app: opts.agent.name().to_lowercase(),
                program: opts.agent.program().into(),
                cwd: opts.cwd.clone(),
                env: std::env::vars().filter(|(k, _)| !API_KEYS.contains(&k.as_str())).chain(env.clone()).collect(),
            };
            match crate::host::launch(&spec) {
                Ok(stream) => {
                    let id = HOSTED.fetch_add(1, Ordering::Relaxed);
                    let stdin = Box::new(stream.get_ref().try_clone()?);
                    return Self::run(opts, Process::Host { chat, id }, stdin, stream, None, None);
                }
                Err(e) => eprintln!("drawer: Rex: {e}; running {} as the drawer's own process", opts.agent.name()),
            }
        }
        let mut child = opts
            .agent
            .command()
            .envs(env)
            .current_dir(&opts.cwd)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()?;
        let stdout = BufReader::new(child.stdout.take().expect("piped"));
        let mut stderr = child.stderr.take().expect("piped");
        let stdin = Box::new(child.stdin.take().expect("piped"));
        // Drained on its own thread, so a chatty stderr cannot stall the agent.
        let stderr = thread::spawn(move || {
            let mut text = String::new();
            stderr.read_to_string(&mut text).ok();
            text
        });
        Self::run(opts, Process::Child(child), stdin, stdout, Some(stderr), None)
    }

    /// Goes on with the session chat `opts.chat`'s host runs (host.rs), as a
    /// drawer back from a restart, from its line `from`: what came after,
    /// and what still waits on the user, arrive as events. None when the chat
    /// has no host.
    pub fn attach(opts: &Options, from: u64) -> io::Result<Option<(Session, Receiver<Event>)>> {
        let Some(chat) = opts.chat else { return Ok(None) };
        let Some((stream, attached)) = crate::host::connect(chat, from)? else { return Ok(None) };
        let id = HOSTED.fetch_add(1, Ordering::Relaxed);
        let stdin = Box::new(stream.get_ref().try_clone()?);
        Self::run(opts, Process::Host { chat, id }, stdin, stream, None, Some(attached)).map(Some)
    }

    /// Talks to the adapter over `stdin` and `lines`: from its start, or
    /// from where the host's drawer left it (`attached`).
    fn run(
        opts: &Options,
        process: Process,
        stdin: Box<dyn Write + Send>,
        lines: impl BufRead + Send + 'static,
        stderr: Option<thread::JoinHandle<String>>,
        attached: Option<crate::host::Attached>,
    ) -> io::Result<(Session, Receiver<Event>)> {
        let hosted = matches!(process, Process::Host { .. });
        let back = attached.is_some();
        let attached = attached.unwrap_or_default();
        let pending = |method: &'static str| attached.requests.iter().filter(move |(_, m)| m == method).filter_map(|(id, _)| id.as_u64());
        let out = Arc::new(Mutex::new(Writer {
            stdin,
            next_id: attached.next_id,
            session: opts.resume.clone().filter(|_| back),
            queued: Vec::new(),
            prompts: pending("session/prompt").collect(),
            steers: pending("_session/steering").map(|id| (id, Value::Null)).collect(),
            turn: Default::default(),
        }));
        let (tx, rx) = mpsc::channel();
        if attached.lost {
            tx.send(Event::Error(format!("Some of what {} said while the drawer was closed is lost.", opts.agent.name()))).ok();
        }
        // Back to a running session: it was opened long ago, and no request has id 0.
        let init = if back {
            0
        } else {
            out.lock().unwrap().request("initialize", json!({ "protocolVersion": 1, "clientCapabilities": capabilities(opts.agent) }))?
        };
        let reader = Reader {
            agent: opts.agent,
            model: opts.model.clone().filter(|_| !back),
            asked: None,
            signing_in: None,
            hooks: None,
            out: out.clone(),
            tx: tx.clone(),
            cwd: opts.cwd.clone(),
            resume: opts.resume.clone().filter(|_| !back),
            fork: opts.fork,
            load: opts.load,
            instructions: opts.instructions.clone(),
            init,
            opening: None,
        };
        thread::spawn(move || {
            let said = reader.run(lines, hosted);
            let stderr = stderr.map_or(said, |stderr| Some(stderr.join().unwrap_or_default()));
            let stderr = stderr.unwrap_or_default().trim().to_string();
            // The adapter logs its progress to stderr; only a failure's last words matter.
            let stderr = (!stderr.is_empty()).then(|| stderr.lines().rev().take(5).collect::<Vec<_>>().into_iter().rev().collect::<Vec<_>>().join("\n"));
            tx.send(Event::Exited { stderr }).ok();
        });
        Ok((Session { agent: opts.agent, process, out }, rx))
    }

    /// Sends a message. Images go inline; other files go as links for Claude
    /// to open with its own tools.
    pub fn send(&mut self, text: &str, files: &[PathBuf]) -> io::Result<()> {
        let mut prompt = vec![json!({ "type": "text", "text": text })];
        for path in files {
            let path = std::path::absolute(path)?;
            prompt.push(match image_type(&path) {
                Some(mime) => {
                    let (mime, bytes) = fit_image(&path, mime)?;
                    json!({ "type": "image", "mimeType": mime, "data": base64(&bytes) })
                }
                None => json!({
                    "type": "resource_link",
                    "uri": format!("file://{}", path.display()),
                    "name": path.file_name().map_or_else(String::new, |n| n.to_string_lossy().into_owned()),
                }),
            });
        }
        let mut out = self.out.lock().unwrap();
        // Claude Code takes a prompt sent mid-turn into the turn; Codex would hold it until the turn ends.
        if self.agent == Agent::Codex && !out.prompts.is_empty() && let Some(session) = out.session.clone() {
            let idle = json!({ "steering": { "idleBehavior": "promptRequired" } });
            let id = out.request("_session/steering", json!({ "sessionId": session, "prompt": prompt, "_meta": idle }))?;
            out.steers.insert(id, prompt.into());
            return Ok(());
        }
        out.session_call("session/prompt", json!({ "prompt": prompt }), false)
    }

    /// Prompts sent and not answered yet: more than one when some joined a
    /// running turn.
    pub fn queued(&self) -> usize {
        let out = self.out.lock().unwrap();
        out.prompts.len() + out.steers.len()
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

    /// Answers `Event::Question`: `answers` by field key, or None to skip it.
    pub fn reply(&mut self, request: &Value, answers: Option<serde_json::Map<String, Value>>) -> io::Result<()> {
        let result = match answers {
            Some(content) => json!({ "action": "accept", "content": content }),
            None => json!({ "action": "decline" }),
        };
        self.out.lock().unwrap().write(json!({ "jsonrpc": "2.0", "id": request, "result": result }))
    }

    /// Changes a setting from `Event::Settings`.
    pub fn set(&mut self, setting: &str, value: &str) -> io::Result<()> {
        let params = json!({ "configId": setting, "value": value });
        self.out.lock().unwrap().session_call("session/set_config_option", params, false)
    }
}

impl Session {
    /// Drops the user message that `cursor` lies before, and all after it,
    /// from the session's context.
    pub fn rewind(&mut self, cursor: &str) -> io::Result<()> {
        self.out.lock().unwrap().session_call("_session/rewind", json!({ "cursorId": cursor }), false)
    }
}

/// What the drawer tells the adapter it can take: cursors before each user
/// message, and `_session/rewind` to them (a JetBrains AIR extension that
/// claude-agent-acp implements; codex-acp has no rewind, and for AIR it would
/// send tool calls in a shape of AIR's own).
fn capabilities(agent: Agent) -> Value {
    if agent == Agent::Codex {
        return json!({ "elicitation": { "form": {} } });
    }
    json!({
        // AskUserQuestion's questions, as a form.
        "elicitation": { "form": {} },
        "session": { "cursors": {} },
        "_meta": { "jetbrains": { "air": { "version": 1, "capabilities": ["sessionRewind"] } } },
    })
}

/// The sessions `agent` has stored, newest first, from a short-lived
/// adapter. Blocks: call it off the UI thread.
pub fn list_sessions(agent: Agent) -> io::Result<Vec<StoredSession>> {
    let mut child = agent
        .command()
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    let mut stdin = child.stdin.take().expect("piped");
    let mut lines = BufReader::new(child.stdout.take().expect("piped")).lines();
    let mut call = |id: u64, method: &str, params: Value| -> io::Result<Value> {
        writeln!(stdin, "{}", json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params }))?;
        stdin.flush()?;
        for line in lines.by_ref() {
            let message: Value = serde_json::from_str(&line?).unwrap_or_default();
            if message["id"] == id {
                return Ok(message);
            }
        }
        Err(io::Error::other("the adapter stopped"))
    };
    call(1, "initialize", json!({ "protocolVersion": 1, "clientCapabilities": {} }))?;
    let mut sessions = Vec::new();
    let mut cursor = Value::Null;
    for page in 0..20 {
        let params = if cursor.is_null() { json!({}) } else { json!({ "cursor": cursor }) };
        let result = call(2 + page, "session/list", params)?["result"].take();
        for s in result["sessions"].as_array().map_or(&[][..], |s| s) {
            sessions.push(StoredSession {
                agent,
                id: str_of(&s["sessionId"]),
                cwd: PathBuf::from(str_of(&s["cwd"])),
                title: str_of(&s["title"]),
                updated: str_of(&s["updatedAt"]),
            });
        }
        cursor = result["nextCursor"].clone();
        if cursor.is_null() {
            break;
        }
    }
    child.kill().ok();
    child.wait().ok();
    Ok(sessions)
}

impl Drop for Session {
    /// Ends the agent: the session was closed or replaced on purpose. A
    /// reload or a crash drops nothing, so a hosted agent lives on.
    fn drop(&mut self) {
        match &mut self.process {
            Process::Child(child) => {
                child.kill().ok();
                child.wait().ok();
            }
            Process::Host { chat, .. } => crate::host::kill(*chat),
        }
    }
}

struct Reader {
    agent: Agent,
    /// The model to set once the session is open.
    model: Option<String>,
    /// The session being opened, if an earlier one: not every adapter repeats its id.
    asked: Option<String>,
    /// The sign-in request, while the browser has it, and the session to open after.
    signing_in: Option<(u64, Option<String>)>,
    /// The request for Codex's list of hooks.
    hooks: Option<u64>,
    out: Arc<Mutex<Writer>>,
    tx: Sender<Event>,
    cwd: PathBuf,
    resume: Option<String>,
    fork: bool,
    load: bool,
    instructions: String,
    init: u64,
    /// The `session/new` or `session/resume` request, and whether it resumes.
    opening: Option<(u64, bool)>,
}

impl Reader {
    /// Handles the adapter's lines until it ends; from a host (`hosted`),
    /// framed (host.rs), and then the stderr it passed on, if any.
    fn run(mut self, lines: impl BufRead, hosted: bool) -> Option<String> {
        for line in lines.lines() {
            let Ok(line) = line else { break };
            let (json, seq) = match crate::host::Frame::parse(&line).filter(|_| hosted) {
                None if hosted => continue,
                None => (line.as_str(), None),
                Some(crate::host::Frame::Line(seq, json)) => (json, Some(seq)),
                Some(crate::host::Frame::Again(json)) => (json, None),
                Some(crate::host::Frame::Host(said)) => match said["exited"]["stderr"].as_str() {
                    Some(stderr) => return Some(stderr.to_string()),
                    None => continue,
                },
            };
            let Ok(message) = serde_json::from_str::<Value>(json) else { continue };
            let events = self.handle(message).unwrap_or_else(|e| vec![Event::Error(e.to_string())]);
            let events = match seq {
                Some(seq) => vec![Event::Host { seq, events }],
                None => events,
            };
            for event in events {
                if self.tx.send(event).is_err() {
                    return None;
                }
            }
        }
        None
    }

    fn open(&mut self, resume: Option<String>) -> io::Result<()> {
        let prompt = format!("{SYSTEM_PROMPT}\n\n{}", self.instructions);
        let mut params = if self.agent == Agent::Codex {
            let text = format!("{prompt}\n\n{CODEX_PROMPT}");
            json!({
                "cwd": self.cwd,
                "mcpServers": [],
                "systemPrompt": { "mode": "append", "content": [{ "type": "text", "text": text }] },
            })
        } else { json!({
            "cwd": self.cwd,
            "mcpServers": [],
            // Claude Code loads the MCP servers of the user's settings, plugins and
            // claude.ai account itself; Chrome's needs its flag, as on the command line.
            "_meta": {
                "systemPrompt": { "append": prompt.trim_end() },
                // Claude Code's own result messages too, for what the session costs.
                "claudeCode": { "options": { "extraArgs": { "chrome": null } }, "emitRawSDKMessages": [{ "type": "result" }] },
            },
        }) };
        self.asked = resume.clone();
        let method = match &resume {
            Some(id) => {
                params["sessionId"] = id.clone().into();
                if self.fork {
                    "session/fork"
                } else if self.load {
                    "session/load"
                } else {
                    "session/resume"
                }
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
                "elicitation/create" if message["params"]["mode"] != "url" => {
                    vec![Event::Question { request: message["id"].clone(), form: Form::parse(&message["params"]) }]
                }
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
        if message["method"] == "_claude/sdkMessage" {
            return Ok(message["params"]["message"]["total_cost_usd"].as_f64().map(Event::Cost).into_iter().collect());
        }
        // A response to one of ours.
        let Some(id) = id else { return Ok(vec![]) };
        if id == self.init {
            if self.agent == Agent::Codex {
                let hooks = self.out.lock().unwrap().request("_codex/hooks/list", json!({ "cwd": self.cwd }))?;
                self.hooks = Some(hooks);
            }
            let resume = self.resume.take();
            self.open(resume)?;
            return Ok(vec![]);
        }
        if self.hooks == Some(id) {
            self.hooks = None;
            self.trust_hook(&message["result"])?;
            return Ok(vec![]);
        }
        if let Some((_, resume)) = self.signing_in.take_if(|(request, _)| *request == id) {
            if message["error"].is_null() {
                self.open(resume)?;
                return Ok(vec![]);
            }
            let why = error_text(&message["error"]);
            return Ok(vec![Event::Error(format!("Not signed in to ChatGPT: {why}. Start a new chat to try again."))]);
        }
        if let Some((_, resuming)) = self.opening.filter(|(opening, _)| *opening == id) {
            self.opening = None;
            // Signed out: Codex opens ChatGPT's sign-in page in the browser, and answers once it is done.
            if self.agent == Agent::Codex && message["error"]["code"] == AUTH_REQUIRED {
                let request = self.out.lock().unwrap().request("authenticate", json!({ "methodId": "chat-gpt" }))?;
                self.signing_in = Some((request, self.asked.take()));
                return Ok(vec![Event::Error("Sign in to ChatGPT in the browser page that just opened. Your message goes once you have.".into())]);
            }
            if !message["error"].is_null() && resuming {
                // The session is gone (deleted, or from another machine): start afresh.
                self.open(None)?;
                return Ok(vec![Event::Error("Could not continue the earlier session; this is a new one.".into())]);
            }
            let result = &message["result"];
            // A resumed or loaded session keeps the id it was asked for by.
            let asked = self.asked.take().filter(|_| message["error"].is_null() && !self.fork);
            let Some(session) = result["sessionId"].as_str().map(String::from).or(asked) else {
                return Ok(vec![Event::Error(error_text(&message["error"]))]);
            };
            let mut out = self.out.lock().unwrap();
            // Before what waits for the session, so the first prompt is on it.
            if let Some(model) = self.model.take() {
                let params = json!({ "sessionId": session, "configId": "model", "value": model });
                out.request("session/set_config_option", params)?;
            }
            out.start_session(session.clone())?;
            return Ok(vec![Event::SessionStarted { id: session }, Event::Settings(settings(result))]);
        }
        let mut out = self.out.lock().unwrap();
        if let Some(prompt) = out.steers.remove(&id) {
            // The turn ended before it could join: it is a prompt of its own.
            // (Not one sent before a restart: its text is not known here.)
            if message["error"].is_null() && !prompt.is_null() && matches!(message["result"]["outcome"].as_str(), Some("promptRequired" | "failed")) {
                out.session_call("session/prompt", json!({ "prompt": prompt }), false)?;
                return Ok(vec![]);
            }
            let failed = (!message["error"].is_null()).then(|| Event::Error(error_text(&message["error"])));
            return Ok(failed.into_iter().chain(out.turn_end()).collect());
        }
        let prompt = out.prompts.remove(&id);
        let mut events = Vec::new();
        if !message["error"].is_null() {
            events.push(Event::Error(error_text(&message["error"])));
        }
        if prompt {
            let Event::TurnDone { stop_reason, input, output } = turn_done(&message) else { unreachable!() };
            // Prompts sent during the turn joined it: it ends with the last one's answer.
            out.turn = (stop_reason, out.turn.1 + input, out.turn.2 + output);
            events.extend(out.turn_end());
        } else if message["result"]["configOptions"].is_array() {
            events.push(Event::Settings(settings(&message["result"])));
        }
        Ok(events)
    }
}

impl Reader {
    /// Codex runs a hook only once it is trusted: the drawer trusts its own,
    /// by its exact command, and no other.
    fn trust_hook(&self, listed: &Value) -> io::Result<()> {
        let hooks: Vec<Value> = listed["hooks"]
            .as_array()
            .map_or(&[][..], |h| h)
            .iter()
            .filter(|h| h["command"] == STOP_HOOK && h["trustStatus"] != "trusted")
            .map(|h| json!({ "key": h["key"], "currentHash": h["currentHash"] }))
            .collect();
        if !hooks.is_empty() {
            self.out.lock().unwrap().request("_codex/hooks/trust", json!({ "cwd": self.cwd, "hooks": hooks }))?;
        }
        Ok(())
    }
}

/// The protocol's error code for an agent that is not signed in.
const AUTH_REQUIRED: i64 = -32000;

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
                // codex-acp calls GPT-6.3 Astra "6.3 Astra".
                .map(|(value, name)| if value.starts_with("gpt-") && !name.starts_with("GPT") { (value, format!("GPT-{name}")) } else { (value, name) })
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
        // A subagent's own words stay inside it: its result comes back as its tool's output.
        "agent_message_chunk" | "agent_thought_chunk" if !u["_meta"]["claudeCode"]["parentToolUseId"].is_null() => None,
        // What the Stop hook said to Codex: the adapter sends it as reply text, with no message id.
        "agent_message_chunk" if u["messageId"].is_null() && str_of(&u["content"]["text"]).starts_with("Stop hook ") => {
            u["content"]["text"].as_str().map(|t| Event::ThoughtDelta(t.into()))
        }
        "agent_message_chunk" => u["content"]["text"].as_str().map(|t| Event::TextDelta(t.into())),
        "agent_thought_chunk" => u["content"]["text"].as_str().map(|t| Event::ThoughtDelta(t.into())),
        "user_message_chunk" => u["content"]["text"]
            .as_str()
            .map(|t| Event::UserText { text: t.into(), id: u["messageId"].as_str().map(String::from) }),
        "cursor_update" => u["cursorId"].as_str().map(|c| Event::Cursor(c.into())),
        "plan" => Some(Event::Plan(
            u["entries"]
                .as_array()
                .map_or(&[][..], |e| e)
                .iter()
                .map(|e| PlanEntry { content: str_of(&e["content"]), status: str_of(&e["status"]), ..Default::default() })
                .collect(),
        )),
        "available_commands_update" => Some(Event::Commands(
            u["availableCommands"]
                .as_array()
                .map_or(&[][..], |c| c)
                .iter()
                .map(|c| SlashCommand { name: str_of(&c["name"]), description: str_of(&c["description"]) })
                .collect(),
        )),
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
        (None, None) => content.iter().filter_map(|c| text(&c["content"]["text"])).last().or_else(|| text(&u["rawOutput"])),
        (out, err) => Some([out, err].into_iter().flatten().collect::<Vec<_>>().join("\n")),
    };
    // A completed command with nothing to say.
    let output = output.or_else(|| (response["noOutputExpected"] == true).then(|| "done".into()));
    // Codex's chunks can miss some of a command's output; its end has all of it (default.nix).
    let whole = text(&u["_meta"]["terminal_output_whole"]);
    let input = u["rawInput"].as_object().filter(|o| !o.is_empty()).map(|_| input_summary(&u["rawInput"]));
    ToolCall {
        id: str_of(&u["toolCallId"]),
        // Codex titles a command with the command, on its own lines: as the input, it shows once.
        title: text(&u["title"]).map(|t| if input.as_ref().is_some_and(|i| *i == one_line(&t)) { one_line(&t) } else { t }),
        kind: text(&u["kind"]),
        status: text(&u["status"]),
        input,
        more: text(&u["_meta"]["terminal_output_delta"]["data"]).filter(|_| whole.is_none()),
        output: whole.or(output),
        diff,
        parent: text(&u["_meta"]["claudeCode"]["parentToolUseId"]),
        plan: text(&u["rawInput"]["plan"]),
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
    one_line(&text)
}

fn one_line(text: &str) -> String {
    let line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if line.chars().count() > 400 { line.chars().take(400).chain(['…']).collect() } else { line }
}

/// Claude reads images up to this many pixels on the long edge; larger ones
/// are scaled down by the API anyway, and over ~5 MB they fail the turn.
const IMAGE_EDGE: u32 = 1568;

/// The image as sent: as it is when small enough, else scaled down to
/// IMAGE_EDGE and saved as PNG (or JPEG for a photo).
fn fit_image(path: &Path, mime: &'static str) -> io::Result<(&'static str, Vec<u8>)> {
    let bytes = std::fs::read(path)?;
    let Ok(image) = image::load_from_memory(&bytes) else { return Ok((mime, bytes)) };
    if image.width().max(image.height()) <= IMAGE_EDGE && bytes.len() < 3_500_000 {
        return Ok((mime, bytes));
    }
    let image = image.resize(IMAGE_EDGE, IMAGE_EDGE, image::imageops::FilterType::Lanczos3);
    let (format, mime) =
        if mime == "image/jpeg" { (image::ImageFormat::Jpeg, "image/jpeg") } else { (image::ImageFormat::Png, "image/png") };
    let mut out = std::io::Cursor::new(Vec::new());
    let image = if format == image::ImageFormat::Jpeg { image::DynamicImage::ImageRgb8(image.to_rgb8()) } else { image };
    image.write_to(&mut out, format).map_err(io::Error::other)?;
    Ok((mime, out.into_inner()))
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

pub(crate) fn base64(bytes: &[u8]) -> String {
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
        let hook = parse(r#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Stop hook blocked the request: todo\n\n"}}"#);
        assert_eq!(update(&hook), Some(Event::ThoughtDelta("Stop hook blocked the request: todo\n\n".into())));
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
    fn a_codex_commands_end_has_all_its_output() {
        let call = |u: &str| match update(&parse(u)) {
            Some(Event::Tool(call)) => (call.output, call.more),
            other => panic!("{other:?}"),
        };
        let chunk = r#"{"sessionUpdate":"tool_call_update","toolCallId":"t","_meta":{"terminal_output_delta":{"data":"two\n"}}}"#;
        assert_eq!(call(chunk), (None, Some("two\n".into())));
        let end = r#"{"sessionUpdate":"tool_call_update","toolCallId":"t","status":"completed","_meta":{"terminal_output_whole":"one\ntwo\n","terminal_output_delta":{"data":"two\n"}}}"#;
        assert_eq!(call(end), (Some("one\ntwo\n".into()), None));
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
    fn a_drawer_back_goes_on_from_its_hosts_lines() {
        let attached = crate::host::Attached { next_id: 3, requests: vec![(json!(3), "session/prompt".into())], lost: true };
        let lines = [
            r#"~ {"jsonrpc":"2.0","id":2,"result":{"sessionId":"s","configOptions":[]}}"#,
            r#"5 {"jsonrpc":"2.0","method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"text":"world"}}}}"#,
            "not a frame",
            r#"6 {"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#,
            r#"! {"exited":{"stderr":"bye"}}"#,
        ]
        .join("\n");
        let opts = Options { resume: Some("s".into()), chat: Some(1), ..Default::default() };
        let host = Process::Host { chat: 1, id: 7 };
        let (session, events) = Session::run(&opts, host, Box::new(io::sink()), io::Cursor::new(lines), None, Some(attached)).unwrap();
        let events: Vec<Event> = events.iter().collect();
        let done = Event::TurnDone { stop_reason: "end_turn".into(), input: 0, output: 0 };
        assert_eq!(events, [
            Event::Error("Some of what Claude said while the drawer was closed is lost.".into()),
            Event::Settings(vec![]),
            Event::Host { seq: 5, events: vec![Event::TextDelta("world".into())] },
            Event::Host { seq: 6, events: vec![done] },
            Event::Exited { stderr: Some("bye".into()) },
        ]);
        // Its Drop would `rex kill` chat 1's host, a real one outside the build.
        std::mem::forget(session);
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
    fn thoughts_plans_commands_and_subagents() {
        let thought = parse(r#"{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"hm"}}"#);
        assert_eq!(update(&thought), Some(Event::ThoughtDelta("hm".into())));
        let inner = parse(r#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"x"},"_meta":{"claudeCode":{"parentToolUseId":"t9"}}}"#);
        assert_eq!(update(&inner), None);
        let plan = parse(r#"{"sessionUpdate":"plan","entries":[{"content":"Read","priority":"high","status":"completed"},{"content":"Write","status":"pending"}]}"#);
        let Some(Event::Plan(entries)) = update(&plan) else { panic!() };
        assert_eq!(entries.iter().map(|e| e.status.as_str()).collect::<Vec<_>>(), ["completed", "pending"]);
        let commands = parse(r#"{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"review","description":"Review","input":null}]}"#);
        let Some(Event::Commands(c)) = update(&commands) else { panic!() };
        assert_eq!((c[0].name.as_str(), c[0].description.as_str()), ("review", "Review"));
        let cursor = parse(r#"{"sessionUpdate":"cursor_update","cursorId":"before:u1","capabilities":{"rewind":{}}}"#);
        assert_eq!(update(&cursor), Some(Event::Cursor("before:u1".into())));
        let sub = parse(r#"{"sessionUpdate":"tool_call","toolCallId":"t2","rawOutput":"out","_meta":{"claudeCode":{"parentToolUseId":"t9"}}}"#);
        let Some(Event::Tool(call)) = update(&sub) else { panic!() };
        assert_eq!((call.parent.as_deref(), call.output.as_deref()), (Some("t9"), Some("out")));
    }

    #[test]
    fn questions_come_as_forms() {
        let request = parse(
            r#"{"jsonrpc":"2.0","id":7,"method":"elicitation/create","params":{"mode":"form","sessionId":"s","message":"Which?","requestedSchema":{"type":"object","properties":{
            "question_0":{"type":"string","title":"Lang","oneOf":[{"const":"Rust","title":"Rust","description":"fast"},{"const":"Go","title":"Go"}]},
            "question_0_custom":{"type":"string","title":"Other"},
            "question_1":{"type":"array","title":"Parts","items":{"anyOf":[{"const":"a","title":"a"}]}}}}}}"#,
        );
        let form = Form::parse(&request["params"]);
        assert_eq!(form.message, "Which?");
        let keys: Vec<_> = form.fields.iter().map(|f| (f.key.as_str(), f.options.len(), f.multi)).collect();
        assert_eq!(keys, [("question_0", 2, false), ("question_0_custom", 0, false), ("question_1", 1, true)]);
        assert_eq!(form.fields[0].options[0], ("Rust".to_string(), "fast".to_string()));
    }

    #[test]
    fn big_images_are_scaled_down() {
        let dir = std::env::temp_dir().join(format!("drawer-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("big.png");
        image::RgbImage::new(4000, 1000).save(&path).unwrap();
        let (mime, bytes) = fit_image(&path, "image/png").unwrap();
        let fitted = image::load_from_memory(&bytes).unwrap();
        assert_eq!((mime, fitted.width(), fitted.height()), ("image/png", 1568, 392));
        std::fs::remove_dir_all(dir).ok();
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
