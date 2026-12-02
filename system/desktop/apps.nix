# The graphical applications.
{
  pkgs,
  ...
}:
{
  environment.systemPackages = with pkgs; [
    # browsers
    firefox
    google-chrome

    # chat and meetings
    slack
    discord
    zoom-us
    teams-for-linux # Microsoft dropped its Linux client; this is the community wrapper
    telegram-desktop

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
  ];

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

  services.ratbagd.enable = true;
  programs.dconf.enable = true;

  # For applications whose upstream ships a Flatpak ahead of nixpkgs —
  # Ladybird's alpha releases come from its own Flatpak remote, while
  # nixpkgs carries an unstable snapshot. The apps themselves are installed
  # per user with `flatpak install --user`, not declared here.
  services.flatpak.enable = true;
}
