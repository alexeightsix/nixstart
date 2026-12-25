// macOS: one image per screen, set through AppKit. launchd runs this every
// minute, and it only acts when something changed, so a screen that comes back,
// another Space, waking up and a returning network are all caught within one.
//
// Environment, besides main.rs's input, location, colours and font:
//   WALLPAPER_DIR   where the images go (~/Library/Application Support/weather-wallpaper)

use crate::{Rect, Result, encode, env_or, get_weather, load_font, open_image, render};
use image::{DynamicImage, Rgb, imageops::FilterType};
use serde::Deserialize;
use std::{
    collections::hash_map::DefaultHasher,
    fs,
    hash::{Hash, Hasher},
    path::{Path, PathBuf},
    process::Command,
    time::{Duration, SystemTime},
};

/// How long a temperature is used before asking again.
const FRESH: Duration = Duration::from_secs(15 * 60);
/// How long it stays up when asking fails. After that, no temperature.
const STALE: Duration = Duration::from_secs(2 * 60 * 60);
/// How long an image that isn't showing is kept.
const KEEP: Duration = Duration::from_secs(7 * 24 * 60 * 60);

const LIST: &str = r#"
ObjC.import("AppKit");
JSON.stringify($.NSScreen.screens.js.map((s) => {
  const f = s.frame, v = s.visibleFrame;
  const url = $.NSWorkspace.sharedWorkspace.desktopImageURLForScreen(s);
  return {
    id: s.deviceDescription.objectForKey("NSScreenNumber").js,
    width: f.size.width, height: f.size.height, scale: s.backingScaleFactor,
    menu_bar: f.origin.y + f.size.height - v.origin.y - v.size.height,
    shown: url.isNil() ? "" : ObjC.unwrap(url.path) || "",
  };
}));"#;

const SET: &str = r#"
ObjC.import("AppKit");
function run([id, path]) {
  const screen = $.NSScreen.screens.js.find(
    (s) => s.deviceDescription.objectForKey("NSScreenNumber").js == id);
  if (!screen) return; // unplugged meanwhile
  if (!$.NSWorkspace.sharedWorkspace.setDesktopImageURLForScreenOptionsError(
    $.NSURL.fileURLWithPath(path), screen, $(), null)) throw new Error("macOS refused " + path);
}"#;

#[derive(Deserialize)]
struct Screen {
    id: u32,
    // In points; `scale` pixels each.
    width: f32,
    height: f32,
    scale: f32,
    menu_bar: f32,
    shown: String,
}

fn osascript(script: &str, args: &[&str]) -> Result<String> {
    let out = Command::new("/usr/bin/osascript")
        .args(["-l", "JavaScript", "-e", script])
        .args(args)
        .output()
        .map_err(|e| format!("cannot run osascript: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

fn age(path: &Path) -> Option<Duration> {
    // None for a missing file, and for one from the future (the clock moved).
    SystemTime::now().duration_since(fs::metadata(path).ok()?.modified().ok()?).ok()
}

/// Written beside and renamed, so nobody sees half a file.
fn write(path: &Path, data: &[u8]) -> Result<()> {
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, data)
        .and_then(|()| fs::rename(&tmp, path))
        .map_err(|e| format!("cannot write {}: {e}", path.display()))
}

/// The temperature, from the last run while it is fresh. Empty when it can't be
/// had and the last one is too old to be true.
fn temperature(dir: &Path, location: &str) -> String {
    let file = dir.join("temperature");
    let last = fs::read_to_string(&file)
        .ok()
        .and_then(|s| s.split_once('\n').filter(|(l, _)| *l == location).map(|(_, t)| t.to_string()))
        .zip(age(&file));
    if let Some((text, _)) = last.as_ref().filter(|(_, a)| *a < FRESH) {
        return text.clone();
    }
    match get_weather(location) {
        Ok(text) => {
            if let Err(e) = write(&file, format!("{location}\n{text}").as_bytes()) {
                eprintln!("weather-wallpaper: {e}");
            }
            text
        }
        Err(e) => {
            eprintln!("weather-wallpaper: {e}");
            last.filter(|(_, a)| *a < STALE).map(|(t, _)| t).unwrap_or_default()
        }
    }
}

/// Images that are neither showing nor used lately.
fn prune(dir: &Path, keep: &[PathBuf]) {
    for file in fs::read_dir(dir).into_iter().flatten().flatten().map(|e| e.path()) {
        if file.extension().is_some_and(|e| e == "jpg")
            && !keep.contains(&file)
            && age(&file).is_some_and(|a| a > KEEP)
        {
            let _ = fs::remove_file(file);
        }
    }
}

pub fn run(input: &str, home: &str, location: &str, fg: Rgb<u8>, shadow: Rgb<u8>) -> Result<()> {
    let dir = PathBuf::from(env_or(
        "WALLPAPER_DIR",
        &format!("{home}/Library/Application Support/weather-wallpaper"),
    ));
    fs::create_dir_all(&dir).map_err(|e| format!("cannot create {}: {e}", dir.display()))?;

    // None while every screen is asleep or unplugged.
    let screens: Vec<Screen> = serde_json::from_str(&osascript(LIST, &[])?)
        .map_err(|e| format!("cannot read the screens: {e}"))?;
    if screens.is_empty() {
        return Ok(());
    }
    let text = temperature(&dir, location);

    let (mut base, mut font) = (None, None);
    let (mut used, mut errors) = (Vec::new(), Vec::new());
    for s in &screens {
        let px = |points: f32| (points * s.scale).round() as u32;
        let (w, h, top) = (px(s.width), px(s.height), px(s.menu_bar));

        // Named after what is in it: macOS keeps showing its own copy of a file
        // that changed under the same name.
        let mut hash = DefaultHasher::new();
        (input, &text, w, h, top, s.scale.to_bits(), fg.0, shadow.0).hash(&mut hash);
        (env!("CARGO_PKG_VERSION"), std::env::var("WALLPAPER_FONT").ok()).hash(&mut hash);
        let file = dir.join(format!("{:016x}.jpg", hash.finish()));

        let drawn = file.exists();
        if drawn {
            let _ = fs::File::options().append(true).open(&file).and_then(|f| f.set_modified(SystemTime::now()));
        } else {
            if base.is_none() {
                base = Some(open_image(input)?);
                font = Some(load_font()?);
            }
            let (Some(base), Some(font)) = (&base, &font) else { continue };
            let mut img = DynamicImage::from(base.clone()).resize_to_fill(w, h, FilterType::CatmullRom).into_rgb8();
            // Under the menu bar, which covers the top of the wallpaper.
            let area = Rect { x0: 0, y0: top as i32, x1: w as i32, y1: h as i32 };
            render(&mut img, font, &text, &[area], s.scale, fg, shadow);
            write(&file, &encode(&img)?)?;
        }

        if !drawn || Path::new(&s.shown) != file {
            match osascript(SET, &[&s.id.to_string(), &file.to_string_lossy()]) {
                Ok(_) => eprintln!("Screen {}: {w}x{h} {text}", s.id),
                Err(e) => errors.push(e),
            }
        }
        used.push(file);
    }
    prune(&dir, &used);
    if errors.is_empty() { Ok(()) } else { Err(errors.join("; ")) }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("weather-wallpaper-{name}-{}", std::process::id()));
        fs::create_dir_all(&d).unwrap();
        d
    }
    fn set_age(file: &Path, by: Duration) {
        fs::File::options().append(true).open(file).unwrap().set_modified(SystemTime::now() - by).unwrap();
    }

    #[test]
    fn fresh_temperature_is_reused() {
        let d = dir("fresh");
        write(&d.join("temperature"), "Montreal\n-3°C".as_bytes()).unwrap();
        assert_eq!(temperature(&d, "Montreal"), "-3°C");
    }

    #[test]
    fn only_old_unused_images_go() {
        let d = dir("prune");
        let [shown, old, new] = ["shown.jpg", "old.jpg", "new.jpg"].map(|n| d.join(n));
        for f in [&shown, &old, &new] {
            write(f, b"x").unwrap();
        }
        set_age(&shown, KEEP * 2);
        set_age(&old, KEEP * 2);
        prune(&d, &[shown.clone()]);
        assert!(shown.exists() && new.exists() && !old.exists());
    }
}
