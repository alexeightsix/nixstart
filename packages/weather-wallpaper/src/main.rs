// The weather wallpaper: the base image with the current temperature drawn in
// the top-right corner of each screen, then set with feh. On macOS mac.rs lays
// it out and sets it instead.
//
// Environment:
//   WALLPAPER_INPUT         base image, .jpg or .png (required)
//   WALLPAPER_OUTPUT        Linux: where the result goes (~/.cache/wallpaper-dynamic.jpg)
//   WALLPAPER_LOCATION      place name for Open-Meteo's geocoder (Montreal)
//   WALLPAPER_MONITORS      Linux: X geometries, "1920x1080+0+0,1680x1050+120+1080";
//                           text once per screen and feh --no-xinerama
//   WALLPAPER_TEXT_COLOR    #RRGGBB, #RGB, white or black (white)
//   WALLPAPER_SHADOW_COLOR  same (black)
//   WALLPAPER_FONT          a .ttf; defaults to the one baked in at build time

use ab_glyph::{Font, FontVec, PxScale, ScaleFont, point};
use image::{Rgb, RgbImage};
use serde::Deserialize;
use std::{env, fs, time::Duration};
#[cfg(not(target_os = "macos"))]
use std::{path::PathBuf, process::Command};

#[cfg(target_os = "macos")]
mod mac;

type Result<T> = std::result::Result<T, String>;

const FONT_SIZE: f32 = 48.0;
const PADDING: i32 = 30;

fn env_or(key: &str, fallback: &str) -> String {
    env::var(key).ok().filter(|v| !v.is_empty()).unwrap_or_else(|| fallback.into())
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Rect {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
}

/// WALLPAPER_MONITORS as rectangles clipped to the image. Empty means one
/// rectangle covering the whole image.
#[cfg_attr(target_os = "macos", allow(dead_code))]
fn parse_monitors(spec: &str, w: i32, h: i32) -> Result<Vec<Rect>> {
    let whole = Rect { x0: 0, y0: 0, x1: w, y1: h };
    if spec.trim().is_empty() {
        return Ok(vec![whole]);
    }
    let mut rects = Vec::new();
    for field in spec.split(',').map(str::trim).filter(|f| !f.is_empty()) {
        let bad = || format!("cannot parse monitor geometry {field:?}");
        let (size, offset) = field.split_once('+').ok_or_else(bad)?;
        let (mw, mh) = size.split_once('x').ok_or_else(bad)?;
        let (mx, my) = offset.split_once('+').ok_or_else(bad)?;
        let n = |s: &str| s.parse::<i32>().map_err(|_| bad());
        let (mw, mh, mx, my) = (n(mw)?, n(mh)?, n(mx)?, n(my)?);
        // Clipped: text past the image edge would silently not be drawn.
        let r = Rect {
            x0: mx.max(0),
            y0: my.max(0),
            x1: (mx + mw).min(w),
            y1: (my + mh).min(h),
        };
        if r.x0 >= r.x1 || r.y0 >= r.y1 {
            return Err(format!("monitor {field:?} lies outside the {w}x{h} image"));
        }
        rects.push(r);
    }
    if rects.is_empty() {
        return Err("WALLPAPER_MONITORS is set but names no geometries".into());
    }
    Ok(rects)
}

fn parse_color(spec: &str) -> Result<Rgb<u8>> {
    let s = spec.trim();
    match s.to_ascii_lowercase().as_str() {
        "white" => return Ok(Rgb([255, 255, 255])),
        "black" => return Ok(Rgb([0, 0, 0])),
        _ => {}
    }
    let hex = s.strip_prefix('#').unwrap_or(s);
    let hex: String = match hex.len() {
        3 => hex.chars().flat_map(|c| [c, c]).collect(),
        6 => hex.into(),
        _ => return Err(format!("cannot parse colour {spec:?}: want #RRGGBB, #RGB, white or black")),
    };
    let v = u32::from_str_radix(&hex, 16).map_err(|e| format!("cannot parse colour {spec:?}: {e}"))?;
    Ok(Rgb([(v >> 16) as u8, (v >> 8) as u8, v as u8]))
}

#[derive(Deserialize)]
struct Geo {
    #[serde(default)]
    results: Vec<Place>,
}
#[derive(Deserialize)]
struct Place {
    latitude: f64,
    longitude: f64,
}
#[derive(Deserialize)]
struct Forecast {
    current: Current,
    current_units: Units,
}
#[derive(Deserialize)]
struct Current {
    temperature_2m: f64,
}
#[derive(Deserialize)]
struct Units {
    temperature_2m: String,
}

/// "-3°C". ureq turns any non-2xx into an error, and the fields are required,
/// so an Open-Meteo error body can't decode to a plausible-looking "0".
fn get_weather(location: &str) -> Result<String> {
    let agent: ureq::Agent = ureq::Agent::config_builder()
        .timeout_global(Some(Duration::from_secs(30)))
        .build()
        .into();

    let geo: Geo = agent
        .get("https://geocoding-api.open-meteo.com/v1/search")
        .query("name", location)
        .query("count", "1")
        .call()
        .and_then(|mut r| r.body_mut().read_json())
        .map_err(|e| format!("geocoding request failed: {e}"))?;
    let place = geo.results.first().ok_or_else(|| format!("location not found: {location}"))?;

    let url = format!(
        "https://api.open-meteo.com/v1/forecast?latitude={:.4}&longitude={:.4}&current=temperature_2m",
        place.latitude, place.longitude
    );
    let f: Forecast = agent
        .get(&url)
        .call()
        .and_then(|mut r| r.body_mut().read_json())
        .map_err(|e| format!("weather request failed: {e}"))?;
    if f.current_units.temperature_2m.is_empty() {
        return Err("forecast carried no temperature unit".into());
    }
    Ok(format_temp(f.current.temperature_2m, &f.current_units.temperature_2m))
}

/// Rounded, and never "-0": adding 0.0 turns -0.0 into 0.0.
fn format_temp(t: f64, unit: &str) -> String {
    format!("{}{unit}", t.round() + 0.0)
}

fn load_font() -> Result<FontVec> {
    let path = env::var("WALLPAPER_FONT")
        .ok()
        .or(option_env!("WALLPAPER_FONT").map(String::from))
        .ok_or("no font: set WALLPAPER_FONT")?;
    let data = fs::read(&path).map_err(|e| format!("cannot read font {path}: {e}"))?;
    FontVec::try_from_vec(data).map_err(|e| format!("cannot parse font {path}: {e}"))
}

/// Draws `text` with its baseline starting at (x, y), alpha-blended.
fn draw_text(img: &mut RgbImage, font: &FontVec, scale: PxScale, text: &str, x: f32, y: f32, color: Rgb<u8>) {
    let sf = font.as_scaled(scale);
    let mut caret = x;
    let mut prev = None;
    for ch in text.chars() {
        let id = sf.glyph_id(ch);
        if let Some(p) = prev {
            caret += sf.kern(p, id);
        }
        let glyph = id.with_scale_and_position(scale, point(caret, y));
        caret += sf.h_advance(id);
        prev = Some(id);
        let Some(outline) = font.outline_glyph(glyph) else { continue };
        let b = outline.px_bounds();
        outline.draw(|gx, gy, cov| {
            let (px, py) = (b.min.x as i32 + gx as i32, b.min.y as i32 + gy as i32);
            if px < 0 || py < 0 || px >= img.width() as i32 || py >= img.height() as i32 {
                return;
            }
            let dst = img.get_pixel_mut(px as u32, py as u32);
            for i in 0..3 {
                dst[i] = (dst[i] as f32 * (1.0 - cov) + color[i] as f32 * cov).round() as u8;
            }
        });
    }
}

fn text_width(font: &FontVec, scale: PxScale, text: &str) -> i32 {
    let sf = font.as_scaled(scale);
    let ids: Vec<_> = text.chars().map(|c| sf.glyph_id(c)).collect();
    let w: f32 = ids.iter().map(|&id| sf.h_advance(id)).sum::<f32>()
        + ids.windows(2).map(|p| sf.kern(p[0], p[1])).sum::<f32>();
    w.ceil() as i32
}

/// The temperature in the top-right corner of each monitor, shadow first.
/// `zoom` is 2 on a Retina screen.
fn render(
    img: &mut RgbImage,
    font: &FontVec,
    text: &str,
    monitors: &[Rect],
    zoom: f32,
    fg: Rgb<u8>,
    shadow: Rgb<u8>,
) {
    let (size, padding) = (FONT_SIZE * zoom, (PADDING as f32 * zoom) as i32);
    // FONT_SIZE is in pixels per em, as freetype at 72 DPI took it; ab_glyph's
    // PxScale is ascent-to-descent, so convert.
    let scale = PxScale::from(size * font.height_unscaled() / font.units_per_em().unwrap_or(1.0));
    let width = text_width(font, scale, text);
    for m in monitors {
        let x = (m.x1 - width - padding) as f32;
        let y = (m.y0 + padding) as f32 + size;
        draw_text(img, font, scale, text, x + 2.0 * zoom, y + 2.0 * zoom, shadow);
        draw_text(img, font, scale, text, x, y, fg);
    }
}

/// Guessed from content, not extension: the wrapper's canvas is always .jpg but
/// wallpapers/ also holds .png.
fn open_image(input: &str) -> Result<RgbImage> {
    Ok(image::ImageReader::open(input)
        .and_then(|r| r.with_guessed_format())
        .map_err(|e| format!("cannot open {input}: {e}"))?
        .decode()
        .map_err(|e| format!("cannot decode {input}: {e}"))?
        .into_rgb8())
}

fn encode(img: &RgbImage) -> Result<Vec<u8>> {
    let mut jpeg = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 95)
        .encode_image(img)
        .map_err(|e| format!("cannot encode the image: {e}"))?;
    Ok(jpeg)
}

fn run() -> Result<()> {
    let input = env::var("WALLPAPER_INPUT")
        .ok()
        .filter(|v| !v.is_empty())
        .ok_or("WALLPAPER_INPUT is required (path to the base image)")?;
    let home = env::var("HOME").map_err(|_| "cannot determine home directory")?;
    let location = env_or("WALLPAPER_LOCATION", "Montreal");
    let fg = parse_color(&env_or("WALLPAPER_TEXT_COLOR", "white"))?;
    let shadow = parse_color(&env_or("WALLPAPER_SHADOW_COLOR", "black"))?;

    #[cfg(target_os = "macos")]
    return mac::run(&input, &home, &location, fg, shadow);
    #[cfg(not(target_os = "macos"))]
    set_with_feh(&input, &home, &location, fg, shadow)
}

#[cfg(not(target_os = "macos"))]
fn set_with_feh(input: &str, home: &str, location: &str, fg: Rgb<u8>, shadow: Rgb<u8>) -> Result<()> {
    let output = PathBuf::from(env_or("WALLPAPER_OUTPUT", &format!("{home}/.cache/wallpaper-dynamic.jpg")));
    let monitors_spec = env::var("WALLPAPER_MONITORS").unwrap_or_default();
    // Before the network, so a bad setup fails without spending a request.
    let font = load_font()?;

    eprintln!("Getting weather for {location}...");
    let weather = get_weather(location)?;
    eprintln!("Weather: {weather}");

    let mut img = open_image(input)?;
    let monitors = parse_monitors(&monitors_spec, img.width() as i32, img.height() as i32)?;
    render(&mut img, &font, &weather, &monitors, 1.0, fg, shadow);

    if let Some(dir) = output.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("cannot create {}: {e}", dir.display()))?;
    }
    fs::write(&output, encode(&img)?).map_err(|e| format!("cannot write {}: {e}", output.display()))?;
    eprintln!("Saved {}", output.display());

    // The wrapper lays the image out for the whole root window when it knows the
    // monitors, so feh must not re-crop it per screen.
    let mut feh = Command::new("feh");
    if !monitors_spec.trim().is_empty() {
        feh.arg("--no-xinerama");
    }
    let status = feh.arg("--bg-fill").arg(&output).status().map_err(|e| format!("cannot run feh: {e}"))?;
    if !status.success() {
        return Err(format!("feh failed: {status}"));
    }
    Ok(())
}

fn main() {
    if let Err(e) = run() {
        eprintln!("weather-wallpaper: {e}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn monitors() {
        assert_eq!(parse_monitors("", 100, 50).unwrap(), vec![Rect { x0: 0, y0: 0, x1: 100, y1: 50 }]);
        assert_eq!(
            parse_monitors("1920x1080+0+0, 1680x1050+120+1080", 1920, 2130).unwrap(),
            vec![
                Rect { x0: 0, y0: 0, x1: 1920, y1: 1080 },
                Rect { x0: 120, y0: 1080, x1: 1800, y1: 2130 },
            ]
        );
        // Clipped to the image, and wholly outside is an error.
        assert_eq!(parse_monitors("200x200+50+0", 100, 100).unwrap()[0].x1, 100);
        assert!(parse_monitors("10x10+500+500", 100, 100).is_err());
        assert!(parse_monitors("garbage", 100, 100).is_err());
        assert!(parse_monitors(" , ", 100, 100).is_err());
    }

    #[test]
    fn temps() {
        assert_eq!(format_temp(-0.3, "°C"), "0°C");
        assert_eq!(format_temp(-2.6, "°C"), "-3°C");
        assert_eq!(format_temp(21.4, "°F"), "21°F");
    }

    #[test]
    fn colors() {
        assert_eq!(parse_color("White").unwrap(), Rgb([255, 255, 255]));
        assert_eq!(parse_color("black").unwrap(), Rgb([0, 0, 0]));
        assert_eq!(parse_color("#f0a").unwrap(), Rgb([0xff, 0x00, 0xaa]));
        assert_eq!(parse_color("12abEF").unwrap(), Rgb([0x12, 0xab, 0xef]));
        assert!(parse_color("#12345").is_err());
        assert!(parse_color("#gggggg").is_err());
    }

    #[test]
    fn draws_in_each_monitors_top_right() {
        let font = load_font().expect("set WALLPAPER_FONT to run this test");
        let mut img = RgbImage::new(400, 400);
        let mons = parse_monitors("400x200+0+0,200x200+0+200", 400, 400).unwrap();
        render(&mut img, &font, "-3°C", &mons, 1.0, Rgb([255, 255, 255]), Rgb([255, 0, 0]));
        let lit = |x0: u32, y0: u32, x1: u32, y1: u32| {
            (x0..x1).flat_map(|x| (y0..y1).map(move |y| (x, y))).any(|(x, y)| img.get_pixel(x, y)[1] > 0)
        };
        assert!(lit(200, 0, 400, 100), "text in the first monitor's corner");
        assert!(lit(0, 200, 200, 300), "text in the second monitor's corner");
        assert!(!lit(0, 0, 150, 200), "nothing in the first monitor's left side");
        assert!(!lit(200, 200, 400, 400), "nothing outside the second monitor");
    }
}
