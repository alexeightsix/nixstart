//! Voice: replies read aloud, and talking instead of typing, with models that
//! run on this machine (voice/default.nix). Nothing said or heard leaves it,
//! and what the mic hears is never in a file.

use std::{
    fs::File,
    hash::{Hash, Hasher},
    io::{BufRead, BufReader, Read, Seek, SeekFrom, Write},
    net::TcpListener,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::Relaxed},
        mpsc::{self, RecvTimeoutError},
    },
    time::{Duration, Instant},
};

use serde_json::Value;

/// How long the voice waits for more to read before it gives its 1 GB of memory back.
const IDLE: Duration = Duration::from_secs(300);
/// The longest the mic stays open, in bytes: 10 minutes of 16 kHz s16.
const LONGEST: usize = 10 * 60 * 32_000;
/// Below this level (0 to 1) there is no voice in what the mic heard.
pub const SILENCE: f32 = 0.01;
/// The quiet after words that ends dictation, in bytes: 1.5 s ("types in the
/// text input without having to press anything").
const PAUSE: usize = 3 * 16_000;

/// The voices the speech engine publishes, the same names in each language
/// (voice/voices.nix fetches them).
pub const VOICES: [&str; 27] = [
    "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "daan", "eponine", "estelle", "eve", "fantine", "george", "giovanni",
    "jane", "javert", "jean", "juergen", "lola", "marius", "mary", "michael", "paul", "peter_yearsley", "rafael", "stuart_bell", "vera",
];
/// How long a clip read aloud is kept.
pub const KEEP: Duration = Duration::from_secs(7 * 24 * 3600);

/// Where clips read aloud are kept, to be played again without being made again.
pub fn cache() -> PathBuf {
    std::env::temp_dir().join("drawer-voice")
}

/// The clip of `text` read in `voice` and `language`, in `dir`.
fn clip(dir: &Path, text: &str, voice: &str, language: &str) -> PathBuf {
    // shortcut: DefaultHasher may change with Rust, which only costs a miss on clips at most 7 days old.
    let mut hash = std::hash::DefaultHasher::new();
    (text, voice, language).hash(&mut hash);
    dir.join(format!("{:016x}.wav", hash.finish()))
}

/// Makes `dir` this user's alone (0700), or refuses it: a link, not a folder,
/// or another user's, who could read what is said or plant what is played.
fn private(dir: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
    match std::fs::DirBuilder::new().mode(0o700).create(dir) {
        Err(e) if e.kind() != std::io::ErrorKind::AlreadyExists => return Err(e),
        _ => {}
    }
    let meta = std::fs::symlink_metadata(dir)?;
    // /proc/self is owned by this process's user.
    if !meta.is_dir() || meta.uid() != std::fs::metadata("/proc/self")?.uid() {
        return Err(std::io::Error::other(format!("{} is not this user's own folder", dir.display())));
    }
    if meta.mode() & 0o077 != 0 {
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
}

/// Deletes the clips in `dir` last written more than `age` ago.
pub fn clean(dir: &Path, age: Duration) {
    if private(dir).is_err() {
        return;
    }
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let old = entry.metadata().and_then(|m| m.modified()).is_ok_and(|t| t.elapsed().is_ok_and(|e| e > age));
        if old {
            std::fs::remove_file(entry.path()).ok();
        }
    }
}

/// A WAV header for `len` bytes of the voice's sound: 24 kHz, mono, s16.
fn wav_header(len: u32) -> [u8; 44] {
    let mut h = [0; 44];
    let fields: [(usize, &[u8]); 11] = [
        (0, b"RIFF"),
        (4, &(36 + len).to_le_bytes()),
        (8, b"WAVEfmt "),
        (16, &16u32.to_le_bytes()),
        (20, &1u16.to_le_bytes()),
        (22, &1u16.to_le_bytes()),
        (24, &24_000u32.to_le_bytes()),
        (28, &48_000u32.to_le_bytes()),
        (32, &2u16.to_le_bytes()),
        (34, &16u16.to_le_bytes()),
        (36, b"data"),
    ];
    for (at, bytes) in fields {
        h[at..at + bytes.len()].copy_from_slice(bytes);
    }
    h[40..].copy_from_slice(&len.to_le_bytes());
    h
}

/// Where a piece's sound comes from: its clip, kept from before, or the voice
/// making it now, written to `keep` as it comes.
enum Sound {
    Kept(File),
    Made { curl: Child, keep: Option<(File, PathBuf)> },
}

/// The sound of the clip at `path`, past its header; or, with none, `make`'s.
/// A folder that is not this user's own is not used at all.
fn sound(path: &Path, make: impl FnOnce() -> Result<Child, String>) -> Result<Sound, String> {
    use std::os::unix::fs::OpenOptionsExt;
    let ours = path.parent().is_some_and(|dir| private(dir).is_ok());
    if ours
        && let Ok(mut file) = File::open(path)
        && file.seek(SeekFrom::Start(44)).is_ok()
    {
        return Ok(Sound::Kept(file));
    }
    let curl = make()?;
    // Written beside it, and in place only once whole.
    let part = path.with_extension("part");
    let open = || File::options().write(true).create(true).truncate(true).mode(0o600).open(&part);
    let keep = ours.then(open).and_then(Result::ok).and_then(|mut f| f.write_all(&wav_header(0)).ok().map(|()| (f, part.clone())));
    Ok(Sound::Made { curl, keep })
}

/// The program `name` of the voice package.
fn program(name: &str) -> Result<Command, String> {
    let dir = std::env::var("DRAWER_VOICE").map_err(|_| "this build has no voice (DRAWER_VOICE is not set)")?;
    Ok(Command::new(format!("{dir}/{name}")))
}

/// Reads text aloud, one piece after the other, on a thread of its own.
pub struct Speaker {
    /// Each piece with the stop count it was given at, and its number.
    pieces: mpsc::Sender<(u64, u64, String)>,
    shared: Arc<Shared>,
}

#[derive(Default)]
struct Shared {
    /// Counts the stops: a piece of an earlier count is not read.
    stops: AtomicU64,
    /// Pieces handed over so far, which numbers them; and the piece being read now.
    handed: AtomicU64,
    at: AtomicU64,
    /// Pieces waiting or being read.
    left: AtomicU32,
    player: Mutex<Option<Child>>,
    error: Mutex<Option<String>>,
}

impl Speaker {
    /// Reads in `language` (`en`, `fr`, `it`), in `voice` (one of `VOICES`).
    pub fn new(language: &'static str, voice: &'static str) -> Self {
        let (pieces, queue) = mpsc::channel();
        let shared = Arc::new(Shared::default());
        let thread = shared.clone();
        // Lives as long as the drawer: the voice's server ends with this thread.
        std::thread::spawn(move || read_aloud(queue, &thread, language, voice));
        Self { pieces, shared }
    }

    /// Reads `text` after what is being read. Empty text only starts the voice,
    /// which takes a few seconds, so that the first real words do not wait.
    pub fn say(&self, text: String) -> u64 {
        self.shared.left.fetch_add(1, Relaxed);
        let number = self.shared.handed.fetch_add(1, Relaxed);
        self.pieces.send((self.shared.stops.load(Relaxed), number, text)).ok();
        number
    }

    /// The number `say` gave the piece being read now, if any.
    pub fn now(&self) -> Option<u64> {
        (self.left() > 0).then(|| self.shared.at.load(Relaxed))
    }

    /// Falls silent now, and forgets what was still to read.
    pub fn stop(&self) {
        self.shared.stops.fetch_add(1, Relaxed);
        if let Some(player) = self.shared.player.lock().unwrap().as_mut() {
            player.kill().ok();
        }
    }

    /// Pieces waiting or being read.
    pub fn left(&self) -> usize {
        self.shared.left.load(Relaxed) as usize
    }

    /// What went wrong since the last call.
    pub fn error(&self) -> Option<String> {
        self.shared.error.lock().unwrap().take()
    }
}

/// Dropped (a new voice or language), it falls silent: its thread would read
/// on what it had, over the new one's, out of `hush`'s reach.
impl Drop for Speaker {
    fn drop(&mut self) {
        self.stop();
    }
}

fn read_aloud(queue: mpsc::Receiver<(u64, u64, String)>, shared: &Shared, language: &str, voice: &str) {
    let mut server: Option<(Child, u16)> = None;
    // Pieces given to the player whose sound has not ended yet.
    let mut playing = 0;
    loop {
        let next = queue.recv_timeout(if playing > 0 { Duration::from_millis(200) } else { IDLE });
        match next {
            Ok((stop, number, text)) => {
                shared.at.store(number, Relaxed);
                let current = || shared.stops.load(Relaxed) == stop;
                if current() && let Err(e) = speak(&text, &mut server, shared, &current, language, voice) && current() {
                    *shared.error.lock().unwrap() = Some(e);
                }
                playing += 1;
            }
            // Nothing more for now: the player plays out what it has.
            Err(RecvTimeoutError::Timeout) if playing > 0 => {
                if let Some(player) = shared.player.lock().unwrap().as_mut() {
                    drop(player.stdin.take());
                }
                while !matches!(shared.player.lock().unwrap().as_mut().map(|p| p.try_wait()), None | Some(Ok(Some(_)) | Err(_))) {
                    std::thread::sleep(Duration::from_millis(50));
                }
                *shared.player.lock().unwrap() = None;
                shared.left.fetch_sub(std::mem::take(&mut playing), Relaxed);
            }
            Err(RecvTimeoutError::Timeout) => end(&mut server),
            Err(RecvTimeoutError::Disconnected) => return end(&mut server),
        }
    }
}

fn end(server: &mut Option<(Child, u16)>) {
    if let Some((mut child, _)) = server.take() {
        child.kill().ok();
        child.wait().ok();
    }
}

/// Reads `text` into the player as it is made (or from its clip, kept from
/// before), while `current`.
fn speak(text: &str, server: &mut Option<(Child, u16)>, shared: &Shared, current: &dyn Fn() -> bool, language: &str, voice: &str) -> Result<(), String> {
    let start = |server: &mut Option<(Child, u16)>| -> Result<u16, String> {
        if server.as_mut().is_none_or(|(child, _)| !matches!(child.try_wait(), Ok(None))) {
            *server = Some(serve(language, voice)?);
        }
        Ok(server.as_ref().map_or(0, |(_, port)| *port))
    };
    if text.is_empty() {
        return start(server).map(drop);
    }
    let path = clip(&cache(), text, voice, language);
    let made = sound(&path, || {
        let port = start(server)?;
        let mut curl = Command::new("curl")
            .args(["-sSN", "--fail", "--form", "text=<-", &format!("http://127.0.0.1:{port}/tts")])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("cannot run curl: {e}"))?;
        let write = curl.stdin.take().unwrap().write_all(text.as_bytes());
        // The WAV's header; the player is told the format instead, so that pieces
        // follow each other without a gap.
        let made = write.and_then(|()| curl.stdout.as_mut().unwrap().read_exact(&mut [0; 44]));
        if made.is_err() {
            let mut why = String::new();
            curl.stderr.take().unwrap().read_to_string(&mut why).ok();
            curl.wait().ok();
            return Err(format!("the voice did not answer: {}", why.trim()));
        }
        Ok(curl)
    })?;
    let (mut sound, mut curl, mut keep): (Box<dyn Read>, _, _) = match made {
        Sound::Kept(file) => (Box::new(file), None, None),
        Sound::Made { mut curl, keep } => (Box::new(curl.stdout.take().unwrap()), Some(curl), keep),
    };
    // Taken before the match: its lock would last through the arms.
    let open = shared.player.lock().unwrap().as_mut().and_then(|p| p.stdin.take());
    let mut out = match open {
        Some(out) => out,
        None => {
            let mut player = Command::new("pw-play")
                .args(["--raw", "--rate", "24000", "--channels", "1", "--format", "s16", "-"])
                .stdin(Stdio::piped())
                .stderr(Stdio::null())
                .spawn()
                .map_err(|e| format!("cannot play sound: {e}"))?;
            let out = player.stdin.take().unwrap();
            if let Some(mut old) = shared.player.lock().unwrap().replace(player) {
                old.wait().ok();
            }
            out
        }
    };
    let (mut buffer, mut len, mut whole) = ([0; 4096], 0u32, false);
    let played = loop {
        match sound.read(&mut buffer) {
            _ if !current() => break Ok(()),
            Ok(0) => {
                whole = true;
                break Ok(());
            }
            Ok(n) => {
                if keep.as_mut().is_some_and(|(file, _)| file.write_all(&buffer[..n]).is_err()) {
                    keep = None;
                }
                len += n as u32;
                if out.write_all(&buffer[..n]).is_err() {
                    break Err("the sound could not be played: check the speakers in Settings".to_string());
                }
            }
            Err(e) => break Err(format!("the voice stopped: {e}")),
        }
    };
    // A clip is kept only whole, from a voice that ended well.
    let ended = curl.as_mut().is_none_or(|curl| {
        if !whole {
            curl.kill().ok();
        }
        curl.wait().is_ok_and(|s| s.success())
    });
    if let Some((mut file, part)) = keep {
        let header = file.seek(SeekFrom::Start(0)).and_then(|_| file.write_all(&wav_header(len)));
        if !(whole && ended && played.is_ok() && header.is_ok() && std::fs::rename(&part, &path).is_ok()) {
            std::fs::remove_file(&part).ok();
        }
    }
    let mut player = shared.player.lock().unwrap();
    if current() && played.is_ok() {
        // Kept open for the next piece.
        if let Some(player) = player.as_mut() {
            player.stdin = Some(out);
        }
    } else if let Some(mut player) = player.take() {
        player.kill().ok();
        player.wait().ok();
    }
    played
}

/// Starts the voice's server, on a port of its own, and waits until it answers.
fn serve(language: &str, voice: &str) -> Result<(Child, u16), String> {
    let port = TcpListener::bind("127.0.0.1:0").and_then(|l| l.local_addr()).map_err(|e| format!("no port for the voice: {e}"))?.port();
    let mut child = program("speak")?
        .args([&port.to_string(), language, voice])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("cannot start the voice: {e}"))?;
    let since = Instant::now();
    while std::net::TcpStream::connect(("127.0.0.1", port)).is_err() {
        if !matches!(child.try_wait(), Ok(None)) || since.elapsed() > Duration::from_secs(60) {
            child.kill().ok();
            child.wait().ok();
            return Err("the voice did not start".into());
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    Ok((child, port))
}

/// The mic, open: what is said into it is written down once it is closed.
pub struct Listener {
    mic: Child,
    /// How loud it is now, 0 to 1, as the bits of an f32; and the loudest yet.
    level: Arc<AtomicU32>,
    peak: Arc<AtomicU32>,
    cancelled: Arc<AtomicBool>,
    text: Option<std::thread::JoinHandle<Result<String, String>>>,
}

impl Listener {
    pub fn start() -> Result<Self, String> {
        // Loads its model while the user talks.
        let mut writer = program("listen")?
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("cannot start dictation: {e}"))?;
        let mic = Command::new("pw-record")
            .args(["--raw", "--rate", "16000", "--channels", "1", "--format", "s16", "-"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn();
        let mut mic = match mic {
            Ok(mic) => mic,
            Err(e) => {
                writer.kill().ok();
                writer.wait().ok();
                return Err(format!("cannot open the mic: {e}"));
            }
        };
        let mut sound = mic.stdout.take().unwrap();
        let (level, peak, cancelled) = (Arc::<AtomicU32>::default(), Arc::<AtomicU32>::default(), Arc::<AtomicBool>::default());
        let (now, loudest, dropped) = (level.clone(), peak.clone(), cancelled.clone());
        let text = std::thread::spawn(move || {
            let mut heard = Vec::new();
            let (mut buffer, mut quiet) = ([0; 3200], 0);
            while let Ok(n @ 1..) = sound.read(&mut buffer) {
                heard.extend_from_slice(&buffer[..n]);
                let loud = loudness(&buffer[..n]);
                now.store(loud.to_bits(), Relaxed);
                let peak = loud.max(f32::from_bits(loudest.load(Relaxed)));
                loudest.store(peak.to_bits(), Relaxed);
                quiet = if is_quiet(loud, peak) { quiet + n } else { 0 };
                if heard.len() > LONGEST || quiet > PAUSE {
                    break;
                }
            }
            if dropped.load(Relaxed) || f32::from_bits(loudest.load(Relaxed)) < SILENCE {
                writer.kill().ok();
                writer.wait().ok();
                return if dropped.load(Relaxed) { Ok(String::new()) } else { Err("The mic gave only silence. Settings has a check for it.".into()) };
            }
            writer.stdin.take().unwrap().write_all(&heard).map_err(|e| format!("dictation stopped: {e}"))?;
            let mut text = String::new();
            BufReader::new(writer.stdout.take().unwrap()).read_line(&mut text).ok();
            match writer.wait() {
                Ok(status) if status.success() => Ok(text.trim().to_string()),
                _ => Err("dictation failed".into()),
            }
        });
        Ok(Self { mic, level, peak, cancelled, text: Some(text) })
    }

    pub fn level(&self) -> f32 {
        f32::from_bits(self.level.load(Relaxed))
    }

    pub fn peak(&self) -> f32 {
        f32::from_bits(self.peak.load(Relaxed))
    }

    /// The user said something and then paused: it is ready to write down.
    pub fn paused(&self) -> bool {
        self.text.as_ref().is_some_and(|t| t.is_finished())
    }

    /// Closes the mic; the thread then has what was said.
    pub fn finish(mut self) -> std::thread::JoinHandle<Result<String, String>> {
        self.text.take().unwrap()
    }
}

/// Dropped, the mic closes; what it heard is thrown away unless `finish` took it.
impl Drop for Listener {
    fn drop(&mut self) {
        self.cancelled.store(self.text.is_some(), Relaxed);
        self.mic.kill().ok();
        self.mic.wait().ok();
    }
}

/// Quiet after words: well under the loudest yet, once that was a voice.
fn is_quiet(loud: f32, peak: f32) -> bool {
    peak >= SILENCE && loud < peak / 8.
}

/// The loudest sample of `sound` (s16), 0 to 1.
fn loudness(sound: &[u8]) -> f32 {
    sound.chunks_exact(2).map(|s| i16::from_le_bytes([s[0], s[1]]).unsigned_abs()).max().unwrap_or(0) as f32 / 32768.
}

/// The pieces of the markdown `text` from byte `from` that are whole, as they
/// are read aloud, and where the rest starts: sentences and lines as they are
/// being written, all of it once `done`. Code blocks are not read.
pub fn pieces(text: &str, from: usize, done: bool) -> (Vec<String>, usize) {
    let (mut out, mut at) = (Vec::new(), from);
    while at < text.len() {
        let rest = &text[at..];
        let body = rest.trim_start();
        if body.starts_with("```") {
            // Past its closing fence, or wait for that.
            let Some(end) = body[3..].find("\n```") else {
                return (out, if done { text.len() } else { at });
            };
            let after = text.len() - body.len() + 3 + end + 4;
            at = after + text[after..].find('\n').unwrap_or(text.len() - after);
            continue;
        }
        let start = text.len() - body.len();
        let line = body.find('\n');
        let sentence = body
            .char_indices()
            .filter(|(_, c)| matches!(c, '.' | '!' | '?'))
            .map(|(i, _)| i + 1)
            // A space after it, so not "3.5" or "main.rs"; and enough to say ("1." is a list's).
            .find(|&i| body[i..].starts_with(' ') && i > 3);
        let end = match (line, sentence) {
            (Some(l), Some(s)) => l.min(s),
            (Some(i), None) | (None, Some(i)) => i,
            (None, None) if done => body.len(),
            (None, None) => break,
        };
        let said = spoken(&body[..end]);
        if said.chars().any(char::is_alphanumeric) {
            out.push(said);
        }
        at = start + end;
    }
    (out, at)
}

/// A line of markdown as one would read it out: no marks, links by their text.
fn spoken(line: &str) -> String {
    let line = line.trim().trim_start_matches(['#', '>', ' ']);
    let line = line.strip_prefix("- ").or(line.strip_prefix("* ")).unwrap_or(line);
    let line = line.strip_prefix("[ ] ").or(line.strip_prefix("[x] ")).unwrap_or(line);
    let mut out = String::new();
    let mut rest = line;
    while let Some(open) = rest.find('[') {
        let link = rest[open..].find("](").and_then(|mid| Some((open + mid, open + mid + rest[open + mid..].find(')')?)));
        let Some((mid, close)) = link else { break };
        out.push_str(&rest[..open]);
        out.push_str(&rest[open + 1..mid]);
        rest = &rest[close + 1..];
    }
    out.push_str(rest);
    let words = out.split_whitespace().map(|w| if w.starts_with("http://") || w.starts_with("https://") { "a link" } else { w });
    let text = words.collect::<Vec<_>>().join(" ").replace(['`', '*'], "");
    // A table's row: its cells, one after the other.
    text.split('|').map(str::trim).filter(|cell| !cell.is_empty()).collect::<Vec<_>>().join(", ")
}

/// How the mic and the speakers are set up, and what to do about it.
#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct Audio {
    /// The mic in use, by name; none when there is none.
    pub mic: Option<String>,
    /// What is wrong with the mic, if anything, and what to do.
    pub mic_problem: Option<String>,
    /// Headphones are connected whose mic needs meeting mode.
    pub headset: bool,
    /// The computer's own mic is there but muted, or another is in use.
    pub laptop: bool,
    pub speaker: Option<String>,
    pub speaker_problem: Option<String>,
}

/// Looks at the sound setup (PipeWire's, and the kernel's list of mics).
pub fn audio() -> Audio {
    let run = |program: &str, args: &[&str]| {
        Command::new(program).args(args).output().ok().map(|o| String::from_utf8_lossy(&o.stdout).into_owned()).unwrap_or_default()
    };
    let objects: Vec<Value> = serde_json::from_str(&run("pw-dump", &[])).unwrap_or_default();
    let wired = std::fs::read_to_string("/proc/asound/pcm").unwrap_or_default().lines().any(|l| l.contains("capture"));
    let volume = |of: &str| run("wpctl", &["get-volume", of]);
    check(&objects, wired, &volume("@DEFAULT_AUDIO_SOURCE@"), &volume("@DEFAULT_AUDIO_SINK@"))
}

/// Reads `pw-dump`'s objects; `wired`: the computer has a mic of its own, used
/// or not; the volumes are `wpctl get-volume`'s lines ("Volume: 0.40 [MUTED]").
fn check(objects: &[Value], wired: bool, mic_volume: &str, speaker_volume: &str) -> Audio {
    let prop = |o: &Value, key: &str| o["info"]["props"][key].as_str().map(str::to_string);
    let name = |o: &Value| prop(o, "node.description").or(prop(o, "node.name")).unwrap_or_default();
    let of = |class: &str| objects.iter().filter(|o| prop(o, "media.class").is_some_and(|c| c.starts_with(class))).collect::<Vec<_>>();
    // The one the desktop uses, else the first there is.
    let default = |key: &str, among: &[&Value]| {
        let wanted = objects.iter().filter_map(|o| o["metadata"].as_array()).flatten();
        let wanted = wanted.filter(|m| m["key"] == key).find_map(|m| m["value"]["name"].as_str());
        among.iter().find(|o| prop(o, "node.name").as_deref() == wanted).or(among.first()).map(|o| name(o))
    };
    let quiet = |volume: &str| {
        let level = volume.split_whitespace().nth(1).and_then(|v| v.parse::<f32>().ok());
        if volume.contains("[MUTED]") { Some("muted") } else if level.is_some_and(|l| l < 0.05) { Some("turned all the way down") } else { None }
    };
    let (mics, speakers) = (of("Audio/Source"), of("Audio/Sink"));
    let bluetooth = objects.iter().find(|o| {
        prop(o, "media.class").as_deref() == Some("Audio/Device") && prop(o, "device.api").as_deref() == Some("bluez5")
    });
    let mic = default("default.audio.source", &mics);
    let named = |prefix: &str| mics.iter().find(|o| prop(o, "node.name").is_some_and(|n| n.starts_with(prefix)));
    let mut audio = Audio {
        headset: bluetooth.is_some() && named("bluez_input").is_none(),
        // Built in: on the PCI bus, where a plugged-in one is on USB.
        laptop: named("alsa_input.pci").is_some_and(|o| mic != Some(name(o)) || quiet(mic_volume).is_some()),
        mic,
        speaker: default("default.audio.sink", &speakers),
        ..Audio::default()
    };
    audio.mic_problem = match &audio.mic {
        Some(_) => quiet(mic_volume).map(|how| format!("The mic is {how}. Turn it up in the control panel.")),
        None => Some(match bluetooth.and_then(|o| prop(o, "device.description")) {
            Some(headphones) => format!("{headphones} is connected for music only. Meeting mode turns its mic on."),
            None if wired => "No mic is on. This computer has one, but its sound settings leave it off (a WirePlumber rule). \
                Connect headphones with a mic, or take that rule out."
                .to_string(),
            None => "No mic found. Connect one, or headphones that have one.".to_string(),
        }),
    };
    audio.speaker_problem = match &audio.speaker {
        Some(_) => quiet(speaker_volume).map(|how| format!("The sound is {how}. Turn it up in the control panel.")),
        None => Some("No speakers or headphones found.".into()),
    };
    audio
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn a_pause_comes_only_after_words() {
        assert!(!is_quiet(0., 0.005), "nothing said yet");
        assert!(is_quiet(0.01, 0.3), "quiet after words");
        assert!(!is_quiet(0.2, 0.3), "still talking");
    }

    #[test]
    fn replies_are_read_by_sentence_as_they_come() {
        let (said, at) = pieces("Fixed it. The bug was in `main.rs` line 3.5 and", 0, false);
        assert_eq!(said, ["Fixed it."]);
        let text = "Fixed it. The bug was in `main.rs` line 3.5 and\n- **tests** pass\n";
        let (said, at) = pieces(text, at, false);
        assert_eq!(said, ["The bug was in main.rs line 3.5 and", "tests pass"]);
        assert_eq!(pieces(text, at, true).0, Vec::<String>::new());
    }

    #[test]
    fn code_links_and_marks_are_not_read_out() {
        let text = "## Done\n```rust\nfn a() {}. b\n```\nSee [the PR](https://x.y/1) or https://x.y/2";
        assert_eq!(pieces(text, 0, true).0, ["Done", "See the PR or a link"]);
        // A block still being written waits.
        assert_eq!(pieces("```\nlet a", 0, false), (vec![], 0));
        assert_eq!(pieces("```\nlet a", 0, true), (vec![], 9));
        assert_eq!(spoken("| a | b |"), "a, b");
    }

    #[test]
    fn the_check_says_what_is_wrong_with_the_mic() {
        let node = |class: &str, name: &str| json!({"info": {"props": {"media.class": class, "node.name": name, "node.description": name}}});
        let speakers = node("Audio/Sink", "Speaker");
        let fine = check(&[speakers.clone(), node("Audio/Source", "Mic")], true, "Volume: 0.60", "Volume: 0.60");
        assert_eq!((fine.mic.as_deref(), fine.mic_problem, fine.speaker_problem), (Some("Mic"), None, None));
        let muted = check(&[speakers.clone(), node("Audio/Source", "Mic")], true, "Volume: 0.60 [MUTED]", "Volume: 0.00");
        assert!(muted.mic_problem.unwrap().contains("muted") && muted.speaker_problem.unwrap().contains("down"));
        let off = check(&[speakers.clone()], true, "", "Volume: 0.60");
        assert!(off.mic_problem.unwrap().contains("leave it off"));
        let headphones = json!({"info": {"props": {"media.class": "Audio/Device", "device.api": "bluez5", "device.description": "Blue"}}});
        let music = check(&[speakers, headphones], true, "", "Volume: 0.60");
        assert!(music.headset && music.mic_problem.unwrap().contains("Meeting mode"));
        let own = node("Audio/Source", "alsa_input.pci-0.Mic");
        assert!(!check(&[own.clone()], true, "Volume: 0.60", "").laptop, "it is in use");
        assert!(check(&[own.clone()], true, "Volume: 0.60 [MUTED]", "").laptop);
        assert!(check(&[node("Audio/Source", "bluez_input.1"), own], true, "Volume: 0.60", "").laptop);
    }

    #[test]
    fn clips_are_kept_per_text_voice_and_language() {
        let dir = Path::new("/c");
        let a = clip(dir, "Hi.", "alba", "en");
        assert_eq!(a, clip(dir, "Hi.", "alba", "en"));
        assert!(a.starts_with(dir) && a.extension().is_some_and(|e| e == "wav"));
        assert_ne!(a, clip(dir, "Ho.", "alba", "en"));
        assert_ne!(a, clip(dir, "Hi.", "anna", "en"));
        assert_ne!(a, clip(dir, "Hi.", "alba", "fr"));
    }

    #[test]
    fn a_kept_clip_plays_without_the_voice_and_old_ones_go() {
        let dir = std::env::temp_dir().join(format!("drawer-voice-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = clip(&dir, "Hi.", "alba", "en");
        // None yet: the voice makes it.
        assert!(matches!(sound(&path, || Err("made".into())), Err(e) if e == "made"));
        let mut whole = wav_header(2).to_vec();
        whole.extend([7, 8]);
        std::fs::write(&path, &whole).unwrap();
        let Ok(Sound::Kept(mut file)) = sound(&path, || panic!("made again")) else { panic!("not kept") };
        let mut played = Vec::new();
        file.read_to_end(&mut played).unwrap();
        assert_eq!(played, [7, 8], "past the header");
        let old = dir.join("old.wav");
        std::fs::write(&old, b"").unwrap();
        File::options().write(true).open(&old).unwrap().set_modified(std::time::SystemTime::now() - KEEP - Duration::from_secs(60)).unwrap();
        clean(&dir, KEEP);
        assert!(path.exists() && !old.exists());
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn clips_are_this_users_alone() {
        use std::os::unix::fs::PermissionsExt;
        let mode = |p: &Path| std::fs::metadata(p).unwrap().permissions().mode() & 0o777;
        let root = std::env::temp_dir().join(format!("drawer-voice-own-{}", std::process::id()));
        let dir = root.join("cache");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o755)).unwrap();
        let path = clip(&dir, "Hi.", "alba", "en");
        let made = sound(&path, || Command::new("true").stdout(Stdio::piped()).spawn().map_err(|e| e.to_string()));
        let Ok(Sound::Made { mut curl, keep: Some((_, part)) }) = made else { panic!("not kept as it is made") };
        curl.wait().ok();
        assert_eq!((mode(&dir), mode(&part)), (0o700, 0o600));
        // A link to a folder someone else filled is not used, nor its clip played.
        let link = root.join("link");
        std::os::unix::fs::symlink(&dir, &link).unwrap();
        let planted = clip(&link, "Hi.", "alba", "en");
        std::fs::write(&planted, [0; 46]).unwrap();
        assert!(matches!(sound(&planted, || Err("made".into())), Err(e) if e == "made"));
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn a_speaker_dropped_falls_silent() {
        let speaker = Speaker::new("en", "alba");
        let shared = speaker.shared.clone();
        drop(speaker);
        assert_eq!(shared.stops.load(Relaxed), 1, "what it had queued is not read over the next one");
    }

    #[test]
    fn loudness_is_the_loudest_sample() {
        assert_eq!(loudness(&[0, 0, 0, 0xC0]), 0.5);
        assert_eq!(loudness(&[]), 0.);
    }
}
