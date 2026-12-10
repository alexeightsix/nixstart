//! One drawer at a time. A running drawer listens on a socket; starting
//! another hands it a request instead of opening a second window.

use std::{
    io::{BufRead, BufReader, Write},
    os::unix::net::{UnixListener, UnixStream},
    path::PathBuf,
    sync::mpsc::{Receiver, channel},
};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Request {
    /// $mod+a, or $mod+Shift+a with `push`: show or hide the drawer.
    Toggle { push: bool },
    /// $mod+n: show the drawer, or start another chat in it.
    NewChat,
    /// The bar's block, or a notification: show the chat that wants the user.
    Attend,
}

impl Request {
    const ALL: [Self; 4] = [Self::Toggle { push: false }, Self::Toggle { push: true }, Self::NewChat, Self::Attend];

    fn name(self) -> &'static str {
        match self {
            Self::Toggle { push: false } => "toggle",
            Self::Toggle { push: true } => "toggle-push",
            Self::NewChat => "new-chat",
            Self::Attend => "attend",
        }
    }

    fn parse(line: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|r| r.name() == line.trim())
    }
}

fn socket() -> PathBuf {
    let dir = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into());
    PathBuf::from(dir).join("drawer.sock")
}

/// Hands `request` to the running drawer. False when none is running.
pub fn send(request: Request) -> bool {
    UnixStream::connect(socket())
        .and_then(|mut stream| writeln!(stream, "{}", request.name()))
        .is_ok()
}

/// Listens for requests from later starts. Call after `send` came back
/// false; the socket left by a drawer that crashed is replaced.
pub fn listen() -> std::io::Result<Receiver<Request>> {
    let path = socket();
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path)?;
    let (tx, rx) = channel();
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let mut line = String::new();
            if BufReader::new(stream).read_line(&mut line).is_ok()
                && let Some(request) = Request::parse(&line)
                && tx.send(request).is_err()
            {
                break;
            }
        }
    });
    Ok(rx)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requests_round_trip_by_name() {
        for request in Request::ALL {
            assert_eq!(Request::parse(&format!("{}\n", request.name())), Some(request));
        }
        assert_eq!(Request::parse("bogus"), None);
    }
}
