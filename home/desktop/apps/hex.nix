# Hex, local voice dictation: hold the shortcut, speak, and it types into the
# focused window. On i3/X11 Hex grabs its shortcut itself, so nothing is bound
# in i3. The package ships anomaly.hex.desktop for the launcher.
{ inputs, pkgs, ... }:
{
  imports = [ inputs.hex.homeManagerModules.hex ];

  programs.hex = {
    enable = true;
    # Upstream's binary, not a source build (packages/hex).
    package = pkgs.hex-bin;
    autostart = true;
    # Downloads the speech model at login (a user service), not during a switch.
    installModel = true;
  };
}
