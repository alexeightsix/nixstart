# Capso: screenshots and screen recording. The app is a cask (apps.nix); these are its
# settings, set again at every setup.sh.
{ lib, ... }:
let
  shortcut = name: value: lib.nameValuePair "KeyboardShortcuts_${name}" value;
  key =
    code: modifiers:
    builtins.toJSON {
      carbonKeyCode = code;
      carbonModifiers = modifiers;
    };
  control = 4096;
  option = 2048;
in
{
  system.defaults.CustomUserPreferences."com.awesomemacapps.capso" = {
    exportLocation = "~/Pictures";
    showMenuBarIcon = false; # open Capso again for its settings
    OfflineMode = true; # no uploads or update checks: its version is pinned
  }
  // lib.listToAttrs (
    [
      (shortcut "captureFullscreen" (key 41 control)) # Ctrl+;
      (shortcut "captureAllInOne" (key 41 option)) # Option+;
      (shortcut "captureArea" (key 109 0)) # Fn+F10
    ]
    # Off: by default these take Option+Shift and a number, which move windows
    # between workspaces (aerospace.nix), and Option+Shift+T and Y.
    ++ map (name: shortcut name false) [
      "captureWindow"
      "captureText"
      "recordScreen"
      "captureScrolling"
      "captureAreaToClipboard"
      "captureAreaAndShare"
      "captureAreaAndAnnotate"
      "screenshotHistory"
      "captureAndTranslate"
      "translateSelectedText"
    ]
  );
}
