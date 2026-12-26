# ForkLift, the file manager: Rosé Pine, the colours Rex has
# (shared/dotfiles/rex/rose-pine.ghostty). The app is a cask (apps.nix), and it stays
# on workspace 5 (aerospace.nix). It keeps its own themes as JSON data in its
# settings; this list replaces them. ForkLift reads it when it starts, and ignores all
# of it if a field is missing.
{ lib, pkgs, ... }:
let
  id = "RosePine";

  # "191724" → red, green and blue from 0 to 1.
  color =
    hex:
    let
      part = n: lib.fromHexString (builtins.substring n 2 hex) / 255.0;
    in
    {
      red = part 0;
      green = part 2;
      blue = part 4;
      alpha = 1.0;
    };

  themes = pkgs.writeText "forklift-themes.json" (
    builtins.toJSON [
      (
        {
          inherit id;
          name = "Rosé Pine";
          darkStyle = true;
          editable = true;
        }
        // lib.mapAttrs (_: color) {
          baseColor = "191724"; # base
          textColor = "e0def4"; # text
          secondaryTextColor = "908caa"; # subtle
          highlightColor = "403d52"; # highlight med, Rex's selection
          sidebarColor = "1f1d2e"; # surface
          sidebarItemColor = "c4a7e7"; # iris
          sidebarSelectionColor = "403d52";
          sidebarTextColor = "e0def4";
        }
      )
    ]
  );
in
{
  targets.darwin.defaults."com.binarynights.ForkLift".theme = id;

  home.activation.forkliftTheme = lib.hm.dag.entryAfter [ "setDarwinDefaults" ] ''
    run /usr/bin/defaults write com.binarynights.ForkLift themes \
      -data "$(/usr/bin/xxd -p ${themes} | /usr/bin/tr -d '\n')"
  '';
}
