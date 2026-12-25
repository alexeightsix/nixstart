# Home side of the control panel: the program (in the launcher as "Control
# Panel", and on $mod+s via i3.nix) and the WirePlumber policy it relies on.
# Its API is `control-panel ctl` and, for agents, an MCP server added to
# Claude Code once by hand:
#   claude mcp add --scope user control-panel -- control-panel mcp
# Its launcher entries in Vicinae ($mod+d) are generated from the same API at
# every rebuild, below.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;
  dock = cfg.desktop.dock;
  panel = pkgs.control-panel.override {
    # The Video section drives display-dock (home/desktop/display/dock.nix),
    # which only exists when docking is on.
    internalOutput = if dock.enable then dock.internal else null;
    # Rebuild, roll back and easy boot work on the checkout, not the store.
    repo = cfg.checkout;
    # Thumbnails for the Wallpaper section; picking one goes through
    # wallpaper-apply (home/desktop/display/wallpaper.nix).
    wallpapers = ../../wallpapers;
  };
in
{
  home.packages = [ panel ];

  # One Vicinae script command per API action, rewritten each rebuild so a
  # new action shows up by itself. Vicinae watches the folder too; the reload
  # makes it immediate, and never opens the launcher.
  home.activation.controlPanelLauncher = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${lib.getExe panel} --vicinae-scripts "${config.xdg.dataHome}/vicinae/scripts" ${lib.getExe panel}
    run ${pkgs.coreutils}/bin/timeout 5 ${lib.getExe pkgs.vicinae} cmd launch core:reload-scripts >/dev/null 2>&1 || true
  '';

  xdg.configFile."wireplumber/wireplumber.conf.d/51-bluetooth.conf".source = ./wireplumber.conf;
}
