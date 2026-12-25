# Notifications.
#
# shared/dotfiles/dunst/dunstrc is installed as-is rather than re-typed into `settings`;
# the home-manager module still runs the service.
{
  lib,
  pkgs,
  ...
}:
{
  services.dunst.enable = true;

  # The module writes dunstrc from `settings`; with none set it writes an
  # empty file, so the tracked one replaces it here. mkForce because both
  # definitions target the same path.
  xdg.configFile."dunst/dunstrc" = lib.mkForce {
    source = ../../../shared/dotfiles/dunst/dunstrc;
  };

  # dunstrc asks for "JetBrains Mono 10" and icon lookup; neither works
  # without the font and an icon theme actually installed.
  home.packages = with pkgs; [
    libnotify
    adwaita-icon-theme
  ];
}
