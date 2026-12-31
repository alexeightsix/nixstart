# macOS settings: what AeroSpace needs, the habits carried over
# (a hidden Dock, key repeat), and staying awake so the
# Mac is always reachable over Tailscale and Rex.
{ config, ... }:
let
  user = config.system.primaryUser;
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

    # New Finder windows have their sidebar.
    CustomUserPreferences."com.apple.finder".ShowSidebar = true;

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
      # The top row is brightness, volume and the rest; F1 to F12 are with Fn.
      "com.apple.keyboard.fnState" = false;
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

    # If the built-in screenshot tool is opened by hand, it saves here. Its keys are off, below.
    screencapture.location = "~/Pictures/Screenshots";
  };

  # macOS's own screenshot and screen recording tool is on the sealed system volume and
  # can't be uninstalled, so its agent, its Control Center button and its keys are off.
  # Flameshot (flameshot.nix) is the only one. The keys: Cmd+Shift+3
  # and 4 (28 to 31, with and without Ctrl) and Cmd+Shift+5 (184). -dict-add, because
  # CustomUserPreferences would replace every other macOS shortcut setting.
  system.activationScripts.postActivation.text = ''
    echo "turning off macOS's screenshot keys..." >&2
    as_user() { launchctl asuser "$(id -u ${user})" sudo --user=${user} -- "$@"; }
    for key in 28 29 30 31 184; do
      as_user defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys \
        -dict-add "$key" '<dict><key>enabled</key><false/></dict>'
    done
    launchctl disable "gui/$(id -u ${user})/com.apple.screencaptureui.agent" || true
    as_user pluginkit -e ignore -i com.apple.controls.screenshot || true
    as_user /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u || true
  '';

  # A desktop that hosts a Rex server and is reached over Tailscale: never
  # sleep, back on after a power cut. The display still sleeps.
  power = {
    sleep.computer = "never";
    sleep.display = 15;
    restartAfterPowerFailure = true;
  };
}
