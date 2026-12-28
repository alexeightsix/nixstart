# The orbs daemon with one fix: the web link helper, which the daemon runs inside an orb, finds
# socat in the orb's system closure when it is not in PATH (an orb made before socat was in the
# base). The change is the V2 agent's, in runtime/weblink_watch.go of orbchestra, and is not in the
# `orbs` input yet: this module patches the package until it is. Remove this file, the patch and
# the line in default.nix then.
#
# Other changes to the Go package can join without a second definition of services.orbs.package,
# which would conflict: add their patch (-p1, against the orbs source) to the list,
#     services.orbs.extraPatches = [ ./another.patch ];
# With the list empty the package is the input's own, untouched.
#
# Effect of a switch: the package's store path changes, so orbs.service (and the Rex watcher, which
# is given the orbs binary's path) restart with it. Orbs and their sessions keep running.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.orbs;
  upstream = inputs.orbs.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  options.services.orbs.extraPatches = lib.mkOption {
    type = lib.types.listOf lib.types.path;
    default = [ ];
    description = "Patches for the orbs package (-p1, against its source), until the orbs input has them.";
  };

  config = lib.mkIf cfg.enable {
    services.orbs.extraPatches = [ ./orbs-socat-lookup.patch ];
    services.orbs.package = lib.mkIf (cfg.extraPatches != [ ]) (
      upstream.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ cfg.extraPatches;
      })
    );
  };
}
