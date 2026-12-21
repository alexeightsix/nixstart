//! Control panel: the Blue Matrix headphones, the JBL speaker and the laptop
//! speakers (one at a time) with headphone meeting mode; the laptop screen
//! while docked; and the system — rebuild, roll back, disk encryption.
//!
//! The UI is this file; what it does is ../panel.zsh, compiled in and run with
//! `zsh -c`, so the whole thing is this one binary.

use std::{
    path::PathBuf,
    io::{BufRead as _, Write as _},
    process::{Command, Stdio},
    time::{Duration, Instant},
};

use std::borrow::Cow;

use gpui::{
    Animation, AnimationExt as _, AnyElement, App, Application, AssetSource, Bounds, ClickEvent,
    Context, FocusHandle, FontWeight, KeyDownEvent, ObjectFit, Pixels, ScrollHandle, SharedString, StyledImage,
    TitlebarOptions, Transformation, Window, WindowBackgroundAppearance, WindowBounds, WindowKind, WindowOptions, div,
    img, percentage, point, prelude::*, px, relative, rgb, size,
};

// Rosé Pine, like the rest of the desktop, and the drawer's components:
// both apps draw with the shared ui crate (packages/drawer/ui).
use ui::theme::*;
use ui::{Tip, Tooltip, badge, button, card, heading, icon, row, sub_row, switch};

/// The Backup tab's data: ~/dev's backup to the VM (packages/backup-dev).
mod backup;

const SCRIPT: &str = include_str!("../panel.zsh");

/// Line icons (../icons), compiled in. Drawn in black and tinted when
/// painted, so each takes the colour of whatever it sits on.
macro_rules! icons {
    ($($name:ident = $file:literal),* $(,)?) => {
        $(const $name: &str = concat!("icons/", $file);)*
        struct Assets;
        impl AssetSource for Assets {
            fn load(&self, path: &str) -> gpui::Result<Option<Cow<'static, [u8]>>> {
                Ok(match path {
                    $(p if p == $name => Some(Cow::Borrowed(include_bytes!(concat!("../icons/", $file)).as_slice())),)*
                    _ => None,
                })
            }
            fn list(&self, _path: &str) -> gpui::Result<Vec<SharedString>> {
                Ok(vec![$($name.into()),*])
            }
        }
    };
}

icons! {
    HEADPHONES = "headphones.svg",
    SPEAKER = "speaker.svg",
    LAPTOP = "laptop.svg",
    MIC = "mic.svg",
    DISPLAY = "display.svg",
    REBUILD = "rebuild.svg",
    ROLLBACK = "rollback.svg",
    LOCK = "lock.svg",
    VOLUME = "volume.svg",
    VOLUME_OFF = "volume-off.svg",
    MIC_OFF = "mic-off.svg",
    SIDEBAR = "sidebar.svg",
    CLOCK = "clock.svg",
    CLOSE = "close.svg",
    SETTINGS = "settings.svg",
    EXPAND = "expand.svg",
    LOGIN = "login.svg",
    WORKSPACE = "workspace.svg",
    PIN = "pin.svg",
    BATTERY = "battery.svg",
    WALLPAPER = "wallpaper.svg",
    UNLOCK = "unlock.svg",
    INFO = "info.svg",
    CHECK = "check.svg",
    ALERT = "alert.svg",
    BACKUP = "backup.svg",
}

/// A bluetooth device as bluez reports it.
#[derive(Debug, Default, Clone, PartialEq)]
struct Device {
    on: bool,
    mac: String,
    /// The name it is listed under (renamable).
    alias: String,
    /// The name the device itself reports.
    name: String,
    /// Maker, from its Bluetooth company ID, when known.
    vendor: String,
    battery: Option<u8>,
    /// Output volume in percent, while it has an output.
    volume: Option<u8>,
}

impl Device {
    /// What it actually is: the maker plus `kind` when the device reports no
    /// model of its own (the Bose renamed itself "Blue Matrix"), otherwise the
    /// model name it reports ("JBL Go 4" behind the alias "JBL 1").
    fn product(&self, kind: &str) -> String {
        if !self.name.is_empty() && self.name != self.alias {
            self.name.clone()
        } else if !self.vendor.is_empty() {
            format!("{} {kind}", self.vendor)
        } else {
            kind.to_string()
        }
    }

    fn set(&mut self, field: &str, v: &str) {
        match field {
            "mac" => self.mac = v.to_string(),
            "alias" => self.alias = v.to_string(),
            "name" => self.name = v.to_string(),
            "vendor" => self.vendor = v.to_string(),
            "battery" => self.battery = v.parse().ok(),
            "volume" => self.volume = v.parse().ok(),
            _ => {}
        }
    }
}

#[derive(Debug, Default, Clone, PartialEq)]
struct Status {
    headphones: Device,
    speaker: Device,
    /// headphones | speaker | laptop | other
    output: String,
    meeting: bool,
    /// What is playing, as WirePlumber describes it.
    output_name: String,
    muted: bool,
    /// None when there is no mic.
    mic_muted: Option<bool>,
    /// The mic in use, as it reads in a sentence ("the laptop mic").
    mic_name: String,
    /// Whether the laptop's own mic is the one in use; None when there is none.
    laptop_mic: Option<bool>,
    /// The laptop speakers' volume in percent.
    laptop_volume: Option<u8>,
    /// None: no dock setup, so no Video section. Some(""): docked setup but
    /// no external monitor connected right now.
    external: Option<String>,
    screen_off: bool,
    /// None: no checkout configured, so no System section.
    generation: Option<String>,
    /// The generation Roll back returns to, empty when there is none.
    previous: String,
    /// None when this machine has no easy boot flag.
    easy_boot: Option<bool>,
    /// The chosen wallpaper's filename; empty when wallpaper-apply is missing.
    wallpaper: String,
    /// Seconds since boot, and when that was ("Thu 3 Dec 09:23").
    uptime: Option<u64>,
    booted: String,
    /// The laptop battery's capacity against its design, in percent.
    battery_health: Option<u8>,
    battery_cycles: Option<u32>,
    /// Open windows (i3 con id, class, title), for the sticky window picker.
    windows: Vec<(u64, String, String)>,
    /// The window kept on the laptop screen, if any.
    sticky: Option<u64>,
    /// Free and total bytes on the system drive and on /boot.
    disk_root: Option<(u64, u64)>,
    disk_boot: Option<(u64, u64)>,
}

impl Status {
    fn parse(text: &str) -> Self {
        let mut s = Status::default();
        for line in text.lines() {
            let Some((key, v)) = line.split_once(' ') else {
                continue;
            };
            match key {
                "headphones" => s.headphones.on = v == "on",
                "speaker" => s.speaker.on = v == "on",
                "output" => s.output = v.to_string(),
                "meeting" => s.meeting = v == "on",
                "output_name" => s.output_name = v.to_string(),
                "muted" => s.muted = v == "yes",
                "mic" => s.mic_muted = if v == "none" { None } else { Some(v == "muted") },
                "mic_name" => s.mic_name = v.to_string(),
                "laptop_mic" => s.laptop_mic = if v == "none" { None } else { Some(v == "on") },
                "laptop_volume" => s.laptop_volume = v.parse().ok(),
                "external" => s.external = Some(if v == "none" { "" } else { v }.to_string()),
                "screen" => s.screen_off = v == "off",
                "generation" => s.generation = Some(v.to_string()),
                "previous" => s.previous = if v == "none" { String::new() } else { v.to_string() },
                "easyboot" => s.easy_boot = Some(v == "on"),
                "wallpaper" => s.wallpaper = v.to_string(),
                "uptime" => s.uptime = v.parse().ok(),
                "booted" => s.booted = v.to_string(),
                "battery_health" => s.battery_health = v.parse().ok(),
                "battery_cycles" => s.battery_cycles = v.parse().ok(),
                "window" => {
                    let mut parts = v.splitn(3, '\t');
                    if let (Some(id), Some(class), title) = (parts.next(), parts.next(), parts.next()) {
                        if let Ok(id) = id.parse() {
                            s.windows.push((id, class.to_string(), title.unwrap_or("").to_string()));
                        }
                    }
                }
                "sticky" => s.sticky = v.parse().ok(),
                "disk_root" => s.disk_root = two_numbers(v),
                "disk_boot" => s.disk_boot = two_numbers(v),
                _ => {
                    if let Some(f) = key.strip_prefix("headphones_") {
                        s.headphones.set(f, v);
                    } else if let Some(f) = key.strip_prefix("speaker_") {
                        s.speaker.set(f, v);
                    }
                }
            }
        }
        s
    }
}

/// Runs `cmd` in zsh with panel.zsh loaded. Returns whether it succeeded and
/// its last line of output, which is the line the functions write their
/// result to.
fn shell(cmd: &str) -> (bool, String) {
    let out = Command::new("zsh")
        .arg("-c")
        .arg(format!("{SCRIPT}\neval \"$1\""))
        .arg("control-panel")
        .arg(cmd)
        .output();
    match out {
        Ok(out) => {
            let text = format!(
                "{}\n{}",
                String::from_utf8_lossy(&out.stdout),
                String::from_utf8_lossy(&out.stderr)
            );
            let last = text.lines().rev().find(|l| !l.trim().is_empty()).unwrap_or("");
            (out.status.success(), last.trim().to_string())
        }
        Err(e) => (false, format!("couldn't run zsh: {e}")),
    }
}

fn status() -> Status {
    status_of(
        "_audio_status; _video_status; _sticky_status; _wallpaper_status; _system_status; _easy_status; _machine_status",
    )
}

/// Status from the given panel.zsh status functions only.
fn status_of(functions: &str) -> Status {
    let out = Command::new("zsh")
        .arg("-c")
        .arg(format!("{SCRIPT}\n{functions}"))
        .output();
    out.map(|o| Status::parse(&String::from_utf8_lossy(&o.stdout)))
        .unwrap_or_default()
}

// --- The command-line API: what other programs (the status bar) use ---

/// A JSON string, escaped.
fn js(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn jopt<T: ToString>(v: Option<T>) -> String {
    v.map(|v| v.to_string()).unwrap_or_else(|| "null".to_string())
}

fn device_json(d: &Device, kind: &str, playing: bool) -> String {
    format!(
        r#"{{"on":{},"playing":{},"mac":{},"name":{},"product":{},"battery":{},"volume":{}}}"#,
        d.on,
        playing,
        js(&d.mac),
        js(&d.alias),
        js(&d.product(kind)),
        jopt(d.battery),
        jopt(d.volume)
    )
}

/// `control-panel --json`: the whole state, for other programs.
fn print_json() {
    println!("{}", state_json());
}

fn state_json() -> String {
    let s = status();
    let opt_str = |v: &Option<String>| v.as_deref().map(js).unwrap_or_else(|| "null".into());
    format!(
        r#"{{"output":{{"device":{},"name":{},"muted":{}}},"mic":{},"laptop_mic":{},"meeting":{},"headphones":{},"speaker":{},"laptop":{{"playing":{},"volume":{}}},"screen":{{"external":{},"laptop_on":{}}},"wallpaper":{},"system":{{"generation":{},"previous":{},"disk_encryption":{},"uptime_seconds":{}}},"battery":{{"health":{},"cycles":{}}}}}"#,
        js(&s.output),
        js(&s.output_name),
        s.muted,
        match s.mic_muted {
            None => "null".to_string(),
            Some(m) => format!(r#"{{"muted":{m},"name":{}}}"#, js(&s.mic_name)),
        },
        jopt(s.laptop_mic),
        s.meeting,
        device_json(&s.headphones, "headphones", s.output == "headphones"),
        device_json(&s.speaker, "speaker", s.output == "speaker"),
        s.output == "laptop",
        jopt(s.laptop_volume),
        opt_str(&s.external),
        !s.screen_off,
        js(&s.wallpaper),
        opt_str(&s.generation),
        if s.previous.is_empty() { "null".into() } else { js(&s.previous) },
        jopt(s.easy_boot.map(|e| !e)),
        jopt(s.uptime),
        jopt(s.battery_health),
        jopt(s.battery_cycles),
    )
}

/// `control-panel --bar`: one i3status-rust custom block, what is playing.
/// Nerd Font glyphs, like the bar's other blocks.
fn print_bar() {
    let s = status_of("_audio_status");
    let (glyph, name, volume) = match s.output.as_str() {
        "headphones" => ("\u{f02cb}", s.headphones.alias.clone(), s.headphones.volume), // nf-md-headphones
        "speaker" => ("\u{f04c3}", s.speaker.alias.clone(), s.speaker.volume), // nf-md-speaker
        "laptop" => ("\u{f0322}", "Laptop".to_string(), s.laptop_volume), // nf-md-laptop
        _ => ("\u{f057e}", s.output_name.clone(), None), // nf-md-volume_high
    };
    let mut text = if s.muted {
        format!("\u{f075f} {name}") // nf-md-volume_off
    } else {
        match volume {
            Some(v) => format!("{glyph} {name} {v}%"),
            None => format!("{glyph} {name}"),
        }
    };
    if s.meeting && s.output == "headphones" {
        text.push_str(if s.mic_muted == Some(true) { " \u{f036d}" } else { " \u{f036c}" }); // nf-md-microphone(_off)
    }
    let state = if s.muted { "Warning" } else { "Idle" };
    println!(r#"{{"text":{},"state":"{state}"}}"#, js(&text));
}

fn panel_window_exists() -> bool {
    Command::new("i3-msg")
        .args(["-t", "get_tree"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).contains(r#""class":"control-panel""#))
        .unwrap_or(false)
}

/// One i3 command, or several joined by `;` or `,`.
fn i3(cmd: &str) {
    let _ = Command::new("i3-msg").args(["-q", cmd]).stdout(Stdio::null()).status();
}

/// Whether a shell pipeline (jq -e and the like) succeeds.
fn sh_ok(script: &str) -> bool {
    Command::new("sh").args(["-c", script]).status().is_ok_and(|s| s.success())
}

/// The panel's two modes. Drawer mode, the default: a strip against the
/// right edge floating over every workspace, shown and hidden with $mod+s,
/// as the agent drawer is with $mod+a (packages/drawer). Full screen mode:
/// it lives on its own workspace ($mod+0 unless changed), full screen.
fn fullscreen_mode() -> bool {
    setting("fullscreen-mode")
}

/// The drawer's width, in percent of the workspace: the agent drawer's
/// opening width (packages/drawer, OPEN_PERCENT).
const DRAWER_PERCENT: f32 = 50.;
// The drawer's look is the agent drawer's, from ui: glass (Base, a little
// see-through, over picom's blur: home/desktop/wm/picom.nix), a hairline at
// its left edge, and a slide in from the right each time it is shown.

/// The drawer's strip, (x, y, width, height): where the agent drawer goes
/// (ui::edge), DRAWER_PERCENT wide.
fn drawer_rect() -> (i32, i32, i32, i32) {
    let area = ui::edge::drawer_area().unwrap_or(ui::edge::Rect { x: 0, y: 0, w: 1920, h: 1080 });
    let r = ui::edge::strip(area, DRAWER_PERCENT);
    (r.x, r.y, r.w, r.h)
}

/// Whether the panel's window is in i3's scratchpad, which is where the
/// drawer goes when hidden: GPUI ends the app when its last window closes,
/// so hiding never closes it.
fn in_scratchpad() -> bool {
    sh_ok(
        r#"i3-msg -t get_tree | jq -e 'any(.. | objects | select(.name? == "__i3_scratch") | .. | objects | select(.window_properties?.class? == "control-panel"); true)' >/dev/null"#,
    )
}

/// Set while the panel has the agent drawer put away; it holds the agent
/// drawer's `push`, to bring it back as it was. Runtime dir: a reboot
/// forgets it.
fn agent_flag() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir)
        .join("control-panel-agent-drawer")
}

/// Show the drawer: out of the scratchpad, on every workspace, in its strip,
/// focused. The agent drawer sits on the same edge, so it is put away while
/// the panel is out, and comes back when the panel goes.
fn show_drawer() {
    let agent = Command::new("sh")
        .args(["-c", "drawer ctl state 2>/dev/null | jq -r 'select(.visible) | .push'"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .unwrap_or_default();
    if !agent.is_empty() {
        let _ = std::fs::write(agent_flag(), &agent);
        let _ = Command::new("drawer").args(["ctl", "hide"]).stdout(Stdio::null()).status();
    }
    let (x, y, w, h) = drawer_rect();
    let out = if in_scratchpad() { "scratchpad show, " } else { "" };
    i3(&format!(
        r#"[class="^control-panel$"] {out}fullscreen disable, floating enable, sticky enable, border pixel 0, resize set {w} px {h} px, move position {x} px {y} px, focus"#
    ));
}

/// Hide the drawer, and bring back the agent drawer if the panel put it away.
fn hide_drawer() {
    i3(r#"[class="^control-panel$"] move scratchpad"#);
    give_back_agent_drawer();
}

fn give_back_agent_drawer() {
    let flag = agent_flag();
    if let Ok(push) = std::fs::read_to_string(&flag) {
        let _ = std::fs::remove_file(&flag);
        let _ = Command::new("drawer").args(["ctl", "show", "--push", push.trim()]).stdout(Stdio::null()).status();
    }
}

/// Start the panel through i3, so it is i3's child and not this process's.
fn start() {
    i3("exec --no-startup-id control-panel");
}

/// `control-panel --open`: the panel shown, started first if it is not
/// running. In full screen mode, its workspace with the panel focused.
fn open() {
    let running = panel_window_exists();
    if !fullscreen_mode() {
        return if running { show_drawer() } else { start() };
    }
    i3(&format!("workspace number {}", workspace_number()));
    if running {
        i3(r#"[class="^control-panel$"] focus"#);
    } else {
        start();
    }
}

/// `control-panel --toggle` ($mod+s): in drawer mode, hide if shown, show if
/// hidden; in full screen mode, the same as `--open`.
fn toggle() {
    if fullscreen_mode() || !panel_window_exists() {
        open()
    } else if in_scratchpad() {
        show_drawer()
    } else {
        hide_drawer()
    }
}

/// `control-panel --make-way`, run by $mod+a before the agent drawer: hide
/// the drawer without bringing the agent drawer back, since it is about to
/// come back by itself.
fn make_way() {
    if !fullscreen_mode() && panel_window_exists() && !in_scratchpad() {
        let _ = std::fs::remove_file(agent_flag());
        i3(r#"[class="^control-panel$"] move scratchpad"#);
    }
}

/// The panel's API: every control in the window, as a table. The CLI
/// (`control-panel ctl`), its help and the MCP server (`control-panel mcp`)
/// are all generated from it, so adding a row here adds it everywhere. Each
/// row runs what its button runs; an open panel shows the change within 2
/// seconds, its status poll.
struct Api {
    name: &'static str,
    /// Its entries' icon in the launcher (Vicinae, $mod+d), or None to leave
    /// it out there: one entry per choice, so only rows that make sense as
    /// one-shot actions.
    launcher: Option<&'static str>,
    /// Asks before running, in the launcher.
    confirm: bool,
    help: &'static str,
    args: &'static [Arg],
    /// Gets the arguments in `args` order, checked: a flag as "1" or "0", an
    /// optional choice left out as its first choice.
    run: fn(&[String]) -> Result<String, String>,
}

enum Arg {
    /// One of these words.
    Choice(&'static str, &'static [&'static str]),
    /// One of these words, or left out for the first.
    Optional(&'static str, &'static [&'static str]),
    /// A whole number, min to max.
    Int(&'static str, u64, u64),
    Text(&'static str),
    /// `--name` on the command line, a boolean over MCP.
    Flag(&'static str),
}

const ON_OFF: &[&str] = &["on", "off"];
const OUTPUTS: &[&str] = &["headphones", "speaker", "laptop"];
const BLUETOOTH: &[&str] = &["headphones", "speaker"];

/// A panel.zsh command, its last line as the answer.
fn sh(cmd: String) -> Result<String, String> {
    match shell(&cmd) {
        (true, line) => Ok(line),
        (false, line) => Err(line),
    }
}

/// A bluetooth device: its MAC's variable in panel.zsh, its name, and the
/// function that connects it.
fn bt(device: &str) -> (&'static str, &'static str, &'static str) {
    match device {
        "headphones" => ("$_AUDIO_HEADPHONES", "Blue Matrix", "bt"),
        _ => ("$_AUDIO_SPEAKER", "JBL", "jbl"),
    }
}

static API: &[Api] = &[
    Api {
        name: "state",
        launcher: None,
        confirm: false,
        help: "Everything the panel shows, as JSON (the same as --json)",
        args: &[],
        run: |_| Ok(state_json()),
    },
    Api {
        name: "output",
        launcher: Some("🎧"),
        confirm: false,
        help: "Connect a device and make it the only output",
        args: &[Arg::Choice("device", OUTPUTS)],
        run: |a| match a[0].as_str() {
            "laptop" => sh("sp".into()),
            d => {
                let (mac, _, connect) = bt(d);
                sh(format!("_audio_only {mac} {connect}"))
            }
        },
    },
    Api {
        name: "disconnect",
        launcher: Some("🔌"),
        confirm: false,
        help: "Turn a bluetooth device off",
        args: &[Arg::Choice("device", BLUETOOTH)],
        run: |a| {
            let (mac, name, _) = bt(&a[0]);
            sh(format!("_audio_bt_off {mac} \"{name}\""))
        },
    },
    Api {
        name: "meeting",
        launcher: Some("📞"),
        confirm: false,
        help: "Headphones in meeting mode, with their mic on",
        args: &[Arg::Choice("state", ON_OFF)],
        run: |a| sh(format!("_audio_only $_AUDIO_HEADPHONES meet {}", a[0])),
    },
    Api {
        name: "laptop-mic",
        launcher: Some("🎙"),
        confirm: false,
        help: "The laptop's own mic: on makes it the mic in use, off mutes it",
        args: &[Arg::Choice("state", ON_OFF)],
        run: |a| sh(format!("_audio_laptop_mic {}", a[0])),
    },
    Api {
        name: "volume",
        launcher: Some("🔊"),
        confirm: false,
        help: "An output's volume, in percent",
        args: &[Arg::Choice("device", OUTPUTS), Arg::Int("percent", 0, 100)],
        run: |a| sh(format!("_audio_set_volume {} {}", a[0], a[1])),
    },
    Api {
        name: "mute",
        launcher: Some("🔇"),
        confirm: false,
        help: "Mute or unmute the current output (sound) or mic",
        args: &[Arg::Choice("what", &["sound", "mic"]), Arg::Choice("state", ON_OFF)],
        run: |a| sh(format!("_audio_mute {} {}", a[0], a[1])),
    },
    Api {
        name: "screen",
        launcher: Some("💻"),
        confirm: false,
        help: "The laptop screen; off only with an external monitor",
        args: &[Arg::Choice("state", ON_OFF)],
        run: |a| sh(format!("_video_screen {}", a[0])),
    },
    Api {
        name: "sticky",
        launcher: None,
        confirm: false,
        help: "Pin an i3 window (its con_id) to the laptop screen, or 0 to let it go",
        args: &[Arg::Int("window", 0, u64::MAX)],
        run: |a| match a[0].as_str() {
            "0" => sh("_sticky_clear".into()),
            id => sh(format!("_sticky_set {id}")),
        },
    },
    Api {
        name: "wallpaper",
        launcher: None,
        confirm: false,
        help: "Set the wallpaper by file name, as in state's \"wallpaper\"",
        args: &[Arg::Text("file")],
        run: |a| sh(format!("_wallpaper_set {}", shell_quote(&a[0]))),
    },
    Api {
        name: "rebuild",
        launcher: Some("🛠️"),
        confirm: true,
        help: "Rebuild NixOS from the checkout; asks for the password in a window",
        args: &[
            Arg::Optional("apply", &["switch", "test", "boot"]),
            Arg::Flag("update"),
            Arg::Flag("clean"),
        ],
        run: |a| sh(format!("_system_rebuild {} {} {}", a[0], a[1], a[2])),
    },
    Api {
        name: "rollback",
        launcher: Some("⏪"),
        confirm: true,
        help: "Back to the previous NixOS generation; asks for the password in a window",
        args: &[],
        run: |_| sh("_system_rollback".into()),
    },
    Api {
        name: "disk-encryption",
        launcher: Some("🔐"),
        confirm: true,
        help: "Disk encryption at boot (off is easy boot); asks for the password in a window",
        args: &[Arg::Choice("state", ON_OFF)],
        run: |a| sh(format!("_easy_boot {}", if a[0] == "on" { "off" } else { "on" })),
    },
    Api {
        name: "mode",
        launcher: Some("🪟"),
        confirm: false,
        help: "The panel as a drawer on $mod+s, or full screen on its own workspace",
        args: &[Arg::Choice("mode", &["drawer", "fullscreen"])],
        run: |a| {
            set_mode(a[0] == "fullscreen");
            Ok(format!("Mode: {}", a[0]))
        },
    },
    Api {
        name: "workspace",
        launcher: Some("🗂️"),
        confirm: false,
        help: "The workspace full screen mode lives on, as its $mod key (0 is workspace 10)",
        args: &[Arg::Int("key", 0, 9)],
        run: |a| {
            set_workspace_key(a[0].parse().unwrap_or(0));
            if fullscreen_mode() && panel_window_exists() {
                move_to_workspace();
            }
            Ok(format!("Lives on $mod+{}", a[0]))
        },
    },
    Api {
        name: "at-login",
        launcher: Some("🔑"),
        confirm: false,
        help: "Whether the panel starts when you log in",
        args: &[Arg::Choice("state", ON_OFF)],
        run: |a| {
            set_setting("no-login", a[0] == "off");
            Ok(format!("Open at login: {}", a[0]))
        },
    },
    Api {
        name: "esc-closes",
        launcher: Some("⎋"),
        confirm: false,
        help: "Whether Esc closes the drawer, as $mod+s does",
        args: &[Arg::Choice("state", ON_OFF)],
        run: |a| {
            set_setting("no-esc-close", a[0] == "off");
            Ok(format!("Esc closes the drawer: {}", a[0]))
        },
    },
    Api {
        name: "window",
        launcher: Some("🎛️"),
        confirm: false,
        help: "Show, hide or toggle the panel window",
        args: &[Arg::Choice("action", &["show", "hide", "toggle"])],
        run: |a| {
            match a[0].as_str() {
                "show" => open(),
                "toggle" => toggle(),
                _ if !fullscreen_mode() && panel_window_exists() && !in_scratchpad() => hide_drawer(),
                _ => {}
            }
            Ok(format!("Window: {}", a[0]))
        },
    },
];

impl Arg {
    fn name(&self) -> &'static str {
        match self {
            Arg::Choice(n, _) | Arg::Optional(n, _) | Arg::Int(n, ..) | Arg::Text(n) | Arg::Flag(n) => n,
        }
    }

    /// A value from either side, checked; None for an optional one left out.
    fn check(&self, v: Option<&str>) -> Result<String, String> {
        let name = self.name();
        match (self, v) {
            (Arg::Optional(_, c), None) => Ok(c[0].to_string()),
            (Arg::Flag(_), v) => Ok(if v == Some("true") { "1" } else { "0" }.into()),
            (_, None) => Err(format!("{name} is missing")),
            (Arg::Choice(_, c) | Arg::Optional(_, c), Some(v)) if c.contains(&v) => Ok(v.into()),
            (Arg::Choice(_, c) | Arg::Optional(_, c), Some(v)) => Err(format!("{name}: {v}? one of {}", c.join(", "))),
            (Arg::Int(_, lo, hi), Some(v)) => match v.parse::<u64>() {
                Ok(n) if (*lo..=*hi).contains(&n) => Ok(n.to_string()),
                _ => Err(format!("{name}: a whole number from {lo} to {hi}")),
            },
            (Arg::Text(_), Some(v)) => Ok(v.into()),
        }
    }

    fn usage(&self) -> String {
        match self {
            Arg::Choice(_, c) => c.join("|"),
            Arg::Optional(_, c) => format!("[{}]", c.join("|")),
            Arg::Int(n, lo, hi) if *hi == u64::MAX => format!("{}({lo}+)", n.to_uppercase()),
            Arg::Int(_, lo, hi) => format!("{lo}-{hi}"),
            Arg::Text(n) => n.to_uppercase(),
            Arg::Flag(n) => format!("[--{n}]"),
        }
    }

    fn schema(&self) -> serde_json::Value {
        use serde_json::json;
        match self {
            Arg::Choice(_, c) => json!({ "type": "string", "enum": c }),
            Arg::Optional(_, c) => json!({ "type": "string", "enum": c, "default": c[0] }),
            Arg::Int(_, lo, hi) if *hi == u64::MAX => json!({ "type": "integer", "minimum": lo }),
            Arg::Int(_, lo, hi) => json!({ "type": "integer", "minimum": lo, "maximum": hi }),
            Arg::Text(_) => json!({ "type": "string" }),
            Arg::Flag(_) => json!({ "type": "boolean", "default": false }),
        }
    }
}

impl Api {
    /// Command-line words after the command's name: the words in order, and
    /// `--flag` anywhere.
    fn parse_cli(&self, words: &[String]) -> Result<Vec<String>, String> {
        let (flags, mut words): (Vec<_>, Vec<_>) = words.iter().map(String::as_str).partition(|w| w.starts_with("--"));
        words.reverse();
        let out = self
            .args
            .iter()
            .map(|arg| match arg {
                Arg::Flag(n) => arg.check(flags.contains(&format!("--{n}").as_str()).then_some("true")),
                Arg::Optional(_, c) if words.last().is_none_or(|w| !c.contains(w)) => arg.check(None),
                _ => arg.check(words.pop()),
            })
            .collect::<Result<Vec<_>, _>>()?;
        let known = |f: &&str| self.args.iter().any(|a| matches!(a, Arg::Flag(n) if f[2..] == **n));
        match (words.last(), flags.iter().find(|f| !known(f))) {
            (Some(w), _) | (_, Some(w)) => Err(format!("{w}? usage: {}", self.usage())),
            _ => Ok(out),
        }
    }

    /// An MCP tool call's arguments object.
    fn parse_json(&self, args: &serde_json::Value) -> Result<Vec<String>, String> {
        self.args
            .iter()
            .map(|arg| {
                let v = args.get(arg.name()).filter(|v| !v.is_null());
                let text = v.map(|v| v.as_str().map(str::to_string).unwrap_or_else(|| v.to_string()));
                arg.check(text.as_deref())
            })
            .collect()
    }

    fn usage(&self) -> String {
        std::iter::once(self.name.to_string()).chain(self.args.iter().map(Arg::usage)).collect::<Vec<_>>().join(" ")
    }

    fn tool(&self) -> serde_json::Value {
        let props: serde_json::Map<_, _> = self.args.iter().map(|a| (a.name().to_string(), a.schema())).collect();
        let required: Vec<_> =
            self.args.iter().filter(|a| matches!(a, Arg::Choice(..) | Arg::Int(..) | Arg::Text(_))).map(Arg::name).collect();
        serde_json::json!({
            "name": self.name,
            "description": self.help,
            "inputSchema": { "type": "object", "properties": props, "required": required },
        })
    }
}

fn ctl_help() -> String {
    let rows: Vec<_> = API.iter().map(|a| (a.usage(), a.help)).collect();
    let width = rows.iter().map(|(u, _)| u.len()).max().unwrap_or(0);
    let mut out = String::from(
        "control-panel ctl COMMAND — every control in the panel, for scripts and agents.\n\
         The same commands are MCP tools: control-panel mcp.\n\n",
    );
    for (usage, help) in rows {
        out += &format!("  {usage:width$}  {help}\n");
    }
    out
}

/// `control-panel ctl …`. Returns the exit code.
fn ctl(words: &[String]) -> i32 {
    let Some((name, rest)) = words.split_first() else {
        eprint!("{}", ctl_help());
        return 2;
    };
    if matches!(name.as_str(), "help" | "--help" | "-h") {
        print!("{}", ctl_help());
        return 0;
    }
    let Some(api) = API.iter().find(|a| a.name == name) else {
        eprint!("{name}?\n\n{}", ctl_help());
        return 2;
    };
    match api.parse_cli(rest).map(|a| (api.run)(&a)) {
        Err(e) => {
            eprintln!("{e}");
            2
        }
        Ok(Err(e)) => {
            eprintln!("{e}");
            1
        }
        Ok(Ok(out)) => {
            println!("{out}");
            0
        }
    }
}

/// The launcher's entries for an API row: one per combination of its
/// choices, with any number or text asked for as a Vicinae argument. Each is
/// (the words after `ctl`, the arguments to ask for). Flags stay off.
fn launcher_entries(api: &Api) -> Vec<(Vec<&'static str>, Vec<&'static Arg>)> {
    let mut combos: Vec<Vec<&'static str>> = vec![vec![]];
    let mut asked = vec![];
    for arg in api.args {
        match arg {
            Arg::Choice(_, c) | Arg::Optional(_, c) => {
                combos = combos.iter().flat_map(|w| c.iter().map(move |x| [w.clone(), vec![*x]].concat())).collect()
            }
            Arg::Int(..) | Arg::Text(_) => asked.push(arg),
            Arg::Flag(_) => {}
        }
    }
    combos.into_iter().map(|words| (words, asked.clone())).collect()
}

/// `control-panel --vicinae-scripts DIR EXE`: the API as Vicinae script
/// commands, so every launcher row is found on $mod+d. Run at every rebuild
/// (home.nix); replaces the ones it wrote before. Returns how many.
fn vicinae_scripts(dir: &std::path::Path, exe: &str) -> std::io::Result<usize> {
    std::fs::create_dir_all(dir)?;
    for entry in std::fs::read_dir(dir)?.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with("control-panel-") && name.ends_with(".sh") {
            std::fs::remove_file(entry.path())?;
        }
    }
    let mut count = 0;
    for api in API {
        let Some(icon) = api.launcher else { continue };
        let pretty = {
            let n = api.name.replace('-', " ");
            n[..1].to_uppercase() + &n[1..]
        };
        for (words, asked) in launcher_entries(api) {
            let title = if words.is_empty() { pretty.clone() } else { format!("{pretty}: {}", words.join(" ")) };
            let keywords: Vec<&str> = ["control panel", "settings", api.name].into_iter().chain(words.iter().copied()).collect();
            let mut script = format!(
                "#!/bin/sh\n\
                 # Generated by `control-panel --vicinae-scripts` (home.nix) from its API table. Edits are overwritten.\n\
                 # @vicinae.schemaVersion 1\n\
                 # @vicinae.title {title}\n\
                 # @vicinae.description {}\n\
                 # @vicinae.packageName Control Panel\n\
                 # @vicinae.mode silent\n\
                 # @vicinae.icon {icon}\n\
                 # @vicinae.keywords {}\n",
                api.help,
                serde_json::json!(keywords),
            );
            if api.confirm {
                script += "# @vicinae.needsConfirmation true\n";
            }
            for (i, arg) in asked.iter().enumerate() {
                let placeholder = match arg {
                    Arg::Int(n, lo, hi) => format!("{n} ({lo}-{hi})"),
                    a => a.name().to_string(),
                };
                script += &format!("# @vicinae.argument{} {}\n", i + 1, serde_json::json!({ "type": "text", "placeholder": placeholder }));
            }
            let passed: String = (1..=asked.len()).map(|i| format!(" \"${i}\"")).collect();
            script += &format!(
                "# @vicinae.exec [\"/bin/sh\"]\n\nexec {} ctl {}{passed}\n",
                shell_quote(exe),
                std::iter::once(api.name).chain(words.iter().copied()).collect::<Vec<_>>().join(" "),
            );
            let file = dir.join(format!("control-panel-{}.sh", std::iter::once(api.name).chain(words).collect::<Vec<_>>().join("-")));
            std::fs::write(&file, script)?;
            let mut perms = std::fs::metadata(&file)?.permissions();
            std::os::unix::fs::PermissionsExt::set_mode(&mut perms, 0o755);
            std::fs::set_permissions(&file, perms)?;
            count += 1;
        }
    }
    Ok(count)
}

/// `control-panel mcp`: the API as an MCP server on stdio, one JSON-RPC
/// message a line. Add it to Claude Code once:
///   claude mcp add --scope user control-panel -- control-panel mcp
fn mcp() {
    use serde_json::{Value, json};
    let mut stdout = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let Ok(line) = line else { break };
        let Ok(msg) = serde_json::from_str::<Value>(&line) else { continue };
        // Notifications have no id and want no answer.
        let Some(id) = msg.get("id").cloned() else { continue };
        let params = msg.get("params").cloned().unwrap_or(Value::Null);
        let reply = match msg["method"].as_str().unwrap_or("") {
            "initialize" => Ok(json!({
                "protocolVersion": params.get("protocolVersion").cloned().unwrap_or(json!("2025-06-18")),
                "capabilities": { "tools": {} },
                "serverInfo": { "name": "control-panel", "version": env!("CARGO_PKG_VERSION") },
                "instructions": "The desktop's control panel: audio outputs and volume, mute, meeting mode, the laptop screen, wallpaper, NixOS rebuild and rollback, disk encryption, and the panel window itself. Call state first to see what is on.",
            })),
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({ "tools": API.iter().map(Api::tool).collect::<Vec<_>>() })),
            "tools/call" => {
                let name = params["name"].as_str().unwrap_or("");
                match API.iter().find(|a| a.name == name) {
                    None => Err((-32602, format!("no tool {name}"))),
                    Some(api) => {
                        let result = api.parse_json(&params["arguments"]).and_then(|a| (api.run)(&a));
                        let (text, is_error) = match result {
                            Ok(t) => (t, false),
                            Err(e) => (e, true),
                        };
                        Ok(json!({ "content": [{ "type": "text", "text": text }], "isError": is_error }))
                    }
                }
            }
            m => Err((-32601, format!("no method {m}"))),
        };
        let out = match reply {
            Ok(result) => json!({ "jsonrpc": "2.0", "id": id, "result": result }),
            Err((code, message)) => json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message } }),
        };
        let _ = writeln!(stdout, "{out}");
        let _ = stdout.flush();
    }
}

/// Switch mode from the Settings section, without restarting.
fn set_mode(fullscreen: bool) {
    set_setting("fullscreen-mode", fullscreen);
    if fullscreen {
        i3(r#"[class="^control-panel$"] sticky disable, floating disable"#);
        move_to_workspace();
        set_fullscreen(true);
        open();
        give_back_agent_drawer();
    } else {
        show_drawer();
    }
}

/// When a rebuild takes effect: switch, test or boot.
#[derive(Clone, Copy, PartialEq)]
enum Apply {
    Now,
    Try,
    NextBoot,
}

impl Apply {
    fn mode(self) -> &'static str {
        match self {
            Apply::Now => "switch",
            Apply::Try => "test",
            Apply::NextBoot => "boot",
        }
    }
}

/// The command that gets back to one output, if more than one is on: a
/// bluetooth device that connected by itself becomes the output (it was just
/// switched on, so it is the one wanted), and with both connected the one
/// already playing stays and the other goes. None when it is already so.
fn one_output(s: &Status) -> Option<(&'static str, &'static str)> {
    const HEADPHONES: (&str, &str) = (
        "_audio_only $_AUDIO_HEADPHONES bt",
        "The headphones came on — switching to them…",
    );
    const SPEAKER: (&str, &str) = (
        "_audio_only $_AUDIO_SPEAKER jbl",
        "The JBL came on — switching to it…",
    );
    match (s.headphones.on, s.speaker.on, s.output.as_str()) {
        (true, false, out) if out != "headphones" => Some(HEADPHONES),
        (false, true, out) if out != "speaker" => Some(SPEAKER),
        (true, true, "speaker") => Some(SPEAKER),
        (true, true, _) => Some(HEADPHONES),
        _ => None,
    }
}

/// The panel's own settings, one file each under its state dir; a file
/// existing means the setting is set. Kept outside Nix so changing one needs
/// no rebuild.
///   sidebar-collapsed   the sidebar as icons
///   fullscreen-mode     full screen mode rather than drawer mode
///   no-login            do not open at login (`--login`)
///   no-esc-close        Esc does not close the drawer
///   workspace           which workspace it lives on, 0-9 ($mod+N)
fn state_file(name: &str) -> Option<PathBuf> {
    let state = std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state")))?;
    Some(state.join("control-panel").join(name))
}

fn setting(name: &str) -> bool {
    state_file(name).is_some_and(|f| f.exists())
}

fn set_setting(name: &str, on: bool) {
    if let Some(file) = state_file(name) {
        if on {
            let _ = std::fs::create_dir_all(file.parent().unwrap_or(&file));
            let _ = std::fs::write(&file, "");
        } else {
            let _ = std::fs::remove_file(&file);
        }
    }
}

/// The workspace key the panel lives on, 0–9 as on the keyboard: 0 is
/// $mod+0.
fn workspace_key() -> u8 {
    state_file("workspace")
        .and_then(|f| std::fs::read_to_string(f).ok())
        .and_then(|v| v.trim().parse().ok())
        .filter(|n: &u8| *n <= 9)
        .unwrap_or(0)
}

/// i3's number for that key: $mod+0 is workspace 10.
fn workspace_number() -> u8 {
    match workspace_key() {
        0 => 10,
        n => n,
    }
}

fn set_workspace_key(n: u8) {
    if let Some(file) = state_file("workspace") {
        let _ = std::fs::create_dir_all(file.parent().unwrap_or(&file));
        let _ = std::fs::write(&file, format!("{n}\n"));
    }
}

/// Move the panel's window to its workspace.
fn move_to_workspace() {
    let _ = Command::new("i3-msg")
        .args([
            "-q",
            &format!(r#"[class="^control-panel$"] move container to workspace number {}"#, workspace_number()),
        ])
        .status();
}

/// Full screen on or off, through i3.
fn set_fullscreen(on: bool) {
    let _ = Command::new("i3-msg")
        .args(["-q", &format!(r#"[class="^control-panel$"] fullscreen {}"#, if on { "enable" } else { "disable" })])
        .status();
}

/// The wallpapers to pick from: (filename, thumbnail), from the thumbnails the
/// package builds (PANEL_WALLPAPER_THUMBS), in wallpaper-N order.
fn wallpapers() -> Vec<(String, PathBuf)> {
    let Some(dir) = std::env::var_os("PANEL_WALLPAPER_THUMBS") else {
        return Vec::new();
    };
    let mut list: Vec<(String, PathBuf)> = std::fs::read_dir(dir)
        .map(|entries| {
            entries
                .filter_map(|e| e.ok())
                .map(|e| (e.file_name().to_string_lossy().into_owned(), e.path()))
                .collect()
        })
        .unwrap_or_default();
    // wallpaper-10 after wallpaper-9, not after wallpaper-1.
    let number = |n: &str| -> u32 {
        n.trim_start_matches("wallpaper-")
            .split('.')
            .next()
            .and_then(|d| d.parse().ok())
            .unwrap_or(u32::MAX)
    };
    list.sort_by(|a, b| number(&a.0).cmp(&number(&b.0)).then(a.0.cmp(&b.0)));
    list
}

struct Panel {
    status: Status,
    wallpapers: Vec<(String, PathBuf)>,
    scroll: ScrollHandle,
    /// Bumped by every smooth scroll, so a newer one cancels an older one.
    scroll_gen: u64,
    /// The tab shown: one section at a time, picked in the sidebar.
    tab: usize,
    /// Keyboard focus, for the scroll keys.
    focus: FocusHandle,
    /// When `g` was last pressed, for `gg`.
    last_g: Option<Instant>,
    /// How many tabs there are, as of the last render, for the Tab key.
    tabs: usize,
    apply: Apply,
    update_inputs: bool,
    clean: bool,
    busy: Option<SharedString>,
    /// When the running command started, for the elapsed time in the banner.
    busy_since: Option<Instant>,
    /// The control the running command is changing, and the value it is
    /// changing it to, shown at once rather than when the command finishes.
    pending: Option<(&'static str, bool)>,
    /// The sidebar as a strip of icons. Remembered across restarts.
    collapsed: bool,
    /// Drawer mode: bumped each time the drawer comes back from hiding, so
    /// it slides in again; and whether it is hidden now.
    shown: usize,
    hidden: bool,
    /// When the panel last switched outputs on its own (see `one_output`), so
    /// a switch that keeps failing is not retried every poll.
    last_enforced: Option<Instant>,
    message: SharedString,
    failed: bool,
    /// The Backup tab: what backup-dev last recorded, re-read every couple of
    /// seconds; "Back up now" pressed and not yet running; and why starting
    /// one failed.
    backup: backup::Backup,
    backup_starting: bool,
    backup_error: Option<String>,
}

impl Panel {
    fn new(cx: &mut Context<Self>) -> Self {
        // The Backup tab, re-read on its own: its files, and the timer.
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(2)).await;
                let b = cx.background_executor().spawn(async { backup::read() }).await;
                let alive = this
                    .update(cx, |this, cx| {
                        if this.backup_starting && b.running() {
                            this.backup_starting = false;
                        }
                        this.backup = b;
                        // Relative times ("12 min ago") move on regardless.
                        cx.notify();
                    })
                    .is_ok();
                if !alive {
                    break;
                }
            }
        })
        .detach();

        // Poll, so a device that connects or drops on its own shows up.
        cx.spawn(async move |this, cx| {
            loop {
                let s = cx.background_executor().spawn(async { status() }).await;
                let alive = this
                    .update(cx, |this, cx| {
                        if this.status != s {
                            this.status = s;
                            cx.notify();
                        }
                        // One output at a time, even when a device connects
                        // by itself (headphones out of their case, say).
                        let retry_ok = this
                            .last_enforced
                            .is_none_or(|t| t.elapsed() > Duration::from_secs(20));
                        if this.busy.is_none() && retry_ok {
                            if let Some((cmd, busy)) = one_output(&this.status) {
                                this.last_enforced = Some(Instant::now());
                                this.run(cmd.to_string(), busy, cx);
                            }
                        }
                    })
                    .is_ok();
                if !alive {
                    break;
                }
                cx.background_executor().timer(Duration::from_secs(2)).await;
            }
        })
        .detach();

        Panel {
            status: Status::default(),
            wallpapers: wallpapers(),
            scroll: ScrollHandle::new(),
            scroll_gen: 0,
            tab: 0,
            focus: cx.focus_handle(),
            last_g: None,
            tabs: 0,
            apply: Apply::Now,
            update_inputs: false,
            clean: false,
            busy: None,
            busy_since: None,
            pending: None,
            collapsed: setting("sidebar-collapsed"),
            shown: 0,
            hidden: false,
            last_enforced: None,
            message: "".into(),
            failed: false,
            backup: backup::read(),
            backup_starting: false,
            backup_error: None,
        }
    }

    /// Start a backup (the timer's service), and show it starting until the
    /// script reports it running.
    fn back_up_now(&mut self, cx: &mut Context<Self>) {
        self.backup_starting = true;
        self.backup_error = None;
        cx.notify();
        cx.spawn(async move |this, cx| {
            let result = cx.background_executor().spawn(async { backup::start() }).await;
            this.update(cx, |this, cx| {
                if let Err(e) = result {
                    this.backup_starting = false;
                    this.backup_error = Some(e);
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    /// The Backup tab: the last run and "Back up now", the schedule and
    /// where it goes, rsync's output when it failed, and the recent runs.
    fn backup_section(&self, cx: &mut Context<Self>) -> gpui::Div {
        let b = &self.backup;
        let running = self.backup_starting || b.running();

        let (glyph, tint, title, mut lines) = match &b.last {
            None => (
                INFO,
                None,
                "No backup yet".to_string(),
                vec![("The first runs a couple of minutes after login".to_string(), SUBTLE)],
            ),
            Some(r) if r.running() => (
                CLOCK,
                Some(GOLD),
                "Backing up…".to_string(),
                vec![(
                    format!("Started {} ({})", r.started_local, r.started.map(backup::ago).unwrap_or_default()),
                    SUBTLE,
                )],
            ),
            Some(r) => {
                let mut l = vec![(
                    format!(
                        "{}{}",
                        r.finished_local,
                        r.duration.map(|d| format!(" · took {}", backup::took(d))).unwrap_or_default()
                    ),
                    SUBTLE,
                )];
                if r.ok() {
                    l.extend(backup::sent_text(r).map(|t| (t, SUBTLE)));
                } else {
                    l.push((r.message.clone(), LOVE));
                }
                (
                    if r.ok() { CHECK } else { ALERT },
                    Some(if r.ok() { FOAM } else { LOVE }),
                    format!(
                        "{} {}",
                        if r.ok() { "Backed up" } else { "Failed" },
                        r.finished.map(backup::ago).unwrap_or_default()
                    ),
                    l,
                )
            }
        };
        if self.backup_starting && !b.running() {
            lines.insert(0, ("Starting…".to_string(), GOLD));
        }
        if let Some(e) = &self.backup_error {
            lines.push((e.clone(), LOVE));
        }
        let now_button = button("backup-now", if running { "Running" } else { "Back up now" }, !running)
            .when(!running, |d| d.on_click(cx.listener(|this, _: &ClickEvent, _, cx| this.back_up_now(cx))));
        let last = card().child(row(
            badge(glyph, tint.is_some(), tint.unwrap_or(FOAM)),
            title,
            lines,
            now_button,
        ));

        let next = match b.next {
            Some(t) if t > backup::now() => format!("Next backup in {}", backup::span(t - backup::now())),
            Some(_) => "Next backup due now".to_string(),
            None => "Not scheduled: the backup-dev timer is not running".to_string(),
        };
        let destination = b
            .last
            .as_ref()
            .map(|r| r.destination.clone())
            .filter(|d| !d.is_empty())
            .unwrap_or_else(|| "root@vm:/mnt/backup/hosts/xps/dev".into());
        let schedule = card().child(row(
            badge(CLOCK, false, IRIS),
            next,
            [
                Some(("At login, then every hour · one way, nothing deleted".to_string(), SUBTLE)),
                Some((format!("~/dev to {}", destination.trim_start_matches("root@")), MUTED)),
                b.newest_snapshot().map(|l| (format!("Newest snapshot {l}"), MUTED)),
            ]
            .into_iter()
            .flatten()
            .collect(),
            div(),
        ));

        let log = (!b.log_tail.is_empty()).then(|| {
            card()
                .p_3()
                .font_family(MONO)
                .text_xs()
                .text_color(rgb(SUBTLE))
                .children(b.log_tail.iter().map(|l| div().child(l.clone())))
        });

        let history = card().children(b.history.iter().enumerate().map(|(i, r)| {
            let detail = if r.ok() {
                backup::sent_text(r).unwrap_or_else(|| r.message.clone())
            } else {
                r.message.clone()
            };
            div()
                .flex()
                .items_center()
                .gap_3()
                .px_4()
                .py(px(8.))
                .when(i > 0, |d| d.border_t_1().border_color(rgb(OVERLAY)))
                .child(icon(if r.ok() { CHECK } else { ALERT }, 15., if r.ok() { FOAM } else { LOVE }))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w_0()
                        .child(div().text_sm().text_color(rgb(TEXT)).child(r.finished_local.clone()))
                        .child(
                            div()
                                .text_xs()
                                .text_color(rgb(if r.ok() { SUBTLE } else { LOVE }))
                                .truncate()
                                .child(detail),
                        ),
                )
                .child(div().text_xs().text_color(rgb(MUTED)).child(r.duration.map(backup::took).unwrap_or_default()))
        }));

        div()
            .flex()
            .flex_col()
            .gap_2()
            .child(last)
            .child(schedule)
            .when_some(log, |d, log| d.child(div().pt_3().child(heading("Last log"))).child(log))
            .child(div().pt_3().child(heading("History")))
            .child(if b.history.is_empty() {
                card().p_4().text_sm().text_color(rgb(MUTED)).child("No runs yet")
            } else {
                history
            })
    }

    /// Show tab `k`, from its top.
    fn show_tab(&mut self, k: usize, cx: &mut Context<Self>) {
        self.tab = k;
        self.scroll_gen += 1;
        self.scroll.set_offset(point(px(0.), px(0.)));
        cx.notify();
    }

    /// Scroll by `delta` (positive is down), eased, from wherever the last
    /// eased scroll was heading so that held keys keep accumulating.
    fn scroll_by(&mut self, delta: Pixels, cx: &mut Context<Self>) {
        let max = self.scroll.max_offset().height;
        let target = (self.scroll.offset().y - delta).clamp(-max, px(0.));
        self.animate_to(target, cx);
    }

    /// Ease the scroll offset to `target` over ~250ms. A newer call cancels
    /// an older one.
    fn animate_to(&mut self, target: Pixels, cx: &mut Context<Self>) {
        let from = self.scroll.offset().y;
        self.scroll_gen += 1;
        let generation = self.scroll_gen;
        cx.spawn(async move |this, cx| {
            const STEPS: u32 = 18;
            for step in 1..=STEPS {
                cx.background_executor().timer(Duration::from_millis(14)).await;
                let t = step as f32 / STEPS as f32;
                let eased = 1. - (1. - t).powi(3);
                let current = this
                    .update(cx, |this, cx| {
                        if this.scroll_gen != generation {
                            return false;
                        }
                        this.scroll.set_offset(point(px(0.), from + (target - from) * eased));
                        cx.notify();
                        true
                    })
                    .unwrap_or(false);
                if !current {
                    break;
                }
            }
        })
        .detach();
    }

    /// `run`, showing `key` at `to` straight away.
    fn toggle(&mut self, key: &'static str, to: bool, cmd: String, busy: &str, cx: &mut Context<Self>) {
        if self.busy.is_some() {
            return;
        }
        self.pending = Some((key, to));
        self.run(cmd, busy, cx);
    }

    /// Arrow keys, Page Up/Down and Home/End, and vim's j/k, Ctrl-d/u, gg
    /// and G.
    fn on_key(&mut self, ev: &KeyDownEvent, cx: &mut Context<Self>) {
        let k = &ev.keystroke;
        let page = self.scroll.bounds().size.height * 0.85;
        let step = px(80.);
        let max = self.scroll.max_offset().height;
        let ctrl = k.modifiers.control;
        let shift = k.modifiers.shift;
        let g_pending = self.last_g.take().is_some_and(|t| t.elapsed() < Duration::from_millis(800));
        match k.key.as_str() {
            // Off the UI thread: hiding asks i3 and may bring the agent drawer back.
            "escape" if !fullscreen_mode() && !setting("no-esc-close") => {
                cx.background_executor().spawn(async { hide_drawer() }).detach()
            }
            "down" | "j" if !ctrl => self.scroll_by(step, cx),
            "up" | "k" if !ctrl => self.scroll_by(-step, cx),
            "pagedown" | "space" => self.scroll_by(page, cx),
            "pageup" => self.scroll_by(-page, cx),
            "d" if ctrl => self.scroll_by(page / 2., cx),
            "u" if ctrl => self.scroll_by(-page / 2., cx),
            "home" => self.scroll_by(-(max + page), cx),
            "end" => self.scroll_by(max + page, cx),
            "g" if shift => self.scroll_by(max + page, cx),
            "g" if g_pending => self.scroll_by(-(max + page), cx),
            "g" => self.last_g = Some(Instant::now()),
            // Tab and Shift-Tab: the next and previous section, wrapping.
            "tab" if self.tabs > 0 => {
                let n = self.tabs;
                let at = self.tab.min(n - 1);
                self.show_tab(if shift { (at + n - 1) % n } else { (at + 1) % n }, cx);
            }
            _ => return,
        }
        cx.stop_propagation();
    }

    fn toggle_sidebar(&mut self, cx: &mut Context<Self>) {
        self.collapsed = !self.collapsed;
        set_setting("sidebar-collapsed", self.collapsed);
        cx.notify();
    }

    fn run(&mut self, cmd: String, busy: &str, cx: &mut Context<Self>) {
        if self.busy.is_some() {
            return;
        }
        self.busy = Some(busy.to_string().into());
        self.busy_since = Some(Instant::now());
        cx.notify();
        cx.spawn(async move |this, cx| {
            let (ok, line, s) = cx
                .background_executor()
                .spawn(async move {
                    let (ok, line) = shell(&cmd);
                    (ok, line, status())
                })
                .await;
            this.update(cx, |this, cx| {
                this.busy = None;
                this.busy_since = None;
                this.pending = None;
                this.failed = !ok;
                this.message = line.into();
                this.status = s;
                cx.notify();
            })
            .ok();
        })
        .detach();
    }
}

/// A device's volume, as ten bars rising left to right: click one to set
/// 10–100%. Dimmed while the device has no output.
fn volume_row(
    key: &'static str,
    volume: Option<u8>,
    playing: bool,
    enabled: bool,
    cx: &mut Context<Panel>,
) -> gpui::Div {
    let lit = volume.map(|v| (v as u32 + 5) / 10).unwrap_or(0);
    div()
        .flex()
        .items_center()
        .gap_3()
        .ml(px(62.))
        .mr_4()
        .py(px(6.))
        .border_t_1()
        .border_color(rgb(OVERLAY))
        .when(volume.is_none(), |d| d.opacity(0.45))
        .child(icon(if volume == Some(0) { VOLUME_OFF } else { VOLUME }, 15., SUBTLE))
        .child(div().flex().items_end().gap(px(3.)).flex_1().children((1..=10u32).map(|i| {
            let on = i <= lit;
            let can = enabled && volume.is_some();
            div()
                .id((key, i as usize))
                .flex()
                .items_end()
                .h(px(18.))
                .w(px(16.))
                .when(can, |d| d.cursor_pointer())
                .child(
                    div()
                        .w_full()
                        .h(px(5. + i as f32 * 1.3))
                        .rounded(px(2.))
                        // Coloured only on the output in use; grey otherwise.
                        .bg(rgb(match (on, playing) {
                            (true, true) => FOAM,
                            (true, false) => MUTED,
                            _ => HIGHLIGHT,
                        })),
                )
                .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                    if can {
                        this.run(
                            format!("_audio_set_volume {key} {}", i * 10),
                            "Setting the volume…",
                            cx,
                        );
                    }
                }))
        })))
        .child(
            div()
                .w(px(40.))
                .text_xs()
                .text_color(rgb(SUBTLE))
                .child(volume.map(|v| format!("{v}%")).unwrap_or_else(|| "—".to_string())),
        )
}

/// Small all-caps section label, like a grouped list in Settings.
/// A device's lines while a command is changing it: the state line becomes
/// "Connecting…" or "Disconnecting…", in amber.
fn working(mut lines: Vec<(String, u32)>, busy: bool, turning_on: bool) -> Vec<(String, u32)> {
    if busy {
        if let Some(state) = lines.get_mut(1) {
            *state = (
                if turning_on { "Connecting…" } else { "Disconnecting…" }.to_string(),
                GOLD,
            );
        }
    }
    lines
}

/// "Bose headphones · BC:87:…" and "Connected · playing · battery 10%".
fn device_lines(d: &Device, kind: &str, playing: bool) -> Vec<(String, u32)> {
    let (state, color) = match (d.on, playing) {
        (true, true) => ("Connected · playing", FOAM),
        (true, false) => ("Connected", SUBTLE),
        _ => ("Off", MUTED),
    };
    let mut lines = vec![
        (format!("{} · {}", d.product(kind), d.mac), MUTED),
        (state.to_string(), color),
    ];
    // Its own line, so only the battery turns red when it is low.
    if let (true, Some(b)) = (d.on, d.battery) {
        lines.push((
            format!("Battery {b}%{}", if b <= 20 { " · charge soon" } else { "" }),
            if b <= 20 { LOVE } else { MUTED },
        ));
    }
    lines
}

impl Render for Panel {
    fn render(&mut self, _window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let drawer = !fullscreen_mode();
        // What the screen shows: the latest status, with the control being
        // changed already at its new value.
        let mut s = self.status.clone();
        if let Some((key, to)) = self.pending {
            match key {
                "headphones" => s.headphones.on = to,
                "speaker" => s.speaker.on = to,
                "laptop" => s.output = "laptop".into(),
                "meeting" => s.meeting = to,
                "muted" => s.muted = to,
                "mic" => s.mic_muted = s.mic_muted.map(|_| to),
                "laptop_mic" => s.laptop_mic = Some(to),
                "screen_off" => s.screen_off = to,
                "easyboot" => s.easy_boot = Some(to),
                _ => {}
            }
        }
        let pending = self.pending.map(|(key, _)| key);
        let idle = self.busy.is_none();
        let hp = &s.headphones;
        let jbl = &s.speaker;

        // Sound: mute whatever is playing, and the mic when there is one.
        let mic = s.mic_muted;
        let sound = card()
            .child(row(
                badge(if s.muted { VOLUME_OFF } else { VOLUME }, s.muted, LOVE),
                "Mute sound".to_string(),
                vec![(
                    if s.output_name.is_empty() {
                        "Nothing to play on".to_string()
                    } else if s.muted {
                        format!("Muted · {}", s.output_name)
                    } else {
                        format!("Playing on {}", s.output_name)
                    },
                    if s.muted { LOVE } else { MUTED },
                )],
                switch("mute-sound", s.muted, idle).on_click(cx.listener(
                    |this, _: &ClickEvent, _, cx| {
                        let mute = !this.status.muted;
                        let to = if mute { "on" } else { "off" };
                        let busy = if mute { "Muting…" } else { "Unmuting…" };
                        this.toggle("muted", mute, format!("_audio_mute sound {to}"), busy, cx);
                    },
                )),
            ))
            ;

        let sound = sound.child(sub_row(
                if mic == Some(true) { MIC_OFF } else { MIC },
                "Mute microphone",
                match mic {
                    None => "No mic in use".to_string(),
                    Some(true) => format!("Muted · {}", s.mic_name),
                    Some(false) => format!("Live · {}", s.mic_name),
                },
                if mic == Some(true) { LOVE } else { MUTED },
                mic.is_none(),
                switch("mute-mic", mic == Some(true), idle && mic.is_some()).on_click(cx.listener(
                    |this, _: &ClickEvent, _, cx| {
                        if let Some(m) = this.status.mic_muted {
                            let to = if m { "off" } else { "on" };
                            let busy = if m { "Unmuting the mic…" } else { "Muting the mic…" };
                            this.toggle("mic", !m, format!("_audio_mute mic {to}"), busy, cx);
                        }
                    },
                )),
            ));
        let sound = sound.when_some(s.laptop_mic, |d, on| {
            d.child(sub_row(
                LAPTOP,
                "Laptop mic",
                if on { "In use" } else { "Off" }.to_string(),
                if on { FOAM } else { MUTED },
                false,
                switch("laptop-mic", on, idle).on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                    let (to, busy) = if on { ("off", "Turning the laptop mic off…") } else { ("on", "Turning the laptop mic on…") };
                    this.toggle("laptop_mic", !on, format!("_audio_laptop_mic {to}"), busy, cx);
                })),
            ))
        });

        let headphones_row = row(
            badge(HEADPHONES, hp.on, FOAM),
            hp.alias.clone(),
            working(device_lines(hp, "headphones", s.output == "headphones"), pending == Some("headphones"), hp.on),
            switch("headphones", hp.on, idle).on_click(cx.listener(
                |this, _: &ClickEvent, _, cx| {
                    if this.status.headphones.on {
                        this.toggle(
                            "headphones",
                            false,
                            "_audio_bt_off $_AUDIO_HEADPHONES \"Blue Matrix\"".into(),
                            "Disconnecting the headphones…",
                            cx,
                        );
                    } else {
                        this.toggle(
                            "headphones",
                            true,
                            "_audio_only $_AUDIO_HEADPHONES bt".into(),
                            "Connecting the headphones…",
                            cx,
                        );
                    }
                },
            )),
        );

        // Meeting mode lives inside the headphones card: it is a mode of the
        // headphones, so it is only usable while they are on.
        let meeting = sub_row(
            MIC,
            "Meeting mode",
            if !hp.on {
                "Turn the headphones on first"
            } else if s.meeting {
                "Headphone mic on · lower audio quality"
            } else {
                "High Fidelity · no mic"
            }
            .to_string(),
            if hp.on && s.meeting { GOLD } else { MUTED },
            !hp.on,
            switch("meeting", hp.on && s.meeting, idle && hp.on).on_click(cx.listener(
                |this, _: &ClickEvent, _, cx| {
                    if !this.status.headphones.on {
                        return;
                    }
                    if this.status.meeting {
                        this.toggle(
                            "meeting",
                            false,
                            "_audio_only $_AUDIO_HEADPHONES meet off".into(),
                            "Leaving meeting mode…",
                            cx,
                        );
                    } else {
                        this.toggle(
                            "meeting",
                            true,
                            "_audio_only $_AUDIO_HEADPHONES meet on".into(),
                            "Switching to meeting mode…",
                            cx,
                        );
                    }
                },
            )),
        );

        let speaker = row(
            badge(SPEAKER, jbl.on, FOAM),
            jbl.alias.clone(),
            working(device_lines(jbl, "speaker", s.output == "speaker"), pending == Some("speaker"), jbl.on),
            switch("speaker", jbl.on, idle).on_click(cx.listener(
                |this, _: &ClickEvent, _, cx| {
                    if this.status.speaker.on {
                        this.toggle(
                            "speaker",
                            false,
                            "_audio_bt_off $_AUDIO_SPEAKER \"JBL\"".into(),
                            "Disconnecting the JBL…",
                            cx,
                        );
                    } else {
                        this.toggle(
                            "speaker",
                            true,
                            "_audio_only $_AUDIO_SPEAKER jbl".into(),
                            "Connecting the JBL…",
                            cx,
                        );
                    }
                },
            )),
        );

        let laptop_on = s.output == "laptop";
        let laptop = row(
            badge(LAPTOP, laptop_on, FOAM),
            "Laptop speakers".to_string(),
            vec![if pending == Some("laptop") {
                ("Switching…".to_string(), GOLD)
            } else {
                (
                    if laptop_on { "Playing" } else { "Not in use" }.to_string(),
                    if laptop_on { FOAM } else { MUTED },
                )
            }],
            button("laptop", if laptop_on { "In use" } else { "Use" }, idle && !laptop_on)
                .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                    if !laptop_on {
                        this.toggle("laptop", true, "sp".into(), "Switching to the laptop speakers…", cx);
                    }
                })),
        );

        // The laptop screen, only on a docked setup. Turning it off needs an
        // external monitor to be connected, or nothing would be lit.
        let video = s.external.clone().map(|ext| {
            let docked = !ext.is_empty();
            let screen_row = row(
                badge(DISPLAY, docked && !s.screen_off, IRIS),
                "Laptop screen".to_string(),
                vec![if !docked {
                    ("No external monitor · stays on".to_string(), MUTED)
                } else if s.screen_off {
                    (format!("Off · showing on {ext}"), GOLD)
                } else {
                    (format!("On · also showing on {ext}"), SUBTLE)
                }],
                switch("screen", !s.screen_off, idle && docked).on_click(cx.listener(
                    move |this, _: &ClickEvent, _, cx| {
                        if !docked {
                            return;
                        }
                        if this.status.screen_off {
                            this.toggle("screen_off", false, "_video_screen on".into(), "Turning the laptop screen on…", cx);
                        } else {
                            this.toggle("screen_off", true, "_video_screen off".into(), "Turning the laptop screen off…", cx);
                        }
                    },
                )),
            );
            screen_row
        });

        // Sticky window: one window kept on the laptop screen whatever
        // workspace you switch to. Needs a second screen to be worth it, and
        // a dock setup to know which screen is the laptop's.
        let docked = s.external.as_deref().is_some_and(|e| !e.is_empty());
        let sticky_name = s
            .sticky
            .and_then(|id| s.windows.iter().find(|(w, _, _)| *w == id))
            .map(|(_, class, title)| window_label(class, title));
        let mut pick = |id: Option<u64>, label: String, chosen: bool, ix: usize| {
            div()
                .id(("sticky", ix))
                .flex()
                .items_center()
                .gap_2()
                .ml(px(62.))
                .mr_4()
                .py(px(6.))
                .border_t_1()
                .border_color(rgb(OVERLAY))
                .text_sm()
                .text_color(rgb(if chosen { TEXT } else { SUBTLE }))
                .when(idle && docked && !chosen, |d| d.cursor_pointer().hover(|d| d.text_color(rgb(TEXT))))
                .child(
                    div()
                        .flex_none()
                        .w(px(16.))
                        .when(chosen, |d| d.child(icon(CHECK, 15., FOAM))),
                )
                .child(div().flex_1().overflow_hidden().child(label))
                .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                    if chosen || !docked {
                        return;
                    }
                    match id {
                        Some(id) => this.run(format!("_sticky_set {id}"), "Making it sticky…", cx),
                        None => this.run("_sticky_clear".into(), "Letting it go…", cx),
                    }
                }))
        };
        let picks: Vec<_> = if docked {
            std::iter::once(pick(None, "None".to_string(), s.sticky.is_none(), 0))
                .chain(s.windows.iter().enumerate().map(|(i, (id, class, title))| {
                    pick(Some(*id), window_label(class, title), s.sticky == Some(*id), i + 1)
                }))
                .collect()
        } else {
            Vec::new()
        };
        let sticky_card = card()
            .when(!docked, |d| d.opacity(0.5))
            .child(row(
                badge(PIN, sticky_name.is_some(), FOAM),
                "Sticky window".to_string(),
                vec![(
                    if !docked {
                        "Needs an external monitor".to_string()
                    } else {
                        match &sticky_name {
                            Some(name) => format!("{name} · stays on the laptop screen"),
                            None => "Pick a window to keep on the laptop screen".to_string(),
                        }
                    },
                    if sticky_name.is_some() && docked { FOAM } else { MUTED },
                )],
                div(),
            ))
            .children(picks);

        // The system, when a checkout is configured. Rebuild's sub-toggles
        // are the choices the shell aliases make (home/shell/aliases.nix).
        let system = s.generation.clone().map(|generation| {
            let apply = self.apply;
            let segment = |id: &'static str, label: &'static str, value: Apply| {
                let on = apply == value;
                div()
                    .id(id)
                    .px(px(10.))
                    .py(px(3.))
                    .rounded_md()
                    .text_xs()
                    .when(on, |d| {
                        d.bg(rgb(HIGHLIGHT))
                            .shadow_sm()
                            .font_weight(FontWeight::SEMIBOLD)
                    })
                    .text_color(rgb(if on { TEXT } else { SUBTLE }))
                    .when(!on, |d| d.cursor_pointer().hover(|d| d.text_color(rgb(TEXT))))
                    .child(label)
                    .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                        this.apply = value;
                        cx.notify();
                    }))
            };
            let rebuild = card()
                .child(row(
                    badge(REBUILD, false, PINE),
                    "Rebuild NixOS".to_string(),
                    vec![(format!("Generation {generation} · asks for your password"), MUTED)],
                    button("rebuild", "Rebuild", idle).on_click(cx.listener(
                        |this, _: &ClickEvent, _, cx| {
                            let cmd = format!(
                                "_system_rebuild {} {} {}",
                                this.apply.mode(),
                                this.update_inputs as u8,
                                this.clean as u8
                            );
                            let busy = if this.update_inputs {
                                "Updating inputs and rebuilding NixOS…"
                            } else {
                                "Rebuilding NixOS…"
                            };
                            this.run(cmd, busy, cx);
                        },
                    )),
                ))
                .child(sub_row(
                    REBUILD,
                    "Update all inputs first",
                    if self.update_inputs {
                        "nix flake update, then build · like sync-nix"
                    } else {
                        "Build the current lockfile · like rebuild"
                    }
                    .to_string(),
                    MUTED,
                    false,
                    switch("update-inputs", self.update_inputs, idle).on_click(cx.listener(
                        |this, _: &ClickEvent, _, cx| {
                            this.update_inputs = !this.update_inputs;
                            cx.notify();
                        },
                    )),
                ))
                .child(sub_row(
                    CHECK,
                    "Apply",
                    match apply {
                        Apply::Now => "Live now and at every boot",
                        Apply::Try => "Live now, boot menu unchanged · like rebuild-test",
                        Apply::NextBoot => "From the next startup",
                    }
                    .to_string(),
                    MUTED,
                    false,
                    div()
                        .flex()
                        .flex_none()
                        .p(px(2.))
                        .rounded_lg()
                        .bg(rgb(OVERLAY))
                        .child(segment("apply-now", "Now", Apply::Now))
                        .child(segment("apply-try", "Try", Apply::Try))
                        .child(segment("apply-boot", "Next boot", Apply::NextBoot)),
                ))
                .child(sub_row(
                    ALERT,
                    "Delete old generations",
                    "Older than 30 days, as sync-nix does".to_string(),
                    MUTED,
                    false,
                    switch("clean", self.clean, idle).on_click(cx.listener(
                        |this, _: &ClickEvent, _, cx| {
                            this.clean = !this.clean;
                            cx.notify();
                        },
                    )),
                ));

            let has_previous = !s.previous.is_empty();
            let rollback = card().child(row(
                badge(ROLLBACK, false, PINE),
                "Roll back".to_string(),
                vec![if has_previous {
                    (format!("Back to generation {} · asks for your password", s.previous), MUTED)
                } else {
                    ("No earlier generation".to_string(), MUTED)
                }],
                button("rollback", "Roll back", idle && has_previous).on_click(cx.listener(
                    move |this, _: &ClickEvent, _, cx| {
                        if has_previous {
                            this.run("_system_rollback".into(), "Rolling back…", cx);
                        }
                    },
                )),
            ));

            // Disk encryption is easy boot the other way round: on means the
            // disk asks for its passphrase at startup (easy boot off).
            let easy = s.easy_boot.map(|easy_on| {
                let encrypted = !easy_on;
                card().child(row(
                    badge(if encrypted { LOCK } else { UNLOCK }, encrypted, FOAM),
                    "Disk encryption".to_string(),
                    vec![
                        if encrypted {
                            ("On · disk passphrase and login password at startup".to_string(), SUBTLE)
                        } else {
                            ("Off · the disk unlocks itself, no login password".to_string(), SUBTLE)
                        },
                        ("Changes apply from the next startup".to_string(), MUTED),
                    ],
                    switch("disk-encryption", encrypted, idle).on_click(cx.listener(
                        move |this, _: &ClickEvent, _, cx| {
                            if encrypted {
                                this.toggle("easyboot", true, "_easy_boot on".into(), "Turning disk encryption off…", cx);
                            } else {
                                this.toggle("easyboot", false, "_easy_boot off".into(), "Turning disk encryption on…", cx);
                            }
                        },
                    )),
                ))
            });

            div()
                .flex()
                .flex_col()
                .gap_2()
                .child(rebuild)
                .child(rollback)
                .children(easy)
        });

        // Wallpapers as a grid of thumbnails; the chosen one is ringed.
        let wallpaper = (!self.wallpapers.is_empty()).then(|| {
            // Four to a row, each a quarter of the width at 16:9; the padding
            // on each tile is the gap between them.
            div()
                .flex()
                .flex_wrap()
                .p(px(6.))
                .children(self.wallpapers.iter().enumerate().map(|(i, (name, thumb))| {
                    let chosen = *name == s.wallpaper;
                    let name = name.clone();
                    div()
                        .w(relative(0.25))
                        .p(px(6.))
                        .child(
                            div()
                                .id(("wallpaper", i))
                                .w_full()
                                .map(|mut d| {
                                    d.style().aspect_ratio = Some(16. / 9.);
                                    d
                                })
                                .rounded_lg()
                                .overflow_hidden()
                                .border_2()
                                .border_color(rgb(if chosen { FOAM } else { SURFACE }))
                                .when(idle && !chosen, |d| {
                                    d.cursor_pointer().hover(|d| d.border_color(rgb(HIGHLIGHT)))
                                })
                                .child(img(thumb.clone()).size_full().object_fit(ObjectFit::Cover))
                                .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                                    if this.status.wallpaper != name {
                                        this.run(
                                            format!("_wallpaper_set {}", shell_quote(&name)),
                                            "Changing the wallpaper…",
                                            cx,
                                        );
                                    }
                                })),
                        )
                }))
        });

        // What is happening, at the top where it is seen: amber while a
        // command runs, red when one failed, the result line otherwise.
        let banner = match (&self.busy, self.message.is_empty()) {
            (Some(b), _) => Some((
                match self.busy_since {
                    Some(t) => format!("{b}  {}s", t.elapsed().as_secs()).into(),
                    None => b.clone(),
                },
                GOLD,
                REBUILD,
            )),
            (None, false) if self.failed => Some((self.message.clone(), LOVE, ALERT)),
            (None, false) => Some((self.message.clone(), FOAM, CHECK)),
            (None, true) => None,
        };

        // The scroller holds one column at its natural height; a flex column
        // that was itself the scroller squeezed the cards to fit instead.
        let busy = self.busy.is_some();
        let title_and_banner = div()
            .flex()
            .flex_col()
            .flex_none()
            .gap_2()
            .when_some(banner, |d, (text, color, path)| {
                d.pt_3().child(
                    div()
                        .flex()
                        .items_center()
                        .gap_2()
                        .px_3()
                        .py(px(10.))
                        .rounded_xl()
                        .bg(rgb(SURFACE))
                        .border_1()
                        .border_color(rgb(color))
                        .text_sm()
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(rgb(color))
                        .child(if busy {
                            // Spins for as long as something runs; the frames
                            // it asks for also keep the elapsed time ticking.
                            icon(path, 18., color)
                                .with_animation(
                                    "busy",
                                    Animation::new(Duration::from_millis(900)).repeat(),
                                    |svg, delta| svg.with_transformation(Transformation::rotate(percentage(delta))),
                                )
                                .into_any_element()
                        } else {
                            icon(path, 18., color).into_any_element()
                        })
                        .child(div().flex_1().child(text))
                        // A finished result can be dismissed; progress cannot.
                        .when(!busy, |d| {
                            d.child(
                                div()
                                    .id("dismiss")
                                    .flex()
                                    .flex_none()
                                    .items_center()
                                    .justify_center()
                                    .size(px(22.))
                                    .rounded_md()
                                    .cursor_pointer()
                                    .hover(|d| d.bg(rgb(OVERLAY)))
                                    .child(icon(CLOSE, 13., SUBTLE))
                                    .tip("Dismiss")
                                    .on_click(cx.listener(|this, _: &ClickEvent, _, cx| {
                                        this.message = "".into();
                                        this.failed = false;
                                        cx.notify();
                                    })),
                            )
                        }),
                )
            });

        // Each section is one direct child of the scroller, so the sidebar
        // can find it (ScrollHandle tracks direct children only).
        let section = |name: &'static str| {
            div()
                .flex()
                .flex_col()
                .flex_none()
                .gap_2()
                .pt_3()
                .pb_2()
                .child(heading(name))
        };
        // Audio and the laptop screen on one page: Video's card goes under the
        // audio cards, with a heading of its own, when there is a screen to drive.
        let mut sections: Vec<(&'static str, &'static str, AnyElement)> = vec![(
            "Audio & Video",
            VOLUME,
            section("Audio & Video")
                .child(sound)
                .child(
                    card()
                        .child(headphones_row)
                        .child(volume_row("headphones", hp.volume, s.output == "headphones", idle, cx))
                        .child(meeting),
                )
                .child(
                    card()
                        .child(speaker)
                        .child(volume_row("speaker", jbl.volume, s.output == "speaker", idle, cx)),
                )
                .child(
                    card()
                        .child(laptop)
                        .child(volume_row("laptop", s.laptop_volume, s.output == "laptop", idle, cx)),
                )
                .when_some(video, |d, video| d.child(div().pt_3().child(heading("Video"))).child(card().child(video)))
                .into_any_element(),
        )];
        sections.push((
            "Workspaces",
            WORKSPACE,
            section("Workspaces").child(sticky_card).into_any_element(),
        ));
        if let Some(grid) = wallpaper {
            sections.push((
                "Wallpaper",
                WALLPAPER,
                section("Wallpaper").child(card().child(grid)).into_any_element(),
            ));
        }
        sections.push((
            "Backup",
            BACKUP,
            section("Backup").child(self.backup_section(cx)).into_any_element(),
        ));
        if let Some(system) = system {
            sections.push(("System", REBUILD, section("System").child(system).into_any_element()));
        }

        // The panel's own settings.
        let fullscreen = fullscreen_mode();
        let at_login = !setting("no-login");
        let mode_picker = ui::segmented([(false, "Drawer"), (true, "Full screen")].map(|(full, label)| {
            ui::chip(("mode", full as usize), label, full == fullscreen).on_click(cx.listener(
                move |_, _: &ClickEvent, _, cx| {
                    set_mode(full);
                    cx.notify();
                },
            ))
        }));
        sections.push((
            "Settings",
            SETTINGS,
            section("Settings")
                .child(
                    card()
                        .child(row(
                            badge(if fullscreen { EXPAND } else { SIDEBAR }, true, FOAM),
                            "Mode".to_string(),
                            vec![(
                                if fullscreen {
                                    format!("Full screen on $mod+{}", workspace_key())
                                } else {
                                    "A drawer on the right, on $mod+s".to_string()
                                },
                                MUTED,
                            )],
                            mode_picker,
                        ))
                        .when(fullscreen, |card| card.child(sub_row(
                            WORKSPACE,
                            "Workspace",
                            format!("Lives on $mod+{}", workspace_key()),
                            MUTED,
                            false,
                            div()
                                .flex()
                                .flex_none()
                                .p(px(2.))
                                .rounded_lg()
                                .bg(rgb(OVERLAY))
                                .children((0..=9u8).map(|n| {
                                    let on = n == workspace_key();
                                    div()
                                        .id(("workspace", n as usize))
                                        .w(px(22.))
                                        .py(px(3.))
                                        .flex()
                                        .justify_center()
                                        .rounded_md()
                                        .text_xs()
                                        .when(on, |d| {
                                            d.bg(rgb(HIGHLIGHT)).shadow_sm().font_weight(FontWeight::SEMIBOLD)
                                        })
                                        .text_color(rgb(if on { TEXT } else { SUBTLE }))
                                        .when(!on, |d| d.cursor_pointer().hover(|d| d.text_color(rgb(TEXT))))
                                        .child(n.to_string())
                                        .on_click(cx.listener(move |_, _: &ClickEvent, _, cx| {
                                            set_workspace_key(n);
                                            move_to_workspace();
                                            cx.notify();
                                        }))
                                })),
                        )))
                        .child(sub_row(
                            LOGIN,
                            "Open at login",
                            match (at_login, fullscreen) {
                                (false, _) => "Only when opened",
                                (true, true) => "When you log in",
                                (true, false) => "Started hidden at login, ready on $mod+s",
                            }
                            .to_string(),
                            MUTED,
                            false,
                            switch("at-login", at_login, true).on_click(cx.listener(
                                move |_, _: &ClickEvent, _, cx| {
                                    set_setting("no-login", at_login);
                                    cx.notify();
                                },
                            )),
                        ))
                        .when(!fullscreen, |card| {
                            let esc = !setting("no-esc-close");
                            card.child(sub_row(
                                CLOSE,
                                "Esc closes it",
                                if esc { "As $mod+s does" } else { "Only $mod+s closes it" }.to_string(),
                                MUTED,
                                false,
                                switch("esc-closes", esc, true).on_click(cx.listener(
                                    move |_, _: &ClickEvent, _, cx| {
                                        set_setting("no-esc-close", esc);
                                        cx.notify();
                                    },
                                )),
                            ))
                        }),
                )
                .into_any_element(),
        ));

        // A dot on a section's sidebar entry when something in it needs
        // attention: a battery about to die, or /boot about to fill.
        let low = |d: &Device| d.on && d.battery.is_some_and(|b| b <= 20);
        let alert = |name: &str| -> Option<u32> {
            match name {
                "Audio & Video" if low(&s.headphones) || low(&s.speaker) => Some(LOVE),
                "System" if s.disk_boot.is_some_and(|(free, size)| size > 0 && free * 10 < size) => {
                    Some(LOVE)
                }
                "Backup" if self.backup.failed() => Some(LOVE),
                _ => None,
            }
        };

        // One tab at a time; a section that went away (the monitor came
        // unplugged, say) falls back to the last tab.
        let active = self.tab.min(sections.len() - 1);
        self.tabs = sections.len();

        // The machine, at the bottom of the sidebar in its own colour: uptime
        // and battery health.
        let mut machine: Vec<(&'static str, String)> = Vec::new();
        if let Some(secs) = s.uptime {
            machine.push((CLOCK, format!("Up {}", uptime_text(secs))));
        }
        if let Some(h) = s.battery_health {
            machine.push((
                BATTERY,
                match s.battery_cycles {
                    Some(c) => format!("Battery health {h}% · {c} cycles"),
                    None => format!("Battery health {h}%"),
                },
            ));
        }
        let machine_tip: SharedString = std::iter::once(if s.booted.is_empty() {
            String::new()
        } else {
            format!("Booted {}", s.booted)
        })
        .chain(machine.iter().map(|(_, t)| t.clone()))
        .filter(|t| !t.is_empty())
        .collect::<Vec<_>>()
        .join("\n")
        .into();

        // Expanded: named sections. Collapsed: a strip of icons, each with
        // its name as a tooltip. The nav starts level with the page's first
        // heading; the collapse button sits at the bottom, on the left.
        let collapsed = self.collapsed;
        let toggle = div()
            .id("sidebar-toggle")
            .flex()
            .flex_none()
            .items_center()
            .justify_center()
            .size(px(32.))
            .rounded_lg()
            .cursor_pointer()
            .hover(|d| d.bg(rgb(OVERLAY)))
            .child(icon(SIDEBAR, 17., SUBTLE))
            .tooltip(move |_, cx| {
                let text: SharedString = if collapsed {
                    format!("Show sidebar\n{machine_tip}").into()
                } else {
                    "Hide sidebar".into()
                };
                cx.new(|_| Tooltip(text)).into()
            })
            .on_click(cx.listener(|this, _: &ClickEvent, _, cx| this.toggle_sidebar(cx)));

        let sidebar = div()
            .flex()
            .flex_col()
            .flex_none()
            .w(px(if collapsed { 56. } else { 220. }))
            .h_full()
            .px(px(if collapsed { 10. } else { 12. }))
            // Level with the page's first heading.
            .pt(px(8.))
            .pb_3()
            .map(|d| match drawer {
                // A shade lighter than the glass, as SURFACE is than BASE.
                true => d.bg(white(0x08)).border_r_1().border_color(hairline()),
                false => d.bg(rgb(SURFACE)).border_r_1().border_color(rgb(OVERLAY)),
            })
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .gap(px(2.))
                    .children(sections.iter().enumerate().map(|(k, (name, path, _))| {
                        let name = *name;
                        let on = k == active;
                        div()
                            .id(("nav", k))
                            .flex()
                            .items_center()
                            .gap_2()
                            .when(collapsed, |d| d.justify_center().size(px(36.)))
                            .when(!collapsed, |d| d.px_2().py(px(7.)))
                            .rounded_lg()
                            .text_sm()
                            .cursor_pointer()
                            .when(on, |d| d.bg(rgb(OVERLAY)).font_weight(FontWeight::SEMIBOLD))
                            .when(!on, |d| d.hover(|d| d.bg(rgb(BASE)).text_color(rgb(TEXT))))
                            .text_color(rgb(if on { TEXT } else { SUBTLE }))
                            .relative()
                            .child(icon(path, if collapsed { 18. } else { 16. }, if on { FOAM } else { SUBTLE }))
                            .when(!collapsed, |d| d.child(div().flex_1().child(name)))
                            .when_some(alert(name), |d, color| {
                                let dot = div().size(px(7.)).rounded_full().bg(rgb(color));
                                if collapsed {
                                    d.child(dot.absolute().top(px(6.)).right(px(6.)))
                                } else {
                                    d.child(dot.mr_1())
                                }
                            })
                            .when(collapsed, |d| d.tooltip(move |_, cx| cx.new(|_| Tooltip(name.into())).into()))
                            .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| this.show_tab(k, cx)))
                    })),
            )
            .when(!collapsed && !machine.is_empty(), |d| {
                d.child(
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(5.))
                        .px_2()
                        .pb_3()
                        .text_xs()
                        .text_color(rgb(IRIS))
                        .children(machine.into_iter().map(|(path, text)| {
                            div()
                                .flex()
                                .items_center()
                                .gap_2()
                                .child(icon(path, 13., IRIS))
                                .child(text)
                        })),
                )
            })
            .child(div().flex().when(collapsed, |d| d.justify_center()).child(toggle));

        // The drawer's scroll bar: drag the thumb, or click the track to jump.
        // A move cancels any smooth scroll still running.
        let scrollbar = {
            let panel = cx.entity();
            ui::scrollbar(
                "scroll",
                &self.scroll,
                std::rc::Rc::new(move |_, cx| {
                    panel.update(cx, |this, cx| {
                        this.scroll_gen += 1;
                        cx.notify()
                    })
                }),
            )
        };

        let content = div()
            .id("panel")
            .size_full()
            .overflow_y_scroll()
            .track_scroll(&self.scroll)
            .flex()
            .flex_col()
            .px_6()
            .pt_1()
            .pb_5()
            .text_color(rgb(TEXT))
            .child(title_and_banner)
            .children(sections.into_iter().nth(active).map(|(_, _, element)| element));

        let root = div()
            .id("root")
            .track_focus(&self.focus)
            .on_key_down(cx.listener(|this, ev: &KeyDownEvent, _, cx| this.on_key(ev, cx)))
            .flex()
            .size_full()
            .font_family(FONT)
            .map(|d| match drawer {
                true => d.bg(glass()).border_l_1().border_color(hairline()),
                false => d.bg(rgb(BASE)),
            })
            // PANEL_DEBUG_SCROLL=1 logs every wheel event the window gets, to
            // tell "no events arrive" from "events arrive but do not scroll".
            .when(std::env::var_os("PANEL_DEBUG_SCROLL").is_some(), |d| {
                let handle = self.scroll.clone();
                d.on_scroll_wheel(move |ev: &gpui::ScrollWheelEvent, _, _| {
                    eprintln!(
                        "scroll-wheel {:?} at {:?}: offset now {:?} of max {:?}",
                        ev.delta,
                        ev.position,
                        handle.offset().y,
                        handle.max_offset().height
                    );
                })
            })
            .child(sidebar)
            .child(
                div()
                    .relative()
                    .flex_1()
                    .h_full()
                    .child(content)
                    .children(scrollbar),
            );
        if !drawer {
            return root.into_any_element();
        }
        // As the agent drawer: the window covers the strip from the start,
        // transparent, and the panel slides across it from the right edge.
        div()
            .size_full()
            .relative()
            .overflow_hidden()
            .child(ui::slide_in_from_right(("slide-in", self.shown), root.absolute().top_0()))
            .into_any_element()
    }
}

fn two_numbers(v: &str) -> Option<(u64, u64)> {
    let mut it = v.split_whitespace().map(|n| n.parse().ok());
    Some((it.next()??, it.next()??))
}

/// "Chrome — Time for St-Louis to…": a window as the picker lists it.
fn window_label(class: &str, title: &str) -> String {
    let app = class.trim_start_matches("md.obsidian.").replace("Google-chrome", "Chrome");
    let title: String = if title.chars().count() > 70 {
        title.chars().take(69).collect::<String>() + "…"
    } else {
        title.to_string()
    };
    if title.is_empty() || title == app {
        app
    } else {
        format!("{app} — {title}")
    }
}

/// "6 days, 4 hours", "3 hours, 12 minutes", "8 minutes": the two largest
/// units that are not zero.
fn uptime_text(secs: u64) -> String {
    let units = [(86_400, "day"), (3_600, "hour"), (60, "minute")];
    let mut parts = Vec::new();
    let mut rest = secs;
    for (size, name) in units {
        let n = rest / size;
        rest %= size;
        if n > 0 || (!parts.is_empty() && parts.len() < 2) {
            if n > 0 {
                parts.push(format!("{n} {name}{}", if n == 1 { "" } else { "s" }));
            }
        }
        if parts.len() == 2 {
            break;
        }
    }
    if parts.is_empty() {
        "less than a minute".to_string()
    } else {
        parts.join(", ")
    }
}

/// Single-quoted for zsh, so a filename cannot break out of the command.
fn shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', r"'\''"))
}

fn main() {
    let arg = std::env::args().nth(1);
    match arg.as_deref() {
        Some("--json") => return print_json(),
        Some("--bar") => return print_bar(),
        Some("--open") => return open(),
        Some("--toggle") => return toggle(),
        Some("--make-way") => return make_way(),
        Some("ctl") => std::process::exit(ctl(&std::env::args().skip(2).collect::<Vec<_>>())),
        Some("mcp") => return mcp(),
        Some("--vicinae-scripts") => {
            // EXE is the wrapper (bin/control-panel), which sets PATH and the
            // rest; this process is the bare binary it runs, so it cannot
            // name it itself.
            let args: Vec<String> = std::env::args().collect();
            let (Some(dir), Some(exe)) = (args.get(2), args.get(3)) else {
                eprintln!("usage: control-panel --vicinae-scripts DIR EXE");
                std::process::exit(2);
            };
            match vicinae_scripts(std::path::Path::new(dir), exe) {
                Ok(n) => return println!("{n} launcher entries in {dir}"),
                Err(e) => {
                    eprintln!("control-panel: cannot write the launcher entries: {e}");
                    std::process::exit(1);
                }
            }
        }
        // From i3 at login: open unless "Open at login" is off.
        Some("--login") if setting("no-login") => return,
        Some("--login") => {}
        Some("--help" | "-h") => {
            println!("control-panel [--json | --bar | --open | --toggle | --make-way | --login | ctl COMMAND | mcp | --vicinae-scripts DIR EXE]");
            return;
        }
        Some(other) => {
            eprintln!("control-panel: unknown argument {other}; try --help");
            std::process::exit(2);
        }
        None => {}
    }
    // One panel: a second start shows the one already open.
    if panel_window_exists() {
        return open();
    }
    let login = arg.is_some();
    let drawer = !fullscreen_mode();
    Application::new().with_assets(Assets).run(move |cx: &mut App| {
        // A drawer opens in its strip, as a notification-type window so i3
        // floats it from the start rather than tiling it for a moment.
        let bounds = if drawer {
            let (x, y, w, h) = drawer_rect();
            Bounds::new(point(px(x as f32), px(y as f32)), size(px(w as f32), px(h as f32)))
        } else {
            Bounds::centered(None, size(px(420.), px(720.)), cx)
        };
        let window = cx
            .open_window(
                WindowOptions {
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    titlebar: Some(TitlebarOptions {
                        title: Some("Control Panel".into()),
                        ..Default::default()
                    }),
                    kind: if drawer { WindowKind::PopUp } else { WindowKind::Normal },
                    // Transparent in both modes, as the mode can change while
                    // it runs: full screen paints it opaque, the drawer glass.
                    window_background: WindowBackgroundAppearance::Transparent,
                    app_id: Some("control-panel".into()),
                    ..Default::default()
                },
                |window, cx| {
                    let panel = cx.new(|cx| {
                        // Hidden is the scratchpad (hide_drawer, from any
                        // process); back from there, it slides in again.
                        cx.observe_window_activation(window, |this: &mut Panel, window, cx| {
                            if window.is_window_active() {
                                if this.hidden {
                                    this.hidden = false;
                                    this.shown += 1;
                                    cx.notify();
                                }
                            } else if !fullscreen_mode() {
                                cx.spawn(async move |this, cx| {
                                    let hidden = cx.background_executor().spawn(async { in_scratchpad() }).await;
                                    this.update(cx, |this, _| this.hidden = hidden).ok();
                                })
                                .detach();
                            }
                        })
                        .detach();
                        Panel::new(cx)
                    });
                    // Focused from the start, so the scroll keys work at once.
                    window.focus(&panel.read(cx).focus.clone());
                    panel
                },
            )
            .unwrap();
        // In drawer mode closing (i3's kill) only hides, as the agent
        // drawer does; in full screen mode it quits.
        window
            .update(cx, |_, window, cx| {
                window.on_window_should_close(cx, |_, _| {
                    if fullscreen_mode() {
                        return true;
                    }
                    hide_drawer();
                    false
                });
            })
            .ok();
        cx.on_window_closed(|cx| cx.quit()).detach();
        // Once i3 has mapped the window: onto its workspace full screen, or
        // into its strip as a drawer — hidden at login, ready for $mod+s.
        std::thread::spawn(move || {
            for _ in 0..50 {
                if panel_window_exists() {
                    break;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            if !drawer {
                move_to_workspace();
                set_fullscreen(true);
            } else if login {
                i3(r#"[class="^control-panel$"] sticky enable, border pixel 0, move scratchpad"#);
            } else {
                show_drawer();
            }
        });
        cx.activate(true);
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn api(name: &str) -> &'static Api {
        API.iter().find(|a| a.name == name).unwrap()
    }

    fn words(s: &str) -> Vec<String> {
        s.split_whitespace().map(String::from).collect()
    }

    #[test]
    fn api_parses_the_same_from_cli_and_mcp() {
        let rebuild = api("rebuild");
        assert_eq!(rebuild.parse_cli(&words("")).unwrap(), ["switch", "0", "0"]);
        assert_eq!(rebuild.parse_cli(&words("--clean test")).unwrap(), ["test", "0", "1"]);
        assert_eq!(rebuild.parse_json(&serde_json::json!({"apply": "boot", "update": true})).unwrap(), ["boot", "1", "0"]);
        assert!(rebuild.parse_cli(&words("--force")).is_err());
        assert!(rebuild.parse_cli(&words("now")).is_err());

        let volume = api("volume");
        assert_eq!(volume.parse_cli(&words("speaker 40")).unwrap(), ["speaker", "40"]);
        assert_eq!(volume.parse_json(&serde_json::json!({"device": "laptop", "percent": 70})).unwrap(), ["laptop", "70"]);
        assert!(volume.parse_cli(&words("speaker 101")).is_err());
        assert!(volume.parse_cli(&words("tv 10")).is_err());
        assert!(volume.parse_cli(&words("speaker")).is_err());
        assert!(volume.parse_cli(&words("speaker 10 extra")).is_err());
        assert!(volume.parse_json(&serde_json::json!({"device": "speaker"})).is_err());
    }

    #[test]
    fn launcher_entries_cover_every_choice_and_ask_for_the_rest() {
        let words = |name| launcher_entries(api(name)).into_iter().map(|(w, a)| (w.join(" "), a.len())).collect::<Vec<_>>();
        assert_eq!(words("mute"), [("sound on".into(), 0), ("sound off".into(), 0), ("mic on".into(), 0), ("mic off".into(), 0)]);
        assert_eq!(words("volume"), [("headphones".into(), 1), ("speaker".into(), 1), ("laptop".into(), 1)]);
        assert_eq!(words("rebuild"), [("switch".into(), 0), ("test".into(), 0), ("boot".into(), 0)]);

        let dir = std::env::temp_dir().join(format!("control-panel-vicinae-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("control-panel-old.sh"), "").unwrap();
        std::fs::write(dir.join("someone-else.sh"), "").unwrap();
        let n = vicinae_scripts(&dir, "/x/control panel").unwrap();
        assert!(!dir.join("control-panel-old.sh").exists());
        assert!(dir.join("someone-else.sh").exists());
        assert_eq!(std::fs::read_dir(&dir).unwrap().count(), n + 1);
        let volume = std::fs::read_to_string(dir.join("control-panel-volume-speaker.sh")).unwrap();
        assert!(volume.contains("# @vicinae.title Volume: speaker\n"));
        assert!(volume.contains("# @vicinae.argument1 {") && volume.contains(r#""placeholder":"percent (0-100)""#));
        assert!(volume.ends_with("exec '/x/control panel' ctl volume speaker \"$1\"\n"));
        assert!(std::fs::read_to_string(dir.join("control-panel-rollback.sh")).unwrap().contains("needsConfirmation true"));
        assert!(!dir.join("control-panel-state.sh").exists());
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn every_api_row_has_a_unique_name_and_a_tool() {
        let mut names: Vec<_> = API.iter().map(|a| a.name).collect();
        names.sort();
        names.dedup();
        assert_eq!(names.len(), API.len());
        let vol = api("volume").tool();
        assert_eq!(vol["inputSchema"]["required"], serde_json::json!(["device", "percent"]));
        assert_eq!(vol["inputSchema"]["properties"]["percent"]["maximum"], 100);
        assert!(ctl_help().contains("volume headphones|speaker|laptop 0-100"));
    }

    #[test]
    fn parses_status() {
        let s = Status::parse(
            "headphones on\nheadphones_mac BC:87:FA:BC:1A:4B\nheadphones_alias Blue Matrix\n\
             headphones_name Blue Matrix\nheadphones_vendor Bose\nheadphones_battery 10\n\
             speaker off\nspeaker_alias JBL 1\nspeaker_name JBL Go 4\n\
             output headphones\nmeeting on\nmic on\nmic_name the laptop mic\nlaptop_mic on\n",
        );
        assert_eq!((s.mic_muted, s.mic_name.as_str(), s.laptop_mic), (Some(false), "the laptop mic", Some(true)));
        assert_eq!(Status::parse("laptop_mic none\n").laptop_mic, None);
        assert!(s.headphones.on && !s.speaker.on && s.meeting);
        assert_eq!(s.output, "headphones");
        assert_eq!(s.headphones.battery, Some(10));
        assert_eq!(s.headphones.product("headphones"), "Bose headphones");
        assert_eq!(s.speaker.product("speaker"), "JBL Go 4");
        assert_eq!(s.speaker.battery, None);
        assert_eq!(s.external, None);
        let m = Status::parse("output_name Blue Matrix\nmuted yes\nmic muted\n");
        assert_eq!(m.output_name, "Blue Matrix");
        assert!(m.muted);
        assert_eq!(m.mic_muted, Some(true));
        assert_eq!(Status::parse("mic none\n").mic_muted, None);
        let v = Status::parse("external none\nscreen on\n");
        assert_eq!(v.external.as_deref(), Some(""));
        assert!(!v.screen_off);
        let v = Status::parse("external DP-2\nscreen off\n");
        assert_eq!(v.external.as_deref(), Some("DP-2"));
        assert!(v.screen_off);
        let sys = Status::parse("generation 104\nprevious 103\neasyboot on\n");
        assert_eq!(sys.generation.as_deref(), Some("104"));
        assert_eq!(sys.previous, "103");
        assert_eq!(sys.easy_boot, Some(true));
        assert_eq!(Status::parse("previous none\n").previous, "");
        assert_eq!(Status::parse("wallpaper wallpaper-6.png\n").wallpaper, "wallpaper-6.png");
        assert_eq!(shell_quote("a'b"), r"'a'\''b'");
        assert_eq!(js("a\"b\\c\nd"), r#""a\"b\\c\nd""#);
        assert_eq!(jopt(Some(3)), "3");
        assert_eq!(jopt(None::<u8>), "null");
        assert_eq!(uptime_text(30), "less than a minute");
        assert_eq!(uptime_text(8 * 60), "8 minutes");
        assert_eq!(uptime_text(3 * 3600 + 12 * 60), "3 hours, 12 minutes");
        assert_eq!(uptime_text(6 * 86_400 + 4 * 3600 + 5 * 60), "6 days, 4 hours");
        assert_eq!(uptime_text(86_400 + 60), "1 day, 1 minute");
        assert_eq!(Status::parse("uptime 90\nbooted Thu 3 Dec 09:23\n").uptime, Some(90));
        assert_eq!(Status::parse("disk_root 304118902784 472093364224\n").disk_root, Some((304118902784, 472093364224)));
        let b = Status::parse("battery_health 99\nbattery_cycles 14\n");
        assert_eq!((b.battery_health, b.battery_cycles), (Some(99), Some(14)));
        let both = |out: &str| {
            let mut s = Status::default();
            s.headphones.on = true;
            s.speaker.on = true;
            s.output = out.into();
            s
        };
        assert!(one_output(&both("speaker")).unwrap().0.contains("_AUDIO_SPEAKER"));
        assert!(one_output(&both("laptop")).unwrap().0.contains("_AUDIO_HEADPHONES"));
        let mut hp = Status::default();
        hp.headphones.on = true;
        hp.output = "laptop".into();
        assert!(one_output(&hp).unwrap().0.contains("_AUDIO_HEADPHONES"));
        hp.output = "headphones".into();
        assert!(one_output(&hp).is_none());
        assert!(one_output(&Status::default()).is_none());
        let w = Status::parse("window 42\tGoogle-chrome\tYouTube\nsticky 42\n");
        assert_eq!(w.windows, vec![(42, "Google-chrome".to_string(), "YouTube".to_string())]);
        assert_eq!(w.sticky, Some(42));
        assert_eq!(window_label("Google-chrome", "YouTube"), "Chrome — YouTube");
        assert_eq!(window_label("Herdr", "Herdr"), "Herdr");
        assert_eq!(Status::parse(""), Status::default());
    }
}
