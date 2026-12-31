# The usage limits of Claude, Codex and Neon in the menu bar, read from burn on the server
# (hosts/server/usage-tools.nix, http://server.tailc159c9.ts.net:8888; packages/burn-bar).
# Shows what burn reports and says so when it can't: old data gets a "?", a failed agent a "!",
# and an unreachable burn "burn ⚠" with no figures. Reads only; burn needs no login.
# If the item is missing from the bar, allow it in System Settings → Menu Bar.
{ config, lib, pkgs, ... }:
let
  user = config.system.primaryUser;
  home = "/Users/${user}";
in
{
  launchd.user.agents.burn-bar.serviceConfig = {
    ProgramArguments = [ (lib.getExe pkgs.burn-bar) ];
    EnvironmentVariables = {
      PATH = "/usr/bin:/bin";
      BURN_URL = "http://server.tailc159c9.ts.net:8888";
    };
    RunAtLoad = true;
    KeepAlive = true;
    LimitLoadToSessionType = "Aqua";
    StandardErrorPath = "/tmp/burn-bar.log";
  };

  # burn-bar may first have been installed by hand, as the agent org.local.burn-bar with a binary
  # built from this same source (hosts/studio's burn-bar-by-hand scripts). The first switch with
  # this file removes it, so two bars never sit side by side. It does nothing once that is gone.
  system.activationScripts.postActivation.text = ''
    old=${home}/Library/LaunchAgents/org.local.burn-bar.plist
    if [ -e "$old" ]; then
      echo "burn-bar: removing the hand-installed agent org.local.burn-bar" >&2
      launchctl bootout "gui/$(id -u ${user})/org.local.burn-bar" 2>/dev/null || true
      rm -f "$old" ${home}/.local/share/burn/burn-bar
      rmdir ${home}/.local/share/burn 2>/dev/null || true
    fi
  '';
}
