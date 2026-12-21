//! Rosé Pine, like control-panel and the rest of the desktop, laid over
//! frosted glass: picom blurs what is behind the drawer
//! (home/desktop/wm/picom.nix) and the panel lets it show through.

use gpui::{Rgba, rgba};

pub const BASE: u32 = 0x191724;
pub const SURFACE: u32 = 0x1f1d2e;
pub const OVERLAY: u32 = 0x26233a;
pub const HIGHLIGHT: u32 = 0x403d52;
pub const TEXT: u32 = 0xe0def4;
pub const SUBTLE: u32 = 0x908caa;
pub const MUTED: u32 = 0x6e6a86;
pub const FOAM: u32 = 0x9ccfd8;
pub const IRIS: u32 = 0xc4a7e7;
pub const GOLD: u32 = 0xf6c177;
pub const LOVE: u32 = 0xeb6f92;
pub const ROSE: u32 = 0xebbcba;
pub const PINE: u32 = 0x31748f;

/// The panel: Base, a little see-through.
pub fn glass() -> Rgba {
    rgba(BASE << 8 | 0xd8)
}

/// The hairline at a glass panel's edge, and between rows on it.
pub fn hairline() -> Rgba {
    white(0x14)
}

/// White at `alpha` (0–255): fills, hovers and hairlines on the glass.
pub fn white(alpha: u32) -> Rgba {
    rgba(0xffffff00 | alpha)
}

/// Iris at `alpha` (0–255): the selection and the person's messages.
pub fn iris(alpha: u32) -> Rgba {
    rgba(IRIS << 8 | alpha)
}

/// The interface; Inter is the closest open face to Apple's San Francisco.
pub const FONT: &str = "Inter";
/// Code, the prompt (where vim's columns matter) and icons.
pub const MONO: &str = "JetBrainsMono Nerd Font";
