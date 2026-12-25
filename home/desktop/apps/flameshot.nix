# Screenshots.
{
  config,
  pkgs,
  ...
}:
{
  imports = [ ../../seeded-files.nix ];

  home.packages = [ pkgs.flameshot ];

  # savePath points here, and flameshot does not create it: with the
  # directory missing a capture is taken and then silently fails to save.
  home.file."Pictures/.keep".text = "";

  # useX11LegacyScreenshot is what makes ctrl+; work at all: flameshot 14
  # captures through the XDG screenshot portal, and no backend in nixpkgs
  # implements Screenshot for plain X11, so every capture timed out after 30s.
  # See https://wiki.nixos.org/wiki/Flameshot. The lockfile pins the version,
  # so no update checks.
  nixstart.seededFiles."flameshot/flameshot.ini" = pkgs.writeText "flameshot.ini" (''
    [General]
    autoCloseIdleDaemon=true
    contrastOpacity=188
    contrastUiColor=#191724
    disabledTrayIcon=true
    drawColor=#ebbcba
    drawThickness=2
    saveAfterCopy=true
    savePath=${config.home.homeDirectory}/Pictures
    showAbortNotification=false
    showDesktopNotification=false
    showHelp=false
    showSelectionGeometry=5
    showSidePanelButton=false
    showStartupLaunchMessage=false
    startupLaunch=true
    uiColor=#eb6f92
    uiLanguage=auto
    buttons=@Variant(\0\0\0\x7f\0\0\0\vQList<int>\0\0\0\0\x14\0\0\0\0\0\0\0\x1\0\0\0\x2\0\0\0\x3\0\0\0\x4\0\0\0\x5\0\0\0\x6\0\0\0\x12\0\0\0\xf\0\0\0\x16\0\0\0\x13\0\0\0\b\0\0\0\t\0\0\0\x10\0\0\0\n\0\0\0\v\0\0\0\x17\0\0\0\xe\0\0\0\f\0\0\0\x11)
    checkForUpdates=false
    useX11LegacyScreenshot=true
  '');
}
