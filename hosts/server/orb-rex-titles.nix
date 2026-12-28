# The Rex tabs of the orbs: a tab title that someone typed stays, and an agent's newer title is not
# taken for a rename (rex/watch.lua, rex/block.lua of orbchestra). Until the `orbs` input has this,
# the two files are patched here, from the source of the input, and nothing else of the package
# changes: orbs.service keeps the very same binary and unit. Remove this file (and its line in
# flake.nix) when the input carries the fix.
#
# Takes effect in two places:
#  - orbs-rex.service runs watch.lua from here (a restart of that unit, not of Rex);
#  - /run/current-system/sw/share/orbs/rex, which the Rex server reads for block.lua when it loads
#    the plugin, so a running server keeps the old one until it is restarted or reloads its config.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.orbs;
  rexTitles = pkgs.runCommand "orbs-rex-titles-${cfg.package.version}" { } ''
    mkdir -p $out/share/orbs
    cp -r ${inputs.orbs}/rex $out/share/orbs/rex
    chmod -R u+w $out/share/orbs
    patch -d $out/share/orbs -p1 < ${./orbs-rex-titles.patch}
    patch -d $out/share/orbs -p1 < ${./orbs-resources-dashboard.patch}
    # orb-loops: the dashboard (loops, filters, live title), the loops tick, and the Dashboard tab
    cp -f ${./orbs-loops/rex}/*.lua ${./orbs-loops/rex}/open ${./orbs-loops/rex}/tab $out/share/orbs/rex/
    # as the package does it
    grep -rl @orbs@ $out/share/orbs/rex | while read -r file; do
      substituteInPlace "$file" --replace-fail @orbs@ ${cfg.package}/bin/orbs
    done
  '';
in
{
  config = lib.mkIf (cfg.enable && cfg.rex.enable) {
    systemd.user.services.orbs-rex.serviceConfig.ExecStart = lib.mkForce "${cfg.rex.command} do --autostart=false ${rexTitles}/share/orbs/rex/watch.lua --all";
    # Wins over the package's share/orbs/rex in /run/current-system/sw.
    environment.systemPackages = [ (lib.hiPrio rexTitles) (pkgs.callPackage ../../packages/orb-loops { }) ];
    systemd.user.services.orbs-rex.environment.ORB_LOOPS_BIN = "/run/current-system/sw/bin/orb-loops";
    systemd.user.services.orbs-rex.path = [ pkgs.jq pkgs.util-linux pkgs.coreutils ];
  };
}
