# macOS settings: what AeroSpace needs, the Windows habits carried over
# (Caps Lock as Escape, a hidden taskbar/Dock), and staying awake so the
# Mac is always reachable over Tailscale and Rex.
{ ... }:
{
  system.defaults = {
    dock = {
      autohide = true; # the taskbar was hidden on 1, 2 and 6 on Windows
      show-recents = false;
      mru-spaces = false; # AeroSpace: don't reorder Spaces
      expose-group-apps = true; # AeroSpace: Mission Control groups by app
      tilesize = 48;
    };
    # AeroSpace: one Space across all displays ("Displays have separate
    # Spaces" off). AeroSpace does workspaces itself.
    spaces.spans-displays = true;

    finder = {
      AppleShowAllExtensions = true;
      ShowPathbar = true;
      FXPreferredViewStyle = "Nlsv"; # list view
    };

    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      # Holding a key repeats it, as on Windows and Linux, instead of the
      # accent picker.
      ApplePressAndHoldEnabled = false;
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
    };

    # Screenshots from the built-in tool (Cmd+Shift+4) land here, not on the desktop.
    screencapture.location = "~/Pictures/Screenshots";
  };

  # Caps Lock is Escape, as on Windows (Caps-Lock-to-Escape.ps1) and Linux.
  system.keyboard = {
    enableKeyMapping = true;
    remapCapsLockToEscape = true;
  };

  # A desktop that hosts a Rex server and is reached over Tailscale: never
  # sleep, back on after a power cut. The display still sleeps.
  power = {
    sleep.computer = "never";
    sleep.display = 15;
    restartAfterPowerFailure = true;
  };
}
