# The Nine Inch Nails wallpaper with the temperature on it, on every screen
# (packages/weather-wallpaper).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  name = "wallpaper-7.jpg";
  colors = (lib.importJSON ../../wallpapers/colors.json).${name};
in
{
  launchd.agents.weather-wallpaper = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe pkgs.weather-wallpaper) ];
      EnvironmentVariables = {
        WALLPAPER_INPUT = "${../../wallpapers + "/${name}"}";
        WALLPAPER_LOCATION = "Montreal";
        WALLPAPER_TEXT_COLOR = colors.text;
        WALLPAPER_SHADOW_COLOR = colors.shadow;
      };
      # A quick look each minute, for screens that come and go. The weather is
      # asked for every 15 minutes.
      RunAtLoad = true;
      StartInterval = 60;
      ProcessType = "Background";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/weather-wallpaper.log";
    };
  };
}
