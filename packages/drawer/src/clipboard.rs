//! Pasting files: copied files (a file manager's copy) and images (a
//! screenshot) become attachments. Text is left to Neovim, which pastes it
//! itself through xclip ('clipboard' is unnamedplus in nvim.lua).

use std::{
    path::PathBuf,
    process::Command,
    time::{SystemTime, UNIX_EPOCH},
};

/// The clipboard's files, an image saved under `dir` first, or nothing
/// when it holds only text.
pub fn files(dir: &std::path::Path) -> Vec<PathBuf> {
    let targets = xclip(&["-t", "TARGETS"]).map(|t| String::from_utf8_lossy(&t).into_owned()).unwrap_or_default();
    let targets: Vec<&str> = targets.lines().collect();
    if targets.contains(&"text/uri-list") {
        let list = xclip(&["-t", "text/uri-list"]).unwrap_or_default();
        return uri_list(&String::from_utf8_lossy(&list));
    }
    let Some(image) = targets.iter().find(|t| t.starts_with("image/")) else { return Vec::new() };
    let Some(bytes) = xclip(&["-t", image]) else { return Vec::new() };
    let ext = image.trim_start_matches("image/").split(['+', ';']).next().unwrap_or("png");
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis());
    let path = dir.join("pasted").join(format!("{stamp}.{ext}"));
    let saved = std::fs::create_dir_all(path.parent().expect("has a parent")).and_then(|_| std::fs::write(&path, bytes));
    match saved {
        Ok(()) => vec![path],
        Err(e) => {
            eprintln!("drawer: cannot save the pasted image: {e}");
            Vec::new()
        }
    }
}

fn xclip(args: &[&str]) -> Option<Vec<u8>> {
    let out = Command::new("xclip").args(["-selection", "clipboard", "-o"]).args(args).output().ok()?;
    out.status.success().then_some(out.stdout)
}

/// The local files in a text/uri-list.
fn uri_list(list: &str) -> Vec<PathBuf> {
    list.lines()
        .filter(|l| !l.starts_with('#'))
        .filter_map(|l| l.trim().strip_prefix("file://"))
        // file://host/path: the path starts at the first slash.
        .filter_map(|l| l.find('/').map(|at| &l[at..]))
        .map(|l| PathBuf::from(percent_decode(l)))
        .collect()
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let hex = bytes.get(i + 1..i + 3).and_then(|h| u8::from_str_radix(std::str::from_utf8(h).ok()?, 16).ok());
        match (bytes[i], hex) {
            (b'%', Some(byte)) => {
                out.push(byte);
                i += 3;
            }
            (byte, _) => {
                out.push(byte);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uri_lists_become_paths() {
        let list = "# copied\r\nfile:///home/a/My%20Song.mp3\r\nfile://host/tmp/x.png\r\nhttps://example.com\r\n";
        assert_eq!(uri_list(list), vec![PathBuf::from("/home/a/My Song.mp3"), PathBuf::from("/tmp/x.png")]);
    }
}
