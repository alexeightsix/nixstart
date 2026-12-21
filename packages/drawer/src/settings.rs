//! The settings file ("make sure all settings can be set in a JSON file...
//! and committed to my nix cfg"): `~/.config/drawer/settings.json`, written
//! by home-manager (home/desktop/apps/drawer.nix). Read at every start and
//! reload; what it sets wins over what the drawer saved, so the Nix config
//! is the source of truth. Changes made in the UI last until the next start.

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::drawer::{BannerPosition, FinderSettings, TabSide};

/// Every setting is optional: one left out keeps the saved value.
#[derive(Debug, Default, Deserialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Settings {
    /// A JSON Schema reference for editors; ignored.
    #[serde(rename = "$schema")]
    pub schema: Option<String>,
    /// The drawer's width, in percent of the workspace: 25 to 100.
    pub width: Option<f32>,
    /// The text size in px: 12 to 24.
    pub text_size: Option<f32>,
    /// The background's opacity in percent, 25 to 95, while `transparent`.
    pub opacity: Option<f32>,
    /// Off, the background is opaque.
    pub transparent: Option<bool>,
    /// The edge the tab bar is on: `top`, `right`, `bottom` or `left`.
    pub tab_side: Option<TabSide>,
    /// Where notification banners show: `top` (the middle, the default), `top_left`,
    /// `top_right`, `bottom`, `bottom_left` or `bottom_right`.
    pub banner_position: Option<BannerPosition>,
    /// A side tab bar shows only each tab's mark.
    pub tabs_collapsed: Option<bool>,
    /// Diffs show side by side, old on the left and new on the right, not unified.
    pub diff_split: Option<bool>,
    /// The todos page is a board (To do, In progress, Done), not a list by chat.
    pub todos_board: Option<bool>,
    /// The todo sidebar is on the left of the conversation.
    pub todo_left: Option<bool>,
    /// The todo sidebar is folded to its progress strip.
    pub todo_collapsed: Option<bool>,
    /// The todo sidebar's width in px: 180 to 480.
    pub todo_width: Option<f32>,
    /// The skills loaded into each new chat's base prompt, by name.
    pub skills: Option<Vec<String>>,
    /// The models left out of the model menu, by value (`opus`, `gpt-6.2-sol`).
    pub hidden_models: Option<Vec<String>>,
    /// The filter chips' order, by message kind.
    pub filter_order: Option<Vec<String>>,
    /// The key that starts a reference to another chat in the prompt: one of
    /// `>`, `#`, `%`, `&`, `^`, `+` (default `>`).
    pub agent_key: Option<String>,
    /// The language replies are read aloud in, and spoken commands are heard
    /// in: `en`, `fr` or `it`. Dictation hears any of them.
    pub language: Option<Language>,
    /// Spoken commands: words that, said at the end of a dictation, run a hook
    /// instead of being typed.
    pub voice_hooks: Option<Vec<VoiceHook>>,
    /// The finder (Ctrl+P): its layout, preview, sizes, prompt position, and
    /// which sources it lists, in what order.
    pub finder: Option<FinderSettings>,
}

/// A language of the voice.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Language {
    #[default]
    En,
    Fr,
    It,
}

impl Language {
    pub const ALL: [Self; 3] = [Self::En, Self::Fr, Self::It];

    /// Its code, as `speak` takes it.
    pub fn code(self) -> &'static str {
        match self {
            Self::En => "en",
            Self::Fr => "fr",
            Self::It => "it",
        }
    }

    /// Its name, in itself.
    pub fn name(self) -> &'static str {
        match self {
            Self::En => "English",
            Self::Fr => "Français",
            Self::It => "Italiano",
        }
    }
}

/// A spoken command: `{"words": "send now", "run": "send", "language": "en"}`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct VoiceHook {
    /// What is said, case and punctuation aside.
    pub words: String,
    /// A `drawer ctl` action (`send`, `set_prompt ""`), or `$ ` and a shell
    /// command, as widget hooks are.
    pub run: String,
    /// The language it is said in (`en` when left out): it is heard only
    /// while that is the voice's.
    #[serde(default)]
    pub language: Language,
}

/// Where the settings file is: `$DRAWER_SETTINGS`, else under `$XDG_CONFIG_HOME` or `~/.config`.
pub fn path() -> PathBuf {
    if let Some(path) = std::env::var_os("DRAWER_SETTINGS") {
        return path.into();
    }
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".config")))
        .unwrap_or_default()
        .join("drawer/settings.json")
}

/// The settings, or why they could not be read. No file is no settings.
pub fn load() -> Result<Settings, String> {
    let path = path();
    match std::fs::read_to_string(&path) {
        Ok(text) => parse(&text).map_err(|e| format!("{}: {e}", path.display())),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Settings::default()),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

fn parse(text: &str) -> Result<Settings, serde_json::Error> {
    serde_json::from_str(text)
}

#[cfg(test)]
mod tests {
    #[test]
    fn settings_parse_and_refuse_unknown_names() {
        let s = super::parse(r#"{"width": 40, "tab_side": "left", "transparent": false}"#).unwrap();
        assert_eq!(s.width, Some(40.));
        assert_eq!(s.tab_side, Some(crate::drawer::TabSide::Left));
        assert_eq!(s.transparent, Some(false));
        assert!(super::parse(r#"{"widht": 40}"#).is_err());
        let s = super::parse(r#"{"finder": {"layout": "vertical", "preview": false, "prompt_position": "top", "sources": ["files", "chats"]}}"#).unwrap();
        let finder = s.finder.unwrap();
        assert_eq!(finder.sources, Some(vec![crate::drawer::Source::Files, crate::drawer::Source::Chats]));
        assert_eq!(finder.preview, Some(false));
        assert!(super::parse(r#"{"finder": {"sources": ["chat"]}}"#).is_err());
    }
}
