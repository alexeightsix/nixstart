# Flameshot: screenshots, with the keys and look it has on Linux
# (home/desktop/apps/flameshot.nix, home/desktop/wm/i3.nix).
{ config, pkgs, ... }:
let
  user = config.system.primaryUser;
  # Opened as an app and not from its path in the store, so macOS asks for Screen
  # Recording for Flameshot itself and not for AeroSpace.
  flameshot = args: "exec-and-forget open -n -a '/Applications/Nix Apps/flameshot.app' --args ${args}";
  keys = {
    # Ctrl+; as on Linux and Windows: the screen the pointer is on, ready to edit.
    # The Keychron's Ctrl sends Command, except in Rex, where it is Ctrl.
    cmd-semicolon = flameshot "screen --edit";
    ctrl-semicolon = flameshot "screen --edit";
    f10 = flameshot "gui";
  };
in
{
  environment.systemPackages = [ pkgs.flameshot ];

  services.aerospace.settings = {
    # In every mode, so the keys always work.
    mode.main.binding = keys;
    mode.resize.binding = keys;
    # Its capture overlay must never tile.
    on-window-detected = [
      {
        "if".app-id = "org.flameshot.Flameshot";
        run = [ "layout floating" ];
      }
    ];
  };

  home-manager.users.${user} = {
    imports = [ ../../home/seeded-files.nix ];
    nixstart.seededFiles."flameshot/flameshot.ini" = pkgs.writeText "flameshot.ini" ''
      [General]
      contrastOpacity=188
      contrastUiColor=#191724
      disabledTrayIcon=true
      drawColor=#ebbcba
      drawThickness=2
      saveAfterCopy=true
      savePath=/Users/${user}/Pictures
      showDesktopNotification=false
      showHelp=false
      showSidePanelButton=false
      showStartupLaunchMessage=false
      startupLaunch=false
      uiColor=#eb6f92
    '';
  };
}
