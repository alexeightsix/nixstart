# macOS settings: what AeroSpace needs, the habits carried over
# (Caps Lock as Escape, a hidden Dock), and staying awake so the
# Mac is always reachable over Tailscale and Rex.
{ pkgs, ... }:
let
  # Win and Alt swapped on the Keychron only (vendor 0x5ac, product 0x24f), so Win
  # is Option, the key AeroSpace and Tinycast use. Karabiner does this once its
  # driver is allowed; this covers the time before that, and steps aside when
  # Karabiner's virtual keyboard is there. Caps Lock stays Escape either way.
  keychronSwap = pkgs.writeShellScript "keychron-swap" ''
    keyboard='{"VendorID":0x5ac,"ProductID":0x24f}'
    caps='{"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x700000029}'
    swap='{"HIDKeyboardModifierMappingSrc":0x7000000E3,"HIDKeyboardModifierMappingDst":0x7000000E2},{"HIDKeyboardModifierMappingSrc":0x7000000E2,"HIDKeyboardModifierMappingDst":0x7000000E3},'
    if /usr/bin/hidutil list | /usr/bin/grep -qi 'karabiner.*keyboard'; then swap=; fi
    /usr/bin/hidutil property --matching "$keyboard" --set "{\"UserKeyMapping\":[$swap$caps]}" >/dev/null
  '';
in
{
  system.defaults = {
    # Its version is pinned in packages/disbar.
    CustomUserPreferences."com.stuible.Disbar".SUEnableAutomaticChecks = false;
    # Its version is pinned by nixpkgs.
    CustomUserPreferences."com.mowglii.ItsycalApp" = {
      SUEnableAutomaticChecks = false;
      ShowEventDays = 7; # the week ahead under the month
    };
    # "Show in Finder" in other apps opens ForkLift. Finder keeps the desktop and the
    # Open and Save panels, and macOS 27.3 lets no other app open folders.
    CustomUserPreferences.NSGlobalDomain.NSFileViewer = "com.binarynights.ForkLift";

    # No .DS_Store files on network drives and USB sticks.
    CustomUserPreferences."com.apple.desktopservices" = {
      DSDontWriteNetworkStores = true;
      DSDontWriteUSBStores = true;
    };

    dock = {
      autohide = true;
      show-recents = false;
      # Only these, besides Finder and the Trash, which macOS always shows.
      persistent-apps = [
        "/Applications/Rex.app"
        "/Applications/Nix Apps/Google Chrome.app"
        "/Applications/Ableton Live 12 Suite.app"
      ];
      persistent-others = [ ];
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
      AppleShowAllFiles = true; # hidden files too
      _FXSortFoldersFirst = true;
      FXDefaultSearchScope = "SCcf"; # search the folder you are in
      FXEnableExtensionChangeWarning = false;
    };

    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      # Holding a key repeats it, as on Linux, instead of the
      # accent picker.
      ApplePressAndHoldEnabled = false;
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      # The mouse wheel scrolls the way it does on Linux.
      "com.apple.swipescrolldirection" = false;
      # F1 to F12 are F-keys; volume and the rest are with Fn.
      "com.apple.keyboard.fnState" = true;
      # Clicking beside a scroll bar's handle jumps there, as in GTK.
      AppleScrollerPagingBehavior = true;
      AppleShowScrollBars = "WhenScrolling";
      # Tab reaches buttons and checkboxes, not only text fields.
      AppleKeyboardUIMode = 2;
      # No animation when windows open or a workspace changes. home.nix also
      # turns on Reduce Motion, for the slide between Spaces.
      NSAutomaticWindowAnimationsEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false; # two spaces stay two spaces
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
    };

    # In the menu bar itself, one click from the devices and the modes.
    controlcenter = {
      Bluetooth = true;
      FocusModes = true;
    };

    # Clicking the wallpaper doesn't push every window away.
    WindowManager.EnableStandardClickToShowDesktop = false;

    # Screenshots from the built-in tool (Cmd+Shift+4) land here, not on the desktop.
    screencapture.location = "~/Pictures/Screenshots";
  };

  # Karabiner (shared/dotfiles/karabiner) adds the hold-for-arrows layer on top, as
  # keyd does on Linux; this is the fallback when it isn't running.
  # Caps Lock is Escape, as on Linux.
  system.keyboard = {
    enableKeyMapping = true;
    remapCapsLockToEscape = true;
  };

  # At login and every 10 seconds, since a settings change or replugging the
  # keyboard clears it.
  launchd.user.agents.keychron-swap.serviceConfig = {
    ProgramArguments = [ "${keychronSwap}" ];
    RunAtLoad = true;
    StartInterval = 10;
  };

  # A desktop that hosts a Rex server and is reached over Tailscale: never
  # sleep, back on after a power cut. The display still sleeps.
  power = {
    sleep.computer = "never";
    sleep.display = 15;
    restartAfterPowerFailure = true;
  };
}
