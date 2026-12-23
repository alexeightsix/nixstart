# Hex, local voice dictation: press the shortcut, speak, press it again, and
# it types into the focused window. The shortcut is i3's $mod+z
# (desktop/wm/i3.nix), which runs `hex dictation toggle`. Hex's own
# dictation_hotkey is parked on option+shift+f12 (it cannot be none; set with
# `hex settings set`), because its listener for command+z also caught Ctrl+Z
# and swallowed undo everywhere. The package ships anomaly.hex.desktop for the
# launcher.
{ inputs, pkgs, ... }:
{
  imports = [ inputs.hex.homeManagerModules.hex ];

  programs.hex = {
    # Upstream ships x86_64 binaries only, so not on utm (aarch64).
    enable = pkgs.stdenv.hostPlatform.isx86_64;
    # Upstream's binary, not a source build (packages/hex).
    package = pkgs.hex-bin;
    autostart = true;
    # Downloads the speech model at login (a user service), not during a switch.
    installModel = true;
  };
}
