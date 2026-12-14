//! The prompt editor is a real Neovim: one embedded `nvim --clean`, a
//! buffer per chat. Keys go in as fire-and-forget notifications and
//! nvim.lua pushes back each buffer's text, cursor and mode when they
//! change, so the drawer never waits on Neovim (a half-typed command like
//! `"` would otherwise stall it). Neovim's own screen is never drawn.

use std::{
    io::{self, BufReader, BufWriter, Read, Write},
    ops::Range,
    process::{ChildStdin, Command, Stdio},
};

use gpui::Keystroke;

const LUA: &str = include_str!("nvim.lua");

/// What Neovim reports.
pub enum Event {
    /// A buffer's text, the caret as a byte offset, the mode ("i", "n",
    /// "v", …) and the visual selection.
    State { name: String, text: String, cursor: usize, mode: String, selection: Option<Range<usize>> },
    /// Ctrl+Enter (Enter in a title): the buffer's text, now cleared.
    Submit { name: String, text: String },
    /// Escape in normal mode, in a title.
    Cancel { name: String },
    /// `:q`: hide the drawer.
    Hide,
    /// Neovim quit (`:q!` gets past the `:q` alias): start another.
    Exited,
}

pub struct Nvim {
    stdin: BufWriter<ChildStdin>,
}

impl Nvim {
    pub fn spawn() -> io::Result<(Self, smol::channel::Receiver<Event>)> {
        let mut child = Command::new("nvim")
            .args(["--embed", "--headless", "--clean", "-n", "-i", "NONE"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()?;
        let stdout = child.stdout.take().expect("piped");
        let (tx, rx) = smol::channel::unbounded();
        std::thread::spawn(move || {
            let mut reader = BufReader::new(stdout);
            // Ends when Neovim does; it exits when the drawer closes its stdin.
            while let Ok(message) = Value::read(&mut reader) {
                if let Some(event) = event(message) {
                    if tx.send_blocking(event).is_err() {
                        return;
                    }
                }
            }
            tx.send_blocking(Event::Exited).ok();
        });
        let mut nvim = Self { stdin: BufWriter::new(child.stdin.take().expect("piped")) };
        nvim.notify("nvim_exec_lua", vec![LUA.into(), Value::Array(vec![])]);
        Ok((nvim, rx))
    }

    /// Keys, in Neovim's notation (`<C-r>`, `<Esc>`, `x`).
    pub fn input(&mut self, keys: &str) {
        self.notify("nvim_input", vec![keys.into()]);
    }

    /// Shows the buffer `name`, replacing its text if `text` is given, edited
    /// as `how` says. See Drawer.open in nvim.lua.
    pub fn open(&mut self, name: &str, text: Option<&str>, how: Editing) {
        // Out of any half-typed command first, so the open runs at once.
        self.input("<C-\\><C-n>");
        let text = text.map_or(Value::Nil, Value::from);
        let how = Value::Map(vec![
            // Without vim there is only insert mode.
            ("insert".into(), (how.insert || !how.vim).into()),
            ("single_line".into(), how.single_line.into()),
            ("cancels".into(), how.cancels.into()),
            ("vim".into(), how.vim.into()),
        ]);
        self.lua("Drawer.open(...)", vec![name.into(), text, how]);
    }

    /// Replaces the shown buffer's text and puts the caret at byte `at`, in
    /// insert mode: a completion written in.
    pub fn replace(&mut self, text: &str, at: usize) {
        self.input("<C-\\><C-n>");
        self.lua("Drawer.replace(...)", vec![text.into(), Value::Int(at as i64)]);
    }

    /// Replaces the text of buffer `name`, which need not be the one shown.
    pub fn set(&mut self, name: &str, text: &str) {
        self.lua("Drawer.set(...)", vec![name.into(), text.into()]);
    }

    /// Sends the shown buffer, as Ctrl+Enter does.
    pub fn submit(&mut self) {
        self.input("<C-\\><C-n>");
        self.lua("Drawer.submit()", vec![]);
    }

    pub fn drop_buffer(&mut self, name: &str) {
        self.lua("Drawer.drop(...)", vec![name.into()]);
    }

    fn lua(&mut self, code: &str, args: Vec<Value>) {
        self.notify("nvim_exec_lua", vec![code.into(), Value::Array(args)]);
    }

    fn notify(&mut self, method: &str, params: Vec<Value>) {
        let message = Value::Array(vec![Value::Int(2), method.into(), Value::Array(params)]);
        let mut bytes = Vec::new();
        message.write(&mut bytes);
        if let Err(e) = self.stdin.write_all(&bytes).and_then(|_| self.stdin.flush()) {
            eprintln!("drawer: neovim is gone: {e}");
        }
    }
}

fn event(message: Value) -> Option<Event> {
    let Value::Array(message) = message else { return None };
    // Only notifications: [2, method, params].
    let [Value::Int(2), Value::Str(method), Value::Array(params)] = &message[..] else { return None };
    let str_at = |i: usize| match params.get(i) {
        Some(Value::Str(s)) => Some(s.clone()),
        _ => None,
    };
    let int_at = |v: Option<&Value>| match v {
        Some(Value::Int(n)) => Some(*n as usize),
        _ => None,
    };
    match method.as_str() {
        "state" => Some(Event::State {
            name: str_at(0)?,
            text: str_at(1)?,
            cursor: int_at(params.get(2))?,
            mode: str_at(3)?,
            selection: match params.get(4) {
                Some(Value::Array(range)) => Some(int_at(range.first())?..int_at(range.get(1))?),
                _ => None,
            },
        }),
        "submit" => Some(Event::Submit { name: str_at(0)?, text: str_at(1)? }),
        "cancel" => Some(Event::Cancel { name: str_at(0)? }),
        "hide" => Some(Event::Hide),
        "nvim_error_event" => {
            eprintln!("drawer: neovim: {:?}", params.get(1));
            None
        }
        _ => None,
    }
}

/// A key press in Neovim's notation, or None for keys it should not get
/// (Super chords belong to i3).
pub fn notation(key: &Keystroke) -> Option<String> {
    let m = &key.modifiers;
    if m.platform {
        return None;
    }
    let function_key;
    let named = match key.key.as_str() {
        "enter" => "CR",
        "escape" => "Esc",
        "backspace" => "BS",
        "tab" => "Tab",
        "delete" => "Del",
        "insert" => "Insert",
        "space" => "Space",
        "left" => "Left",
        "right" => "Right",
        "up" => "Up",
        "down" => "Down",
        "home" => "Home",
        "end" => "End",
        "pageup" => "PageUp",
        "pagedown" => "PageDown",
        "<" => "lt",
        "\\" => "Bslash",
        "|" => "Bar",
        k if k.len() > 1 && k.starts_with('f') && k[1..].parse::<u8>().is_ok() => {
            function_key = k.to_uppercase();
            &function_key
        }
        _ => "",
    };
    let chord = m.control || m.alt;
    if named.is_empty() && !chord {
        // A plain character, shifted or not.
        let typed = key.key_char.clone().unwrap_or_else(|| key.key.clone());
        return Some(if typed == "<" { "<lt>".into() } else { typed });
    }
    let mut out = String::from("<");
    if m.control {
        out.push_str("C-");
    }
    if m.alt {
        out.push_str("M-");
    }
    if m.shift && (!named.is_empty() || key.key.len() > 1) {
        out.push_str("S-");
    }
    out.push_str(if named.is_empty() { &key.key } else { named });
    out.push('>');
    Some(out)
}

/// How a buffer is edited.
#[derive(Clone, Copy, Debug)]
pub struct Editing {
    /// Shown in insert mode (else as it was left).
    pub insert: bool,
    /// One line, as a title: Enter submits it. Otherwise Ctrl+Enter does.
    pub single_line: bool,
    /// Escape in normal mode (any Escape without vim) gives up on it.
    pub cancels: bool,
    /// Vim editing; without it, a plain text field always in insert mode.
    pub vim: bool,
}

impl Editing {
    /// A field typed into at once that Escape gives up on: a title or the search.
    pub fn field(vim: bool) -> Self {
        Self { insert: true, single_line: true, cancels: true, vim }
    }
}

/// The little of MessagePack that talking to Neovim needs.
#[derive(Debug, PartialEq)]
enum Value {
    Nil,
    Bool(bool),
    Int(i64),
    Float(f64),
    Str(String),
    Bin(Vec<u8>),
    Array(Vec<Value>),
    Map(Vec<(Value, Value)>),
    Ext(i8, Vec<u8>),
}

impl From<&str> for Value {
    fn from(s: &str) -> Self {
        Value::Str(s.into())
    }
}

impl From<bool> for Value {
    fn from(b: bool) -> Self {
        Value::Bool(b)
    }
}

impl Value {
    fn write(&self, out: &mut Vec<u8>) {
        fn len(out: &mut Vec<u8>, n: usize, fix: u8, fix_max: usize, sized: [u8; 3]) {
            if n <= fix_max {
                out.push(fix | n as u8);
            } else if sized[0] != 0 && n < 0x100 {
                out.extend([sized[0], n as u8]);
            } else if n < 0x10000 {
                out.push(sized[1]);
                out.extend((n as u16).to_be_bytes());
            } else {
                out.push(sized[2]);
                out.extend((n as u32).to_be_bytes());
            }
        }
        match self {
            Value::Nil => out.push(0xc0),
            Value::Bool(b) => out.push(if *b { 0xc3 } else { 0xc2 }),
            Value::Int(n) if (0..0x80).contains(n) => out.push(*n as u8),
            Value::Int(n) => {
                out.push(0xd3);
                out.extend(n.to_be_bytes());
            }
            Value::Float(f) => {
                out.push(0xcb);
                out.extend(f.to_be_bytes());
            }
            Value::Str(s) => {
                len(out, s.len(), 0xa0, 31, [0xd9, 0xda, 0xdb]);
                out.extend(s.as_bytes());
            }
            Value::Bin(b) => {
                len(out, b.len(), 0, 0, [0xc4, 0xc5, 0xc6]);
                out.extend(b);
            }
            Value::Array(items) => {
                len(out, items.len(), 0x90, 15, [0, 0xdc, 0xdd]);
                items.iter().for_each(|v| v.write(out));
            }
            Value::Map(pairs) => {
                len(out, pairs.len(), 0x80, 15, [0, 0xde, 0xdf]);
                for (k, v) in pairs {
                    k.write(out);
                    v.write(out);
                }
            }
            Value::Ext(kind, data) => {
                len(out, data.len(), 0, 0, [0xc7, 0xc8, 0xc9]);
                out.push(*kind as u8);
                out.extend(data);
            }
        }
    }

    fn read(r: &mut impl Read) -> io::Result<Value> {
        fn bytes<const N: usize>(r: &mut impl Read) -> io::Result<[u8; N]> {
            let mut b = [0; N];
            r.read_exact(&mut b)?;
            Ok(b)
        }
        fn vec(r: &mut impl Read, n: usize) -> io::Result<Vec<u8>> {
            let mut b = vec![0; n];
            r.read_exact(&mut b)?;
            Ok(b)
        }
        fn str(r: &mut impl Read, n: usize) -> io::Result<Value> {
            Ok(Value::Str(String::from_utf8_lossy(&vec(r, n)?).into_owned()))
        }
        fn array(r: &mut impl Read, n: usize) -> io::Result<Value> {
            (0..n).map(|_| Value::read(r)).collect::<io::Result<_>>().map(Value::Array)
        }
        fn map(r: &mut impl Read, n: usize) -> io::Result<Value> {
            (0..n).map(|_| Ok((Value::read(r)?, Value::read(r)?))).collect::<io::Result<_>>().map(Value::Map)
        }
        fn ext(r: &mut impl Read, n: usize) -> io::Result<Value> {
            let [kind] = bytes(r)?;
            Ok(Value::Ext(kind as i8, vec(r, n)?))
        }
        let u8_ = |r: &mut _| bytes::<1>(r).map(|b| b[0] as usize);
        let u16_ = |r: &mut _| bytes::<2>(r).map(|b| u16::from_be_bytes(b) as usize);
        let u32_ = |r: &mut _| bytes::<4>(r).map(|b| u32::from_be_bytes(b) as usize);
        let [tag] = bytes(r)?;
        Ok(match tag {
            0x00..=0x7f => Value::Int(tag as i64),
            0x80..=0x8f => map(r, (tag & 0x0f) as usize)?,
            0x90..=0x9f => array(r, (tag & 0x0f) as usize)?,
            0xa0..=0xbf => str(r, (tag & 0x1f) as usize)?,
            0xc0 => Value::Nil,
            0xc2 => Value::Bool(false),
            0xc3 => Value::Bool(true),
            0xc4 => {
                let n = u8_(r)?;
                Value::Bin(vec(r, n)?)
            }
            0xc5 => {
                let n = u16_(r)?;
                Value::Bin(vec(r, n)?)
            }
            0xc6 => {
                let n = u32_(r)?;
                Value::Bin(vec(r, n)?)
            }
            0xc7 => {
                let n = u8_(r)?;
                ext(r, n)?
            }
            0xc8 => {
                let n = u16_(r)?;
                ext(r, n)?
            }
            0xc9 => {
                let n = u32_(r)?;
                ext(r, n)?
            }
            0xca => Value::Float(f32::from_be_bytes(bytes(r)?) as f64),
            0xcb => Value::Float(f64::from_be_bytes(bytes(r)?)),
            0xcc => Value::Int(u8_(r)? as i64),
            0xcd => Value::Int(u16_(r)? as i64),
            0xce => Value::Int(u32_(r)? as i64),
            0xcf => Value::Int(u64::from_be_bytes(bytes(r)?) as i64),
            0xd0 => Value::Int(i8::from_be_bytes(bytes(r)?) as i64),
            0xd1 => Value::Int(i16::from_be_bytes(bytes(r)?) as i64),
            0xd2 => Value::Int(i32::from_be_bytes(bytes(r)?) as i64),
            0xd3 => Value::Int(i64::from_be_bytes(bytes(r)?)),
            0xd4 => ext(r, 1)?,
            0xd5 => ext(r, 2)?,
            0xd6 => ext(r, 4)?,
            0xd7 => ext(r, 8)?,
            0xd8 => ext(r, 16)?,
            0xd9 => {
                let n = u8_(r)?;
                str(r, n)?
            }
            0xda => {
                let n = u16_(r)?;
                str(r, n)?
            }
            0xdb => {
                let n = u32_(r)?;
                str(r, n)?
            }
            0xdc => {
                let n = u16_(r)?;
                array(r, n)?
            }
            0xdd => {
                let n = u32_(r)?;
                array(r, n)?
            }
            0xde => {
                let n = u16_(r)?;
                map(r, n)?
            }
            0xdf => {
                let n = u32_(r)?;
                map(r, n)?
            }
            0xe0..=0xff => Value::Int(tag as i8 as i64),
            0xc1 => return Err(io::Error::new(io::ErrorKind::InvalidData, "msgpack: 0xc1")),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn messagepack_round_trips() {
        let long = "x".repeat(300);
        let value = Value::Array(vec![
            Value::Nil,
            Value::Bool(true),
            Value::Int(5),
            Value::Int(-3),
            Value::Int(1 << 40),
            Value::Float(1.5),
            "hé".into(),
            long.as_str().into(),
            Value::Bin(vec![1, 2]),
            Value::Map(vec![("k".into(), Value::Int(200))]),
            Value::Ext(0, vec![7]),
            Value::Array((0..20).map(Value::Int).collect()),
        ]);
        let mut bytes = Vec::new();
        value.write(&mut bytes);
        assert_eq!(Value::read(&mut &bytes[..]).unwrap(), value);
    }

    #[test]
    fn state_notifications_become_events() {
        let message = Value::Array(vec![
            Value::Int(2),
            "state".into(),
            Value::Array(vec![
                "chat-1".into(),
                "hi".into(),
                Value::Int(1),
                "v".into(),
                Value::Array(vec![Value::Int(0), Value::Int(2)]),
            ]),
        ]);
        let Some(Event::State { name, cursor, mode, selection, .. }) = event(message) else {
            panic!("not a state")
        };
        assert_eq!((name.as_str(), cursor, mode.as_str(), selection), ("chat-1", 1, "v", Some(0..2)));
    }

    #[test]
    fn keys_read_as_neovim_notation() {
        let key = |s: &str| notation(&Keystroke::parse(s).unwrap());
        assert_eq!(key("a").as_deref(), Some("a"));
        assert_eq!(key("enter").as_deref(), Some("<CR>"));
        assert_eq!(key("ctrl-enter").as_deref(), Some("<C-CR>"));
        assert_eq!(key("shift-tab").as_deref(), Some("<S-Tab>"));
        assert_eq!(key("ctrl-r").as_deref(), Some("<C-r>"));
        assert_eq!(key("alt-b").as_deref(), Some("<M-b>"));
        assert_eq!(key("f5").as_deref(), Some("<F5>"));
        assert_eq!(key("super-a"), None);
    }
}
