//! Agents under the Rex server (SPEC 8.0b): `drawer host <spec>` runs in a
//! Rex terminal, owns a chat's adapter process (claude-agent-acp or
//! codex-acp) through pipes, and serves its stdio on a Unix socket beside
//! the terminal, so the agent outlives the drawer. The terminal never
//! carries the protocol; it shows a readable log and the chat's program
//! status (OSC 7501) for Rex's Mac and iPhone clients.
//!
//! The socket, newline-delimited both ways:
//! - drawer → host: `{"from": N}` first (the last line it applied), then
//!   the adapter's JSON-RPC, unchanged;
//! - host → drawer: `<seq> <json>`, each adapter line, numbered from 1;
//!   `~ <json>`, a line sent again on attach, with no number; `! <json>`,
//!   the host's own word (`attached`, `exited`).

use std::{
    collections::{BTreeMap, HashMap, VecDeque},
    io::{self, BufRead, BufReader, Write},
    os::unix::{
        fs::{MetadataExt, OpenOptionsExt},
        net::{UnixListener, UnixStream},
    },
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

use serde_json::{Value, json};

/// The most of the adapter's output kept for a drawer that comes back; the
/// oldest lines go first.
pub const JOURNAL: usize = 32 << 20;

/// What the host runs: written by the drawer, read and deleted by the host.
#[derive(Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Spec {
    pub chat: usize,
    /// "claude" or "codex", for the program status.
    pub app: String,
    pub program: String,
    pub cwd: PathBuf,
    /// The whole environment the adapter gets.
    pub env: Vec<(String, String)>,
}

/// The Rex session that hosts chat `chat`'s agent.
pub fn label(chat: usize) -> String {
    format!("drawer-chat-{chat}")
}

/// The chat a Rex session's label names, if it is a host's.
pub fn chat_of(label: &str) -> Option<usize> {
    label.strip_prefix("drawer-chat-")?.parse().ok()
}

fn dir() -> PathBuf {
    PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into())).join("drawer/hosts")
}

/// Where chat `chat`'s host listens.
pub fn socket(chat: usize) -> PathBuf {
    dir().join(format!("chat-{chat}.sock"))
}

fn spec_path(chat: usize) -> PathBuf {
    dir().join(format!("chat-{chat}.json"))
}

/// The labels of the Rex sessions `rex ls --json` printed.
pub fn labels(listed: &str) -> Vec<String> {
    let listed: Value = serde_json::from_str(listed).unwrap_or_default();
    listed["sessions"].as_array().map_or(&[][..], |s| s).iter().filter_map(|s| s["label"].as_str().map(String::from)).collect()
}

/// `rex` on the user's own server, never starting one of its own outside systemd.
fn rex() -> Command {
    let mut command = Command::new("rex");
    command.arg("--autostart=false").stdin(Stdio::null());
    command
}

/// Ends chat `chat`'s host, if it has one: Rex hangs up its terminal, and
/// with it the host and the adapter.
pub fn kill(chat: usize) {
    if std::env::var_os("DRAWER_NO_REX").is_none() {
        rex().arg("kill").arg(label(chat)).stdout(Stdio::null()).stderr(Stdio::null()).status().ok();
    }
    // So the chat's next session does not find the dying one.
    std::fs::remove_file(socket(chat)).ok();
}

/// Kills the hosts of chats not in `keep`, left by an earlier drawer.
pub fn sweep(keep: &[usize]) {
    if std::env::var_os("DRAWER_NO_REX").is_some() {
        return;
    }
    let Ok(out) = rex().args(["ls", "--json"]).stderr(Stdio::null()).output() else { return };
    for chat in labels(&String::from_utf8_lossy(&out.stdout)).iter().filter_map(|l| chat_of(l)) {
        if !keep.contains(&chat) {
            kill(chat);
        }
    }
}

/// Starts a host for `spec` in a Rex session of its own and connects to it,
/// with the hello sent. Fails when Rex is not there to run it.
pub fn launch(spec: &Spec) -> io::Result<BufReader<UnixStream>> {
    if std::env::var_os("DRAWER_NO_REX").is_some() {
        return Err(io::Error::other("DRAWER_NO_REX is set"));
    }
    let dir = dir();
    std::fs::create_dir_all(&dir)?;
    std::fs::set_permissions(&dir, std::os::unix::fs::PermissionsExt::from_mode(0o700))?;
    kill(spec.chat);
    let socket = socket(spec.chat);
    std::fs::remove_file(&socket).ok();
    let path = spec_path(spec.chat);
    let mut file = std::fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&path)?;
    file.write_all(&serde_json::to_vec(spec)?)?;
    let exe = std::env::current_exe()?;
    let out = rex()
        .args(["new", &label(spec.chat), "--shell=none", "--json", "--cwd"])
        .arg(&spec.cwd)
        .arg("--")
        .arg(exe)
        .arg("host")
        .arg(&path)
        .output()
        .map_err(|e| io::Error::new(e.kind(), format!("cannot run rex: {e}")))?;
    if !out.status.success() {
        std::fs::remove_file(&path).ok();
        return Err(io::Error::other(String::from_utf8_lossy(&out.stderr).trim().to_string()));
    }
    let start = Instant::now();
    loop {
        match connect(spec.chat, 0) {
            Ok(Some((stream, _))) => return Ok(stream),
            _ if start.elapsed() < Duration::from_secs(3) => thread::sleep(Duration::from_millis(10)),
            Ok(None) => return Err(io::Error::other("its host did not answer")),
            Err(e) => return Err(e),
        }
    }
}

/// What the host says when the drawer comes back.
#[derive(Debug, Default, PartialEq, serde::Deserialize)]
pub struct Attached {
    /// The highest request id the drawer used.
    pub next_id: u64,
    /// The drawer's requests not answered as of its `from`, with their methods.
    pub requests: Vec<(Value, String)>,
    /// Some of the lines after `from` were dropped from the journal.
    pub lost: bool,
}

/// Connects to chat `chat`'s host and says hello from line `from`; None
/// when it has no host.
pub fn connect(chat: usize, from: u64) -> io::Result<Option<(BufReader<UnixStream>, Attached)>> {
    let mut stream = match UnixStream::connect(socket(chat)) {
        Ok(stream) => stream,
        Err(e) if matches!(e.kind(), io::ErrorKind::NotFound | io::ErrorKind::ConnectionRefused) => return Ok(None),
        Err(e) => return Err(e),
    };
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    writeln!(stream, "{}", json!({ "from": from }))?;
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader.read_line(&mut line)?;
    let Some(Frame::Host(said)) = Frame::parse(line.trim_end()) else {
        return Err(io::Error::other("its host did not say hello"));
    };
    let attached = serde_json::from_value(said["attached"].clone()).map_err(io::Error::other)?;
    reader.get_ref().set_read_timeout(None)?;
    Ok(Some((reader, attached)))
}

/// A line from the host.
#[derive(Debug, PartialEq)]
pub enum Frame<'a> {
    /// The adapter's line `seq`.
    Line(u64, &'a str),
    /// A line sent again: already numbered once.
    Again(&'a str),
    /// The host's own word.
    Host(Value),
}

impl<'a> Frame<'a> {
    pub fn parse(line: &'a str) -> Option<Frame<'a>> {
        let (head, rest) = line.split_once(' ')?;
        match head {
            "~" => Some(Frame::Again(rest)),
            "!" => serde_json::from_str(rest).ok().map(Frame::Host),
            seq => seq.parse().ok().map(|seq| Frame::Line(seq, rest)),
        }
    }
}

/// What the host knows of the conversation, from both directions.
#[derive(Default)]
struct State {
    /// The adapter's lines kept, numbered, and their bytes.
    journal: VecDeque<(u64, String)>,
    bytes: usize,
    seq: u64,
    next_id: u64,
    /// The drawer's requests, by id: method, and the line that answered it.
    asked: HashMap<String, (Value, String, Option<u64>)>,
    /// The agent's requests not answered yet, by the line they came on: id, line.
    asking: BTreeMap<u64, (String, String)>,
    /// The last settings and commands, which the drawer does not save.
    settings: Option<String>,
    commands: Option<String>,
    /// How the last turn ended: "done", or "idle" when it was stopped.
    ended: &'static str,
    /// Its status as last reported.
    status: String,
}

impl State {
    /// An adapter line: numbered and kept; what it means for the requests.
    fn from_agent(&mut self, line: &str) -> u64 {
        self.seq += 1;
        let message: Value = serde_json::from_str(line).unwrap_or_default();
        let id = message.get("id").filter(|id| !id.is_null()).map(Value::to_string);
        match (id, message["method"].as_str()) {
            (Some(id), Some(_)) => {
                self.asking.insert(self.seq, (id, line.to_string()));
            }
            (Some(id), None) => {
                if let Some((_, method, answered)) = self.asked.get_mut(&id) {
                    *answered = Some(self.seq);
                    if method == "session/prompt" {
                        self.ended = if message["result"]["stopReason"] == "cancelled" { "idle" } else { "done" };
                    }
                }
                if message["result"]["configOptions"].is_array() {
                    self.settings = Some(line.to_string());
                }
            }
            (None, _) => match message["params"]["update"]["sessionUpdate"].as_str() {
                Some("config_option_update") => self.settings = Some(line.to_string()),
                Some("available_commands_update") => self.commands = Some(line.to_string()),
                _ => {}
            },
        }
        self.journal.push_back((self.seq, line.to_string()));
        self.bytes += line.len();
        while self.bytes > JOURNAL && self.journal.len() > 1 {
            let (_, old) = self.journal.pop_front().expect("not empty");
            self.bytes -= old.len();
        }
        // Answers older than the journal can never be asked about again.
        let first = self.first();
        self.asked.retain(|_, (_, _, answered)| answered.is_none_or(|at| at >= first));
        self.seq
    }

    /// A drawer line: its requests and its answers to the agent's.
    fn from_drawer(&mut self, line: &str) {
        let message: Value = serde_json::from_str(line).unwrap_or_default();
        let Some(id) = message.get("id").filter(|id| !id.is_null()) else { return };
        match message["method"].as_str() {
            Some(method) => {
                self.next_id = self.next_id.max(id.as_u64().unwrap_or(0));
                self.asked.insert(id.to_string(), (id.clone(), method.to_string(), None));
            }
            None => self.asking.retain(|_, (asked, _)| *asked != id.to_string()),
        }
    }

    /// The oldest line still kept.
    fn first(&self) -> u64 {
        self.journal.front().map_or(self.seq + 1, |(seq, _)| *seq)
    }

    /// What a drawer coming back from line `from` is sent, in order.
    fn attach(&self, from: u64) -> Vec<String> {
        let requests: Vec<(&Value, &String)> = self
            .asked
            .values()
            .filter(|(_, _, answered)| answered.is_none_or(|at| at > from))
            .map(|(id, method, _)| (id, method))
            .collect();
        let lost = from + 1 < self.first() && from < self.seq;
        let attached = json!({ "attached": { "next_id": self.next_id, "requests": requests, "lost": lost } });
        let mut frames = vec![format!("! {attached}")];
        frames.extend(self.settings.iter().chain(&self.commands).map(|line| format!("~ {line}")));
        frames.extend(self.journal.iter().filter(|(seq, _)| *seq > from).map(|(seq, line)| format!("{seq} {line}")));
        frames.extend(self.asking.range(..=from).map(|(_, (_, line))| format!("~ {line}")));
        frames
    }

    /// The program status (OSC 7501) the conversation is in.
    fn status(&self, app: &str) -> String {
        let working = self.asked.values().any(|(_, method, answered)| method == "session/prompt" && answered.is_none());
        let asks = self.asking.values().next_back().map(|(_, line)| serde_json::from_str::<Value>(line).unwrap_or_default());
        let state = match &asks {
            Some(ask) if ask["method"] == "session/request_permission" => {
                let what = ask["params"]["toolCall"]["title"].as_str().unwrap_or("May I run a tool?");
                format!("state=blocked:kind=permission:msg={}", crate::agent::base64(one_line(what).as_bytes()))
            }
            Some(ask) => {
                let what = ask["params"]["message"].as_str().unwrap_or("A question");
                format!("state=blocked:kind=question:msg={}", crate::agent::base64(one_line(what).as_bytes()))
            }
            None if working => "state=working".into(),
            None if self.ended.is_empty() => "state=idle".into(),
            None => format!("state={}", self.ended),
        };
        format!("{state}:app={app}")
    }
}

/// Text for a status message: one line, no control characters, not long.
fn one_line(text: &str) -> String {
    text.chars().map(|c| if c.is_control() { ' ' } else { c }).take(200).collect()
}

/// What a line shows in the terminal, for people: the user's prompts, the
/// agent's words, a line per tool call.
fn readable(line: &str, from_drawer: bool) -> Option<String> {
    let message: Value = serde_json::from_str(line).ok()?;
    if from_drawer {
        let prompt = message["params"]["prompt"].as_array().filter(|_| message["method"] == "session/prompt")?;
        let text: Vec<&str> = prompt.iter().filter_map(|p| p["text"].as_str()).collect();
        return Some(format!("\n\n\x1b[1;35m› {}\x1b[0m\n\n", text.join(" ").replace('\n', "\n  ")));
    }
    let update = &message["params"]["update"];
    match update["sessionUpdate"].as_str()? {
        "agent_message_chunk" if update["_meta"]["claudeCode"]["parentToolUseId"].is_null() => update["content"]["text"].as_str().map(String::from),
        "tool_call" => Some(format!("\n\x1b[2m· {}\x1b[0m\n", one_line(update["title"].as_str().unwrap_or("tool")))),
        _ => None,
    }
}

/// The drawer connected now, if any, and which connection it is.
struct Client {
    stream: Option<UnixStream>,
    generation: u64,
}

/// `drawer host <spec>`: runs the adapter the spec names until it exits.
pub fn main(args: &[String]) -> i32 {
    match run(args.first().map(Path::new)) {
        Ok(code) => code,
        Err(e) => {
            eprintln!("drawer host: {e}");
            // Kept on screen for a moment, for whoever looks at the terminal.
            thread::sleep(Duration::from_secs(5));
            1
        }
    }
}

fn run(spec: Option<&Path>) -> io::Result<i32> {
    let path = spec.ok_or_else(|| io::Error::other("usage: drawer host <spec.json>"))?;
    let spec: Spec = serde_json::from_slice(&std::fs::read(path)?).map_err(io::Error::other)?;
    std::fs::remove_file(path).ok();
    let socket = socket(spec.chat);
    std::fs::remove_file(&socket).ok();
    let listener = UnixListener::bind(&socket)?;
    let inode = std::fs::metadata(&socket)?.ino();
    let mut child = Command::new(&spec.program)
        .env_clear()
        .envs(spec.env.iter().map(|(k, v)| (k, v)))
        .current_dir(&spec.cwd)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| io::Error::new(e.kind(), format!("cannot start {}: {e}", spec.program)))?;
    print!("\x1b]0;drawer chat {} · {}\x07", spec.chat, spec.app);
    println!("\x1b[2mdrawer chat {} · {} in {}\x1b[0m", spec.chat, spec.app, spec.cwd.display());
    let stdin = Arc::new(Mutex::new(child.stdin.take().expect("piped")));
    let stdout = child.stdout.take().expect("piped");
    let stderr = child.stderr.take().expect("piped");
    let state = Arc::new(Mutex::new(State::default()));
    let client = Arc::new(Mutex::new(Client { stream: None, generation: 0 }));
    let app = spec.app.clone();
    report(&state, &app);

    // The adapter's last words, for the drawer if it dies.
    let tail = thread::spawn(move || {
        let mut tail = VecDeque::new();
        for line in BufReader::new(stderr).lines().map_while(Result::ok) {
            tail.push_back(line);
            if tail.len() > 5 {
                tail.pop_front();
            }
        }
        Vec::from(tail).join("\n")
    });

    {
        let (state, client, stdin, app) = (state.clone(), client.clone(), stdin.clone(), app.clone());
        thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let (state, client, stdin, app) = (state.clone(), client.clone(), stdin.clone(), app.clone());
                thread::spawn(move || serve(stream, &state, &client, &stdin, &app));
            }
        });
    }

    for line in BufReader::new(stdout).lines() {
        let Ok(line) = line else { break };
        if let Some(text) = readable(&line, false) {
            print!("{text}");
            io::stdout().flush().ok();
        }
        {
            // Numbered and sent under one lock, so an attach never misses or repeats it.
            let mut state = state.lock().unwrap();
            let seq = state.from_agent(&line);
            let mut client = client.lock().unwrap();
            if let Some(stream) = &mut client.stream
                && writeln!(stream, "{seq} {line}").is_err()
            {
                client.stream = None;
            }
        }
        report(&state, &app);
    }
    let status = child.wait()?;
    let stderr = tail.join().unwrap_or_default();
    let word = json!({ "exited": { "stderr": (!stderr.is_empty()).then_some(&stderr) } });
    if let Some(stream) = &mut client.lock().unwrap().stream {
        writeln!(stream, "! {word}").ok();
    }
    // Only its own socket: a newer host may have taken the name.
    if std::fs::metadata(&socket).is_ok_and(|m| m.ino() == inode) {
        std::fs::remove_file(&socket).ok();
    }
    let state = if status.success() { "done" } else { "error" };
    print!("\x1b]7501;state={state}:app={app}\x1b\\");
    println!("\n\x1b[2m{} ended ({status})\x1b[0m", spec.app);
    Ok(status.code().unwrap_or(1))
}

/// Tells the terminal the conversation's status, when it changed.
fn report(state: &Arc<Mutex<State>>, app: &str) {
    let mut state = state.lock().unwrap();
    let status = state.status(app);
    if status != state.status {
        print!("\x1b]7501;{status}\x1b\\");
        io::stdout().flush().ok();
        state.status = status;
    }
}

/// One drawer's connection: the hello, what it missed, then its lines to the adapter.
fn serve(stream: UnixStream, state: &Arc<Mutex<State>>, client: &Arc<Mutex<Client>>, stdin: &Mutex<std::process::ChildStdin>, app: &str) {
    stream.set_read_timeout(Some(Duration::from_secs(2))).ok();
    let Ok(mut writer) = stream.try_clone() else { return };
    let mut reader = BufReader::new(stream);
    let mut hello = String::new();
    if reader.read_line(&mut hello).is_err() {
        return;
    }
    let from = serde_json::from_str::<Value>(&hello).ok().and_then(|h| h["from"].as_u64()).unwrap_or(0);
    let generation = {
        let state = state.lock().unwrap();
        let mut client = client.lock().unwrap();
        for frame in state.attach(from) {
            if writeln!(writer, "{frame}").is_err() {
                return;
            }
        }
        // One drawer at a time: the newest.
        if let Some(old) = client.stream.take() {
            old.shutdown(std::net::Shutdown::Both).ok();
        }
        client.stream = Some(writer);
        client.generation += 1;
        client.generation
    };
    reader.get_ref().set_read_timeout(None).ok();
    for line in reader.lines().map_while(Result::ok) {
        if let Some(text) = readable(&line, true) {
            print!("{text}");
        }
        state.lock().unwrap().from_drawer(&line);
        let mut stdin = stdin.lock().unwrap();
        if writeln!(stdin, "{line}").and_then(|()| stdin.flush()).is_err() {
            break;
        }
        drop(stdin);
        report(state, app);
    }
    let mut client = client.lock().unwrap();
    if client.generation == generation {
        client.stream = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_map_chats_to_sessions_and_back() {
        assert_eq!(label(12), "drawer-chat-12");
        assert_eq!(chat_of(&label(12)), Some(12));
        assert_eq!(chat_of("drawer-chat-x"), None);
        assert_eq!(chat_of("work"), None);
        assert!(socket(12).ends_with("drawer/hosts/chat-12.sock"));
        let listed = r#"{"sessions":[{"session_id":"s1","label":"drawer-chat-3"},{"session_id":"s2","label":"work"}]}"#;
        assert_eq!(labels(listed), ["drawer-chat-3", "work"]);
        assert!(labels("not json").is_empty());
    }

    #[test]
    fn frames_parse() {
        assert_eq!(Frame::parse(r#"7 {"a":1}"#), Some(Frame::Line(7, r#"{"a":1}"#)));
        assert_eq!(Frame::parse(r#"~ {"a":1}"#), Some(Frame::Again(r#"{"a":1}"#)));
        assert_eq!(Frame::parse(r#"! {"exited":{}}"#), Some(Frame::Host(json!({ "exited": {} }))));
        assert_eq!(Frame::parse("{}"), None);
        assert_eq!(Frame::parse("x {}"), None);
    }

    /// A turn with a permission asked, the drawer gone part way.
    fn conversation() -> State {
        let mut s = State::default();
        s.from_drawer(r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#);
        s.from_agent(r#"{"jsonrpc":"2.0","id":1,"result":{}}"#); // 1
        s.from_drawer(r#"{"jsonrpc":"2.0","id":2,"method":"session/new","params":{}}"#);
        s.from_agent(r#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"s","configOptions":[]}}"#); // 2
        s.from_drawer(r#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[]}}"#);
        s.from_agent(r#"{"jsonrpc":"2.0","method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"text":"Hi"}}}}"#); // 3
        s.from_agent(r#"{"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"toolCall":{"title":"ls"}}}"#); // 4
        s
    }

    #[test]
    fn a_drawer_back_gets_what_it_missed_and_what_is_pending() {
        let s = conversation();
        assert_eq!(s.status("claude"), format!("state=blocked:kind=permission:msg={}:app=claude", crate::agent::base64(b"ls")));
        let frames = s.attach(4);
        let attached: Value = serde_json::from_str(frames[0].strip_prefix("! ").unwrap()).unwrap();
        assert_eq!(attached["attached"]["next_id"], 3);
        assert_eq!(attached["attached"]["requests"], json!([[3, "session/prompt"]]));
        assert_eq!(attached["attached"]["lost"], false);
        // The settings again, nothing new, then the permission still waiting.
        assert!(frames[1].starts_with("~ ") && frames[1].contains("configOptions"));
        assert_eq!(frames.len(), 3);
        assert!(frames[2].starts_with("~ ") && frames[2].contains("request_permission"));

        // From before the permission: it comes in the replay, not again.
        let frames = s.attach(3);
        assert_eq!(frames.len(), 3);
        assert!(frames[2].starts_with("4 ") && frames[2].contains("request_permission"));
    }

    #[test]
    fn answers_and_turn_ends_are_tracked() {
        let mut s = conversation();
        s.from_drawer(r#"{"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"selected","optionId":"allow"}}}"#);
        assert_eq!(s.status("claude"), "state=working:app=claude");
        s.from_agent(r#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#); // 5
        assert_eq!(s.status("claude"), "state=done:app=claude");
        // Back from before the answer to the prompt: it is still one to end the turn with.
        let attached: Value = serde_json::from_str(s.attach(4)[0].strip_prefix("! ").unwrap()).unwrap();
        assert_eq!(attached["attached"]["requests"], json!([[3, "session/prompt"]]));
        // Back after it: nothing pending, nothing again.
        let frames = s.attach(5);
        let attached: Value = serde_json::from_str(frames[0].strip_prefix("! ").unwrap()).unwrap();
        assert_eq!(attached["attached"]["requests"], json!([]));
        assert_eq!(frames.len(), 2, "{frames:?}");
    }

    #[test]
    fn the_journal_drops_its_oldest_lines_and_says_so() {
        let mut s = State::default();
        let big = format!(r#"{{"jsonrpc":"2.0","method":"x","params":{{"pad":"{}"}}}}"#, "a".repeat(JOURNAL / 2));
        for _ in 0..3 {
            s.from_agent(&big);
        }
        assert_eq!(s.first(), 3);
        let attached: Value = serde_json::from_str(s.attach(0)[0].strip_prefix("! ").unwrap()).unwrap();
        assert_eq!(attached["attached"]["lost"], true);
        let attached: Value = serde_json::from_str(s.attach(2)[0].strip_prefix("! ").unwrap()).unwrap();
        assert_eq!(attached["attached"]["lost"], false);
    }

    #[test]
    fn the_terminal_shows_prompts_words_and_tools() {
        let prompt = r#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Hi"}]}}"#;
        assert!(readable(prompt, true).unwrap().contains("› Hi"));
        let words = r#"{"method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"text":"Hello"}}}}"#;
        assert_eq!(readable(words, false).as_deref(), Some("Hello"));
        let tool = r#"{"method":"session/update","params":{"update":{"sessionUpdate":"tool_call","title":"ls\n-la"}}}"#;
        assert!(readable(tool, false).unwrap().contains("· ls -la"));
        assert_eq!(readable(r#"{"id":1,"result":{}}"#, false), None);
    }
}
