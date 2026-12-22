# AeroSpace: i3-style tiling and ten workspaces, the Mac counterpart of
# home/desktop/wm/i3.nix (Linux) and windows/snapshot/desktop/NativeDesktops.ahk
# (Windows). Same numbers, same apps on the same workspaces.
#
# The modifier is Option, not Command. Live on macOS uses Cmd+1..5 for its grid
# (narrow, widen, triplet, snap, fixed) and Cmd+letter for most editing, so a
# Cmd layer would take keys from Live. On an Apple keyboard Option sits where
# Win sits on a PC keyboard, so the hand does the same thing as Win+1 does on
# Windows. With a PC keyboard on the Mac, swap Option and Command for that
# keyboard (System Settings > Keyboard > Keyboard Shortcuts > Modifier Keys)
# so Win is Option again.
#
# i3 keys that have no Mac meaning are left out: $mod+s (control panel),
# $mod+w (nmtui), $mod+z (Hex), $mod+space (focus mode_toggle). The launcher,
# $mod+d, is Raycast's own hotkey (set Option+D in Raycast), not bound here.
{ lib, ... }:
let
  ws = lib.range 1 10;
  key = n: toString (lib.mod n 10); # workspace 10 is on the 0 key

  # Window rules: app → workspace, as on i3 and Windows.
  assign = appId: n: {
    "if".app-id = appId;
    run = [ "move-node-to-workspace ${toString n}" ];
  };
  assignByName = name: n: {
    "if".app-name-regex-substring = name;
    run = [ "move-node-to-workspace ${toString n}" ];
  };
in
{
  services.aerospace = {
    enable = true;
    settings = {
      # Like i3's `workspace_layout default` with nothing flattened, so
      # Option+H / Option+V split the way $mod+h / $mod+v do.
      enable-normalization-flatten-containers = false;
      enable-normalization-opposite-orientation-for-nested-containers = false;
      default-root-container-layout = "tiles";
      default-root-container-orientation = "auto";
      accordion-padding = 0;

      # i3: gaps 0, no borders.
      gaps = {
        inner.horizontal = 0;
        inner.vertical = 0;
        outer.left = 0;
        outer.right = 0;
        outer.top = 0;
        outer.bottom = 0;
      };

      # i3's mouse_warping none: focus changes leave the pointer alone.
      on-focused-monitor-changed = [ ];

      # Always-open apps, as NativeDesktops.ahk keeps them: Rex on 2,
      # Firefox on 3, Obsidian on 6. -g opens without stealing focus.
      after-startup-command = [
        "exec-and-forget open -ga Rex"
        "exec-and-forget open -ga Firefox"
        "exec-and-forget open -ga Obsidian"
      ];

      mode.main.binding = lib.mergeAttrsList [
        # Option+1..0: workspace; Option+Shift+1..0: send the window there.
        (lib.listToAttrs (map (n: lib.nameValuePair "alt-${key n}" "workspace ${toString n}") ws))
        (lib.listToAttrs (
          map (n: lib.nameValuePair "alt-shift-${key n}" "move-node-to-workspace ${toString n}") ws
        ))
        {
          # Win+A on Windows: straight to 4 (Claude).
          alt-a = "workspace 4";

          alt-enter = "exec-and-forget open -na Ghostty";
          alt-q = "close";
          alt-tab = "focus right";

          # i3's b/j/k/o (up/left/down/right) and the arrows.
          alt-b = "focus up";
          alt-j = "focus left";
          alt-k = "focus down";
          alt-o = "focus right";
          alt-up = "focus up";
          alt-left = "focus left";
          alt-down = "focus down";
          alt-right = "focus right";

          alt-shift-b = "move up";
          alt-shift-j = "move left";
          alt-shift-k = "move down";
          alt-shift-o = "move right";
          alt-shift-up = "move up";
          alt-shift-left = "move left";
          alt-shift-down = "move down";
          alt-shift-right = "move right";

          alt-h = "split horizontal";
          alt-v = "split vertical";
          alt-f = "fullscreen";
          alt-g = "layout accordion horizontal vertical"; # i3's tabbed
          alt-e = "layout tiles horizontal vertical"; # i3's layout toggle split
          alt-shift-space = "layout floating tiling";

          alt-r = "mode resize";
          alt-shift-c = "reload-config";
          alt-shift-s = "exec-and-forget pmset sleepnow";

          # flameshot on Ctrl+;, as on Linux and Windows. The binary, not
          # `open -a`: open ignores --args when flameshot is already running.
          ctrl-semicolon = "exec-and-forget /Applications/flameshot.app/Contents/MacOS/flameshot gui";
        }
      ];

      mode.resize.binding = {
        left = "resize width -50";
        right = "resize width +50";
        up = "resize height -50";
        down = "resize height +50";
        enter = "mode main";
        esc = "mode main";
      };

      on-window-detected = [
        # Live's main window tiles on 1. Its title always names the app;
        # plug-in, preferences and export windows don't, and float (rule
        # below), so a plug-in never squeezes the arrangement.
        {
          "if" = {
            app-id = "com.ableton.live";
            window-title-regex-substring = "Ableton Live";
          };
          run = [ "move-node-to-workspace 1" ];
        }
        {
          "if".app-id = "com.ableton.live";
          run = [ "layout floating" ];
        }

        # 2: Rex and TONEX standalone.
        (assignByName "Rex" 2)
        (assignByName "TONEX" 2)

        # 3: browsers.
        (assign "org.mozilla.firefox" 3)
        (assign "com.google.Chrome" 3)

        # 4: Claude and ChatGPT.
        (assign "com.anthropic.claudefordesktop" 4)
        (assign "com.openai.chat" 4)

        # 6: Obsidian.
        (assign "md.obsidian" 6)

        # 7: Zoom and chat.
        (assign "us.zoom.xos" 7)
        (assign "com.tinyspeck.slackmacgap" 7)
        (assign "ru.keepcoder.Telegram" 7)
        (assign "com.microsoft.teams2" 7)

        # 10: settings, sound and MIDI.
        (assign "com.apple.systempreferences" 10)
        (assign "com.apple.audio.AudioMIDISetup" 10)

        # flameshot's capture overlay must never tile.
        {
          "if".app-id = "org.flameshot";
          run = [ "layout floating" ];
        }
      ];
    };
  };
}
