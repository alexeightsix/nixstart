# Everyday apps and Tailscale. Casks unless nixpkgs builds the app for macOS.
{
  config,
  inputs,
  pkgs,
  ...
}:
{
  environment.systemPackages = with pkgs; [
    saved-text # the text double-tap End types on the Mac, for scripts too
    disbar # hides macOS's Protection Override icon in the menu bar
    itsycal # calendar in the menu bar, with the events of macOS's own Calendar
    git
    # Coding agents, with pi (home.nix) and the apps below.
    claude-code
    codex
    opencode
    grok-cli
    rex-float # a floating pane, where agents ask you for something
    workspace # `workspace up`: the hosts, tabs and panes of a workspace.yaml
    antigravity-cli # `agy`: Gemini, in place of the retired gemini-cli

    rsync
    google-chrome # Homebrew's cask has no version or checksum to pin
    linear # the desktop app of the issue tracker

    # The rest of the command line is in shared/tools.json; `rex` is in home.nix.
    vhs
    lazydocker
    rclone
    python3
    php
    phpPackages.composer
    switchaudio-osx # `SwitchAudioSource`: pick the mic and speakers from a shell
  ];

  # Homebrew at the version and cask list pinned in flake.nix.
  nix-homebrew = {
    enable = true;
    user = config.system.primaryUser;
    autoMigrate = true; # take over a Homebrew installed by hand
    mutableTaps = false;
    taps."homebrew/homebrew-cask" = inputs.homebrew-cask;
  };

  homebrew = {
    enable = true;
    # Leave anything installed by hand alone, and don't upgrade on every
    # switch: Live and plug-in managers update themselves, and a surprise Live
    # update in the middle of a session is the thing to avoid.
    onActivation = {
      autoUpdate = false;
      upgrade = false;
      cleanup = "none";
    };
    casks = [
      "tailscale-app" # standalone Tailscale; sign in, name the machine studio
      "rex-app" # the default terminal; rex-settings.sh puts it on the snapshot channel, and it updates itself
      "ghostty"
      "tinycast" # the Vicinae of the Mac: Option+D (home.nix)
      "forklift" # file manager with tabs and dual panes, beside Finder
      "karabiner-elements" # End twice, Option+L, the question before Rex quits (shared/dotfiles/karabiner)
      "firefox"
      "obsidian"
      "claude"
      "chatgpt"
      "zoom"
      "slack"
      "microsoft-teams"
      "discord"
      "telegram"
      "signal"
      "github" # GitHub Desktop
      "google-drive" # sign in once; it updates itself. No checksum to pin
      "sony-ps-remote-play" # the PS5 in a window. No checksum to pin

      # The rest of system/desktop/apps.nix and home/dev that has a Mac app.
      "postman"
      "beekeeper-studio"
      "transmission"
      "vlc"
      "gimp"
      "visual-studio-code"
      "opencode-desktop"
      "antigravity"

      "logitech-g-hub" # the G502 LIGHTSPEED: buttons, DPI, lights. No checksum to pin
      "grok-bot"
      "etcher"
      "anomaly-hex" # Hex, voice dictation, as on the laptop: Option+Z
      "capso" # screenshots and screen recording (capso.nix)
      "keepingyouawake" # menu bar switch that keeps the screen on
      "orbstack" # Docker and Linux machines. 2.2.5; updates itself
    ];

    # Mac App Store apps, installed with mas (from nixpkgs) as whoever is signed in to the App
    # Store, which cannot be scripted: sign in there first. An app that is
    # already there is left alone, and nothing here uninstalls one (cleanup is none).
    masApps = {
      Xcode = 497799835; # Xcode.app. Once installed: sudo xcodebuild -license accept
    };
  };
}
