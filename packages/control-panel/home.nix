# Home side of the control panel: the program (in the launcher as "Control
# Panel", and on $mod+0 via i3.nix) and the WirePlumber policy it relies on.
{ config, pkgs, ... }:
let
  cfg = config.nixstart.home;
  dock = cfg.desktop.dock;
in
{
  home.packages = [
    (pkgs.control-panel.override {
      # The Video section drives display-dock (home/desktop/display/dock.nix),
      # which only exists when docking is on.
      internalOutput = if dock.enable then dock.internal else null;
      # Rebuild, roll back and easy boot work on the checkout, not the store.
      repo = cfg.checkout;
      # Thumbnails for the Wallpaper section; picking one goes through
      # wallpaper-apply (home/desktop/display/wallpaper.nix).
      wallpapers = cfg.wallpapers;
    })
  ];

  xdg.configFile."wireplumber/wireplumber.conf.d/51-bluetooth.conf".source = ./wireplumber.conf;
}
