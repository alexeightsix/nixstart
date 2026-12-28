# Gemini Neon quota for burn, the usage dashboard on the server (hosts/server/usage-tools.nix).
#
# `agy usage --json` only works in this Mac's graphical login session: agy keeps its Google login in
# the macOS Keychain, which an SSH session can't reach. So the collector is a launchd user agent
# (Aqua session, like agent-bell.nix): every 5 minutes it runs agy there, keeps only the quota
# figures (neon-usage.jq) and writes them to ~/.local/state/burn/neon-usage.json, mode 0600 in a
# 0700 folder. burn reads that one file over the SSH the server already has to this Mac
# (`ssh studio cat ...`). No login, token or account detail leaves the Mac or is copied anywhere.
# burn shows only the "Gemini Models" buckets of the file, as shared Gemini limits.
#
# Signed out, offline or Keychain locked: the agent leaves the last file as it was, and burn shows
# it as old. A Keychain dialog nobody answers cannot hang the agent: agy is stopped after 90 seconds.
# The first run, and the first after agy is updated, may ask once for Keychain access: choose Always Allow.
{ config, lib, pkgs, ... }:
let
  user = config.system.primaryUser;
  home = "/Users/${user}";
  collect = pkgs.writeShellScript "neon-usage" ''
    set -u
    umask 077
    dir="$HOME/.local/state/burn"
    mkdir -p "$dir"
    chmod 700 "$dir"
    tmp=$(mktemp "$dir/.neon-usage.XXXXXX") || exit 1
    trap 'rm -f "$tmp"' EXIT
    out=$(${pkgs.coreutils}/bin/timeout 90 ${lib.getExe pkgs.antigravity-cli} usage --json 2>/dev/null) || exit 0
    printf '%s' "$out" | ${lib.getExe pkgs.jq} --compact-output --from-file ${./neon-usage.jq} > "$tmp" || exit 0
    mv "$tmp" "$dir/neon-usage.json"
  '';
in
{
  launchd.user.agents.neon-usage.serviceConfig = {
    ProgramArguments = [ "${collect}" ];
    EnvironmentVariables.PATH = "/usr/bin:/bin";
    RunAtLoad = true;
    StartInterval = 300;
    LimitLoadToSessionType = "Aqua";
    ProcessType = "Background";
    StandardErrorPath = "/tmp/neon-usage.log";
  };

  # This collector first ran as a hand-installed agent, org.local.burn-neon-usage (the same script
  # and filter, installed by hand in ~/Library/LaunchAgents and ~/.local/share/burn). Both write the
  # same file, so the first switch with this file removes the hand-installed one: the two never run
  # side by side. It does nothing once that agent is gone.
  system.activationScripts.postActivation.text = ''
    old=${home}/Library/LaunchAgents/org.local.burn-neon-usage.plist
    if [ -e "$old" ]; then
      echo "neon-usage: removing the hand-installed agent org.local.burn-neon-usage" >&2
      launchctl bootout "gui/$(id -u ${user})/org.local.burn-neon-usage" 2>/dev/null || true
      rm -f "$old" ${home}/.local/share/burn/neon-usage.sh ${home}/.local/share/burn/neon-usage.jq
      rmdir ${home}/.local/share/burn 2>/dev/null || true
    fi
  '';
}
