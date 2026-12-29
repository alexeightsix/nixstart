# AeroSpace: i3-style tiling and ten workspaces, the Mac counterpart of
# home/desktop/wm/i3.nix. Same numbers and same apps, except Rex, which is on 4 here.
#
# The modifier is Option, not Command. Live on macOS uses Cmd+1..5 for its grid
# (narrow, widen, triplet, snap, fixed) and Cmd+letter for most editing, so a
# Cmd layer would take keys from Live. The Keychron is in Mac mode with its left
# keys remapped (shared/keyboard/keycron.layout): Ctrl is Command, Win is
# Option and Alt is Control, so the modifier here is the Win key, as in i3.
#
# i3 keys that have no Mac meaning are left out: $mod+s (control panel),
# $mod+w (nmtui), $mod+space (focus mode_toggle). The launcher,
# $mod+d, is Tinycast's own hotkey (home.nix), not bound here.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  ws = lib.range 1 10;
  key = n: toString (lib.mod n 10); # workspace 10 is on the 0 key

  # A moment first, or letting go of the keys wakes it again.
  suspend = pkgs.writeShellScript "suspend" "sleep 1; exec /usr/bin/pmset sleepnow";

  # With macOS's own "are you sure" box: one slip here would close everything.
  restart = pkgs.writeShellScript "restart" ''
    exec /usr/bin/osascript -e 'tell application "loginwindow" to «event aevtrrst»'
  '';

  # Runs on every workspace change. Chrome is always on 3, Rex on 4, ForkLift on 5
  # and Obsidian on 6: open the app if it has no window. Any other empty workspace
  # has nothing selected, as in i3: macOS would otherwise keep the last app in front, with its name in the menu bar and
  # your typing going to it. The Finder desktop is what macOS calls nothing
  # selected. Skipped while Finder has a window open, since that would jump to the
  # window's workspace.
  onWorkspaceChange = pkgs.writeShellScript "aerospace-workspace-change" ''
    aerospace=${lib.getExe config.services.aerospace.package}
    open=$("$aerospace" list-windows --all --format "%{app-bundle-id}")
    keep() { grep -qFx "$1" <<<"$open" || /usr/bin/open "$2"; exit 0; }
    case "$AEROSPACE_FOCUSED_WORKSPACE" in
      3) keep com.google.Chrome "/Applications/Nix Apps/Google Chrome.app" ;;
      4) keep com.superlogical.rex /Applications/Rex.app ;;
      5) keep com.binarynights.ForkLift /Applications/ForkLift.app ;;
      6) keep md.obsidian /Applications/Obsidian.app ;;
    esac
    [ -z "$("$aerospace" list-windows --workspace focused)" ] || exit 0
    ! grep -qFx com.apple.finder <<<"$open" || exit 0
    /usr/bin/osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationsWithBundleIdentifier("com.apple.finder").js[0].activateWithOptions(0)' >/dev/null
  '';

  # Window rules: app → workspace, as on i3.
  assign = appId: n: {
    "if".app-id = appId;
    run = [ "move-node-to-workspace ${toString n}" ];
  };
in
{
  services.aerospace = {
    enable = true;
    settings = {
      # Like i3's `workspace_layout default` with nothing flattened, so
      # Option+H / Option+Shift+V split the way $mod+h / $mod+v do.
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

      # All ten workspaces stay on the monitor, not on the TV (tv.nix), whichever is
      # main. The TV gets a workspace of its own, from 11 up.
      workspace-to-monitor-force-assignment = lib.listToAttrs (
        map (
          n:
          lib.nameValuePair (toString n) [
            "^MSI"
            "main"
          ]
        ) ws
      );

      # i3's mouse_warping none: focus changes leave the pointer alone.
      on-focused-monitor-changed = [ ];

      exec-on-workspace-change = [ "${onWorkspaceChange}" ];

      # Opened at login, each on its workspace by the rules below: Chrome 3,
      # Rex 4, ForkLift 5, Obsidian 6. Zoom, Slack, Discord and Teams are opened by hand
      # and still go to 7. Not Live or Firefox either, and
      # Firefox has no workspace of its own: it opens where you are.
      # -g opens without stealing focus.
      after-startup-command = [
        "exec-and-forget open -ga Tinycast" # Option+D needs it running
        "exec-and-forget open -ga Rex"
        "exec-and-forget open -g '/Applications/Nix Apps/Google Chrome.app'"
        "exec-and-forget open -ga ForkLift"
        "exec-and-forget open -g '/Applications/Nix Apps/Itsycal.app'" # the calendar in the menu bar
        "exec-and-forget open -ga Obsidian"
        "exec-and-forget open -ga Hex" # Option+Z needs it running
        "exec-and-forget open -ga Capso" # so do its keys (capso.nix)
      ];

      mode.main.binding = lib.mergeAttrsList [
        # Option+1..0: workspace; Option+Shift+1..0: send the window there.
        (lib.listToAttrs (map (n: lib.nameValuePair "alt-${key n}" "workspace ${toString n}") ws))
        (lib.listToAttrs (
          map (n: lib.nameValuePair "alt-shift-${key n}" "move-node-to-workspace ${toString n}") ws
        ))
        {
          # Option+A: straight to 4 (Rex and Claude).
          alt-a = "workspace 4";

          alt-enter = "exec-and-forget open -a Rex";
          alt-q = "close --quit-if-last-window"; # macOS leaves the app running otherwise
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
          alt-shift-v = "split vertical"; # $mod+v on Linux; Option+V is the clipboard here
          alt-f = "fullscreen";
          alt-g = "layout accordion horizontal vertical"; # i3's tabbed
          alt-shift-e = "layout tiles horizontal vertical"; # i3's layout toggle split
          alt-shift-space = "layout floating tiling";

          alt-r = "mode resize";
          alt-shift-c = "reload-config";

          # Option+E files, Option+V clipboard history. Option+D (Tinycast) is in home.nix;
          # Option+L (lock) is in shared/dotfiles/karabiner.
          alt-e = "exec-and-forget open -a Finder";
          alt-v = "exec-and-forget open -g tinycast://command/clipboard-history";

          # $mod+Shift+s on Linux: suspend. Option+Shift+R restarts, Option+T turns the TV
          # on, through its app, which is what may use the home network.
          alt-shift-s = "exec-and-forget ${suspend}";
          alt-shift-r = "exec-and-forget ${restart}";
          alt-t = "exec-and-forget open -g '/Applications/Nix Apps/TV On.app'";

          # Hex dictation: once to talk, again to type it. The key is here and not in
          # Hex, as in i3.nix (setup.sh parks Hex's own).
          alt-z = "exec-and-forget /opt/homebrew/bin/hex dictation toggle";

          # What Karabiner sends for a double-tapped End.
          f20 = "exec-and-forget ${lib.getExe pkgs.saved-text} type";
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
        # plug-in, preferences and export windows don't: they go to 1 too, but
        # float (rule below), so a plug-in never squeezes the arrangement.
        {
          "if" = {
            app-id = "com.ableton.live";
            window-title-regex-substring = "Ableton Live";
          };
          run = [ "move-node-to-workspace 1" ];
        }
        {
          "if".app-id = "com.ableton.live";
          run = [
            "layout floating"
            "move-node-to-workspace 1"
          ];
        }

        # 3: browsers.
        (assign "com.google.Chrome" 3)

        # 4: Rex, Claude and ChatGPT.
        (assign "com.superlogical.rex" 4)
        (assign "com.anthropic.claudefordesktop" 4)
        (assign "com.openai.chat" 4)

        # 5: files.
        (assign "com.binarynights.ForkLift" 5)

        # 6: Obsidian.
        (assign "md.obsidian" 6)

        # 7: Zoom and chat.
        (assign "us.zoom.xos" 7)
        (assign "com.tinyspeck.slackmacgap" 7)
        (assign "ru.keepcoder.Telegram" 7)
        (assign "com.microsoft.teams2" 7)
        (assign "com.hnc.Discord" 7)

        # 8: the PS5.
        (assign "com.playstation.RemotePlay" 8)

        # 10: settings, sound and MIDI.
        (assign "com.apple.systempreferences" 10)
        (assign "com.apple.audio.AudioMIDISetup" 10)

        # Capso's capture overlay and cards must never tile.
        {
          "if".app-id = "com.awesomemacapps.capso";
          run = [ "layout floating" ];
        }
      ];
    };
  };
}
