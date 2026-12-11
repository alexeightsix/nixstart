//! One drawer at a time, and its control socket. A running drawer listens
//! on a socket; starting another hands it a bare word (`toggle`,
//! `toggle-push`, `new-chat`, `attend`) instead of opening a second window.
//! Other programs send one JSON request per line on the same socket
//! (drawer/action.rs, drawer/query.rs) and get one JSON line back for each;
//! `drawer ctl` is that client.

use std::{
    io::{BufRead, BufReader, Write},
    os::unix::{
        fs::PermissionsExt,
        net::{UnixListener, UnixStream},
    },
    path::PathBuf,
    sync::mpsc::{Receiver, Sender, channel},
};

use serde_json::{Value, json};

use crate::drawer::{Query, Reply, Request, respond};

/// A request for the drawer, and where its answer goes.
pub struct Call {
    pub request: Request,
    pub reply: Reply,
}

fn socket() -> PathBuf {
    let dir = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into());
    PathBuf::from(dir).join("drawer.sock")
}

/// Hands a bare word to the running drawer. False when none is running.
pub fn send(word: &str) -> bool {
    UnixStream::connect(socket()).and_then(|mut stream| writeln!(stream, "{word}")).is_ok()
}

/// Listens for requests. Call after `send` came back false; the socket left
/// by a drawer that crashed is replaced.
pub fn listen() -> std::io::Result<Receiver<Call>> {
    let path = socket();
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path)?;
    // Requests can run commands as the user: only the user may connect,
    // even where the folder is shared (the /tmp fallback).
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    let (tx, rx) = channel();
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let tx = tx.clone();
            // A connection waiting on a turn (`wait`) must not hold up the others.
            std::thread::spawn(move || serve(stream, &tx));
        }
    });
    Ok(rx)
}

/// Answers a connection's requests in turn, a line each.
fn serve(stream: UnixStream, calls: &Sender<Call>) {
    let Ok(mut out) = stream.try_clone() else { return };
    for line in BufReader::new(stream).lines().map_while(Result::ok) {
        if line.trim().is_empty() {
            continue;
        }
        // The bare words of $mod+a and the rest get no answer, as before.
        let json = line.trim_start().starts_with('{');
        let answer = match Request::parse(&line) {
            Ok(request) => {
                let (reply, answer) = channel();
                if calls.send(Call { request, reply }).is_err() {
                    return;
                }
                if !json {
                    continue;
                }
                answer.recv().unwrap_or_else(|_| respond(Err("the drawer did not answer".into())))
            }
            Err(error) => respond(Err(error)),
        };
        if json && writeln!(out, "{answer}").is_err() {
            return;
        }
    }
}

const USAGE: &str = "usage: drawer ctl '<json request>'
       drawer ctl <action or query> [<text>] [--<field> <value>]... [--wait [--timeout <seconds>]]
e.g.   drawer ctl state
       drawer ctl send \"hello\" --chat 3 --wait
       drawer ctl rename \"Notes\" --chat 2
See the drawer skill (packages/drawer/skill/SKILL.md) for every action and query.";

/// `drawer ctl`: sends one request to the running drawer and prints its
/// answer; 0 if it was ok. It never starts a drawer.
pub fn ctl(args: &[String]) -> i32 {
    let (request, wait) = match ctl_request(args) {
        Ok(parsed) => parsed,
        Err(e) => {
            eprintln!("drawer ctl: {e}\n{USAGE}");
            return 2;
        }
    };
    let Ok(mut stream) = UnixStream::connect(socket()) else {
        eprintln!("drawer ctl: no drawer is running");
        return 1;
    };
    let Ok(reader) = stream.try_clone() else { return 1 };
    let mut lines = BufReader::new(reader).lines();
    let mut ask = |request: &Value| -> Value {
        let answer = writeln!(stream, "{request}").ok().and_then(|_| lines.next()?.ok());
        answer.and_then(|line| serde_json::from_str(&line).ok()).unwrap_or_else(|| {
            json!({ "ok": false, "error": "no answer: is the running drawer older than this drawer ctl?" })
        })
    };
    let mut answer = ask(&request);
    if let Some(timeout) = wait
        && answer["ok"] == true
    {
        answer = ask(&json!({ "query": "wait", "chat": answer["chat"], "timeout": timeout }));
    }
    println!("{answer}");
    if answer["ok"] == true { 0 } else { 1 }
}

/// `drawer ctl`'s arguments as a request, and the wait to follow it with
/// (`--wait`, its timeout or null for the default). A request in JSON goes
/// as it is; otherwise the first word names an action or a query, `--key
/// value` adds a field (a number, bool, list or null where it reads as
/// one), and a lone word fills the field it obviously means (`send "hi"`).
pub fn ctl_request(args: &[String]) -> Result<(Value, Option<Value>), String> {
    let (name, rest) = args.split_first().ok_or("nothing to do")?;
    if name.trim_start().starts_with('{') {
        if !rest.is_empty() {
            return Err("a request in JSON takes nothing after it".into());
        }
        return serde_json::from_str(name).map(|v| (v, None)).map_err(|e| format!("not JSON: {e}"));
    }
    let kind = if Query::NAMES.contains(&name.as_str()) { "query" } else { "action" };
    let mut request = serde_json::Map::new();
    request.insert(kind.into(), name.as_str().into());
    let (mut wait, mut timeout) = (false, Value::Null);
    let mut args = rest.iter();
    while let Some(arg) = args.next() {
        let (key, value) = match arg.strip_prefix("--") {
            Some("wait") => {
                wait = true;
                continue;
            }
            Some("timeout") => {
                let seconds = args.next().and_then(|s| s.parse::<f64>().ok()).ok_or("--timeout needs seconds")?;
                timeout = seconds.into();
                continue;
            }
            Some(key) => (key, args.next().ok_or_else(|| format!("--{key} needs a value"))?),
            None => (positional(name).ok_or_else(|| format!("{name} takes no {arg:?}"))?, arg),
        };
        // Text stays text, even "42" or "true".
        let text = matches!(key, "text" | "title" | "query" | "pattern" | "command" | "keys" | "setting" | "value" | "option" | "session" | "path" | "folder");
        let value = if text { Value::from(value.as_str()) } else { serde_json::from_str(value).unwrap_or_else(|_| value.as_str().into()) };
        if request.insert(key.into(), value).is_some() {
            return Err(format!("{key} is given twice"));
        }
    }
    Ok((Value::Object(request), wait.then_some(timeout)))
}

/// The field a lone word fills, for the actions and queries that have one.
fn positional(name: &str) -> Option<&'static str> {
    Some(match name {
        "send" | "set_prompt" => "text",
        "rename" => "title",
        "search" => "query",
        "files" => "pattern",
        "shell" => "command",
        "keys" => "keys",
        "open" => "chat",
        "import" => "session",
        "export" => "path",
        "set_folder" => "folder",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(args: &[&str]) -> Result<(Value, Option<Value>), String> {
        ctl_request(&args.iter().map(|s| s.to_string()).collect::<Vec<_>>())
    }

    #[test]
    fn ctl_arguments_become_requests() {
        assert_eq!(parse(&["state"]), Ok((json!({ "query": "state" }), None)));
        assert_eq!(parse(&["new_chat"]), Ok((json!({ "action": "new_chat" }), None)));
        assert_eq!(
            parse(&["send", "42", "--chat", "3", "--wait", "--timeout", "30"]),
            Ok((json!({ "action": "send", "text": "42", "chat": 3 }), Some(json!(30.))))
        );
        assert_eq!(parse(&["send", "hi", "--wait"]).unwrap().1, Some(Value::Null));
        assert_eq!(
            parse(&["attach", "--files", r#"["/tmp/a.png"]"#]),
            Ok((json!({ "action": "attach", "files": ["/tmp/a.png"] }), None))
        );
        assert_eq!(parse(&["answer", "--choice", "allow"]).unwrap().0["choice"], json!("allow"));
        assert_eq!(parse(&[r#"{"query":"messages","from":2}"#]), Ok((json!({ "query": "messages", "from": 2 }), None)));
        assert!(parse(&[]).is_err());
        assert!(parse(&["hide", "now"]).is_err());
        assert!(parse(&["send", "a", "b"]).is_err());
        assert!(parse(&["rename", "--chat"]).is_err());
    }

    #[test]
    fn ctl_requests_parse_as_the_drawer_reads_them() {
        let (request, _) = parse(&["rename", "Notes", "--chat", "2"]).unwrap();
        assert!(Request::parse(&request.to_string()).is_ok());
        let (request, _) = parse(&["wait", "--timeout_typo", "1"]).unwrap();
        assert!(Request::parse(&request.to_string()).is_err());
    }
}
