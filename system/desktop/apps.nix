# The graphical applications.
{
  lib,
  pkgs,
  ...
}:
{
  # Filtered to what the platform has: Slack, Discord and Zoom ship x86_64
  # Linux builds only, so utm (aarch64, the Mac's VM) goes without them.
  environment.systemPackages = lib.filter (lib.meta.availableOn pkgs.stdenv.hostPlatform) (
    with pkgs;
    [
      # browsers (Firefox comes from programs.firefox below)
      google-chrome

      # chat and meetings
      slack
      discord
      zoom-us
      teams-for-linux # Microsoft dropped its Linux client; this is the community wrapper
      telegram-desktop
      signal-desktop

      # notes, api, db
      obsidian
      postman
      beekeeper-studio
      transmission_4

      # media and images
      vlc
      gimp

      # system
      gnome-system-monitor
      gnome-tweaks
      gparted
      filezilla
      cameractrls
      piper # the Logitech mouse configurator, with its ratbagd below
    ]
  );

  # The file manager. The module rather than `xfce.thunar` in the list
  # above: it is what registers the plugins and Thunar's own D-Bus and
  # systemd user units. Thunar is the only XFCE piece here — i3 is the
  # session, so nothing else brings the rest of XFCE along.
  programs.thunar = {
    enable = true;
    plugins = with pkgs; [
      thunar-volman # removable media; drives the udisks2 below
      thunar-archive-plugin # "Extract Here" in the context menu
    ];
  };

  # Thunar on its own lists files and little else. gvfs is trash, network
  # shares and phones over MTP; tumbler draws the thumbnails; udisks2 is
  # what volman actually calls to mount a USB stick. With no desktop
  # environment, nothing else turns them on.
  services.gvfs.enable = true;
  services.tumbler.enable = true;
  services.udisks2.enable = true;

  # Chrome's extensions, as an enterprise policy. The module only writes
  # /etc/opt/chrome/policies (it installs no Chromium). force_installed
  # means Chrome fetches them from the Web Store and they can't be removed
  # in the browser; default_pinned puts them on the toolbar once.
  programs.chromium = {
    enable = true;
    # Use the system resolver, which is filtered (system/core/networking.nix).
    extraOpts.DnsOverHttpsMode = "off";
    extraOpts.ExtensionSettings =
      builtins.mapAttrs
        (_: _: {
          installation_mode = "force_installed";
          update_url = "https://clients2.google.com/service/update2/crx";
          toolbar_pin = "default_pinned";
        })
        {
          inmopeiepgfljkpkidclfgbgbmfcennb = "Responsive Viewer";
          lmfdblomdpkcniknaenceeogpgepocmm = "Remove Cookies For Site";
          liecbddmkiiihnedobmlmillhodjkdmb = "Loom";
          fcoeoabgfenejglbffodgkkbkcdhcgfn = "Claude";
        };
  };

  # Firefox turns on its own DNS-over-HTTPS to unfiltered Cloudflare by
  # default in some regions; lock it off so lookups go through the filtered
  # system resolver.
  programs.firefox = {
    enable = true;
    policies.DNSOverHTTPS = {
      Enabled = false;
      Locked = true;
    };
  };

  services.ratbagd.enable = true;
  programs.dconf.enable = true;

  # For applications whose upstream ships a Flatpak ahead of nixpkgs —
  # Ladybird's alpha releases come from its own Flatpak remote, while
  # nixpkgs carries an unstable snapshot. The apps themselves are installed
  # per user with `flatpak install --user`, not declared here.
  services.flatpak.enable = true;
}
