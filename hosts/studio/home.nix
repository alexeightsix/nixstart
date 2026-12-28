# home-manager for the Mac user: Rex's terminfo and config, git and Neovim
# from shared/.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  agentvim = inputs.agentvim.packages.${pkgs.stdenv.hostPlatform.system}.default;
  audioInDrive = "${config.home.homeDirectory}/Library/CloudStorage/GoogleDrive-alexlatour@gmail.com/Other computers/My Computer/dev";
in
{
  imports = [
    inputs.rex.homeManagerModules.default
    ./claude.nix
    ./forklift.nix
    ./wallpaper.nix
    ../../home/checkout.nix
    ../../home/dev/pi.nix
    ../../home/dev/agent-prompt.nix
  ];

  # The rex command (preview channel); Rex.app runs the server, so
  # services.rex stays off (Rex's own advice for macOS).
  programs.rex = {
    enable = true;
    sshGuard = false; # it would take over ~/.ssh/config, as on Linux
  };

  # ~/Creds, the shared logins (packages/creds). `creds` adds the machines and the folder.
  home.packages = [
    pkgs.creds
    agentvim # `agentvim claude`: a Neovim prompt under the agent
  ];
  services.syncthing = {
    enable = true;
    overrideDevices = false;
    overrideFolders = false;
  };

  # git and delta settings from shared/, without name or email.
  # It logs in to GitHub with gh's login, as in home/dev/git.nix.
  programs.git = {
    enable = true;
    includes = [ { path = "${../../shared/git/config}"; } ];
    settings.credential."https://github.com".helper = [
      ""
      "!${pkgs.gh}/bin/gh auth git-credential"
    ];
  };

  # Neovim config from shared/.
  xdg.configFile."nvim".source = ../../shared/nvim;

  # Rex's keys. Its theme and font are app settings: hosts/studio/rex-settings.sh, which
  # needs Remote Control (Settings > General): it lets the rex command, so any
  # program running as you, change the app.
  # Window transparency has no rex command, so it is set here; Rex reads it when it starts.
  targets.darwin.defaults."com.superlogical.rex" = {
    "rex.client.remoteControl" = true;
    "Workspace.usesAdvancedCustomization" = true; # transparency needs it, and the Glass style (rex-settings.sh)
    "Workspace.windowTransparencyPercent" = 20;
  };
  xdg.configFile."rex/init.lua".source = ../../shared/dotfiles/rex/init.lua;
  xdg.configFile."rex/keys.lua".source = ../../shared/dotfiles/rex/keys.lua;
  xdg.configFile."rex/orbs.lua".source = ../../shared/dotfiles/rex/orbs.lua;
  xdg.configFile."rex/blocks.lua".source = ../../shared/dotfiles/rex/blocks.lua;
  xdg.configFile."rex/agent-forward.lua".source = ../../shared/dotfiles/rex/agent-forward.lua;
  xdg.configFile."rex/agent-forward-standard.lua".source = ../../shared/dotfiles/rex/agent-forward-standard.lua;

  # A hand-placed overlay of Rex config (studio-agent-forward.sh) must never stop a switch. With the init.lua.backup
  # that is already here, Home Manager refuses to back up a plain init.lua ("would be clobbered"), so before it
  # checks its links the managed link is put back. Nothing happens when no overlay is placed; no .backup is touched.
  home.activation.removeRexOverlay = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
    rexDir="$HOME/.config/rex"
    if [ -e "$rexDir/.agent-forward.state" ]; then
      . "$rexDir/.agent-forward.state"
      if [ -f "$rexDir/init.lua" ] && [ ! -L "$rexDir/init.lua" ]; then
        if [ -e "''${OLD_TARGET:-/nonexistent}" ]; then
          run ln -s "$OLD_TARGET" "$rexDir/.init.lua.link"
          run mv -f "$rexDir/.init.lua.link" "$rexDir/init.lua"
        else
          run rm -f "$rexDir/init.lua"
        fi
      fi
      run rm -f "$rexDir/agent-forward.lua" "$rexDir/agent-forward-standard.lua" "$rexDir/.agent-forward.state" "$rexDir/.agent-forward.snap"
    fi
  '';
  # A link out of the store, so an edit applies at once.
  xdg.configFile."orbs/config.toml".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/${import ../../lib/checkout.nix}/hosts/orb/config.toml";
  home.file.".cache/orbs/.keep".text = ""; # the Orbs' caches: `share` in hosts/orb/config.toml
  xdg.configFile."rex/agentwidgets".source = ../../shared/dotfiles/rex/agent-widgets;
  xdg.configFile."rex/agentvim".source = "${agentvim}/share/agentvim/rex";
  # Rewords a prompt before it is sent.
  xdg.configFile."agentvim/hooks/before-send.50-reword".source =
    "${agentvim}/share/agentvim/hooks/before-send.50-reword";

  # Ghostty, the look of home/desktop/apps/ghostty.nix. The app is a cask.
  programs.ghostty = {
    enable = true;
    package = null;
    settings = import ../../home/desktop/apps/ghostty-look.nix // {
      font-size = 13; # 10 pt at 96 dpi
    };
  };

  # Tinycast opens on Option+D, as Vicinae does on Win+D on Linux.
  # Key 2 is D and 2048 is Option. Tinycast reads this when it starts.
  targets.darwin.defaults."com.abueammar.tinycast"."hotkey.togglePalette" = builtins.toJSON {
    combo._0 = {
      carbonKeyCode = 2;
      carbonModifiers = 2048;
    };
  };

  # What to type in Tinycast for an app, besides its name. This list replaces the
  # aliases set in the app itself. Tinycast reads it when it starts.
  targets.darwin.defaults."com.abueammar.tinycast".launcherAliases = {
    "com.binarynights.ForkLift" = "files";
  };

  # Apple apps nobody uses here: part of macOS, which protects them from being
  # deleted, so they are hidden from Tinycast instead. This list replaces what its
  # settings hide. Tinycast reads it when it starts.
  targets.darwin.defaults."com.abueammar.tinycast".hiddenLauncherItems = [
    "com.apple.iBooksX" # Books
    "com.apple.Notes"
    "com.apple.Safari"
    "com.apple.Photos"
    "com.apple.Maps"
    "com.apple.weather"
    # Fun and media
    "com.apple.Chess"
    "com.apple.games"
    "com.apple.stocks"
    "com.apple.news"
    "com.apple.Music"
    "com.apple.podcasts"
    "com.apple.TV"
    "com.apple.PhotoBooth"
    "com.apple.helpviewer" # Tips
    # iPhone and home
    "com.apple.mobilephone"
    "com.apple.FaceTime"
    "com.apple.MobileSMS" # Messages
    "com.apple.findmy"
    "com.apple.ScreenContinuity" # iPhone Mirroring
    "com.apple.Home"
    # Mail and notes
    "com.apple.mail"
    "com.apple.AddressBook" # Contacts
    "com.apple.reminders"
    "com.apple.Stickies"
    "com.apple.freeform"
    "com.apple.journal"
    "com.apple.VoiceMemos"
    # Siri and AI
    "com.apple.siri.launcher"
    "com.apple.campo" # Siri AI
    "com.apple.GenerativePlaygroundApp" # Image Playground
  ];

  # Everything Books, Freeform, Journal and News add to other apps: share menu entries,
  # widgets, thumbnails, notifications. To get one back: pluginkit -e default -i ID
  home.activation.disableExtensions =
    let
      extensions = [
        "com.apple.iBooks.BooksNotificationContentExtension"
        "com.apple.iBooks.engagementExtension"
        "com.apple.iBooks.iBooksSpotlightExtension"
        "com.apple.iBooksX.BooksThumbnail"
        "com.apple.iBooksX.DiskSpaceEfficiency"
        "com.apple.iBooksX.SharingExtension"
        "com.apple.freeform.USDRendererExtension"
        "com.apple.freeform.sharingextension"
        "com.apple.journal.JournalShareExtension"
        "com.apple.journal.widgets"
        "com.apple.journal.widgets.secure"
        "com.apple.news.NewsAudioExtension"
        "com.apple.news.articlenotificationextension"
        "com.apple.news.engagementExtension"
        "com.apple.news.openinnews"
        "com.apple.news.tag"
        "com.apple.news.widget"
        "com.apple.news.widgetintents"
      ];
    in
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      for extension in ${toString extensions}; do
        run /usr/bin/pluginkit -e ignore -i "$extension" \
          || echo "Could not turn off $extension" >&2
      done
    '';

  # Dictation off, without asking to turn it on.
  targets.darwin.defaults."com.apple.HIToolbox".AppleDictationAutoEnable = 0;

  # No Spotlight icon in the menu bar.
  targets.darwin.currentHostDefaults."com.apple.Spotlight".MenuItemHidden = 1;

  # Shortcuts off: Spotlight's Cmd+Space (64) and Option+Cmd+Space (65), which
  # Tinycast replaces, and Dictation's double Control (164). Added key by key,
  # since the other shortcuts share this setting. Also Mission Control's Ctrl+arrows
  # (32-35, 79-82): Rex uses them, and AeroSpace has the workspaces.
  home.activation.disableShortcuts = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run /usr/bin/defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add \
      64 "<dict><key>enabled</key><false/></dict>" \
      65 "<dict><key>enabled</key><false/></dict>" \
      32 "<dict><key>enabled</key><false/></dict>" \
      33 "<dict><key>enabled</key><false/></dict>" \
      34 "<dict><key>enabled</key><false/></dict>" \
      35 "<dict><key>enabled</key><false/></dict>" \
      79 "<dict><key>enabled</key><false/></dict>" \
      80 "<dict><key>enabled</key><false/></dict>" \
      81 "<dict><key>enabled</key><false/></dict>" \
      82 "<dict><key>enabled</key><false/></dict>" \
      164 "<dict><key>enabled</key><false/><key>value</key><dict><key>parameters</key><array><integer>65535</integer><integer>65535</integer><integer>0</integer></array><key>type</key><string>standard</string></dict></dict>"
    run /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
  '';

  # Apple services that stay off, from the next login. To get one back, take it out
  # of the list and run: launchctl enable gui/$(id -u)/com.apple.NAME
  home.activation.disableServices =
    let
      services = [
        "tipsd" # the "See what's new in macOS" alerts
        "gamed" # Game Center
        # Photo analysis
        "mediaanalysisd"
        "photoanalysisd"
        # Siri, its suggestions and Apple Intelligence. siriactionsd also runs Shortcuts.
        "Siri.agent"
        "campo" # Siri AI
        "CampoRemoteService"
        "assistantd"
        "assistant_service"
        "assistant_cdmd"
        "siriactionsd"
        "siriinferenced"
        "siriknowledged"
        "suggestd"
        "generativeexperiencesd"
        "intelligenceflowd"
        "intelligencecontextd"
      ];
    in
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      for service in ${toString services}; do
        run /bin/launchctl disable "gui/$(id -u)/com.apple.$service" \
          || echo "Could not turn off $service" >&2
      done
    '';

  # Reduce Motion: no slide when switching to a full-screen app such as Live, which
  # macOS gives a Space of its own. Here and not in system.defaults, since macOS may
  # refuse this one to a terminal without Full Disk Access, and that would stop the
  # whole switch.
  home.activation.reduceMotion = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run /usr/bin/defaults write com.apple.universalaccess reduceMotion -bool true \
      || echo "Turn on Reduce Motion in System Settings, Accessibility, Motion" >&2
  '';

  # No "Last login" line in new terminals.
  home.file.".hushlogin".text = "";

  # ~/Audio: the music projects in Google Drive (the personal account), the same
  # folder the laptop mounts there. Here it syncs both ways, and "Keep Downloaded"
  # holds every file on disk, so Live never waits for a download. After Drive's
  # sign-in, press Enable on its folder in Finder, then run hosts/studio/setup.sh again.
  home.file."Audio".source = config.lib.file.mkOutOfStoreSymlink audioInDrive;
  home.activation.keepAudioDownloaded = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [[ -d "${audioInDrive}" ]]; then
      run /usr/bin/xattr -w 'com.apple.fileprovider.pinned#PX' 1 "${audioInDrive}" \
        || echo "In Finder, right-click ~/Audio's folder and pick Keep Downloaded" >&2
    fi
  '';

  # Copied, not linked: Karabiner rewrites its own config file. Every switch
  # puts this version back, so keep changes in shared/dotfiles/karabiner.
  home.activation.karabiner = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p "$HOME/.config/karabiner"
    run install -m 600 ${../../shared/dotfiles/karabiner/karabiner.json} "$HOME/.config/karabiner/karabiner.json"
  '';

  home.stateVersion = "26.11";
}
