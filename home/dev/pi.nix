# Pi — the binary is managed, the configuration is not.
#
# Nix provides the environment and, since it is packaged, the agent itself.
# The configuration stays a working checkout: nothing here writes into
# ~/.pi/agent from the store, and no part of shared/dotfiles/pi is copied into it.
#
# The configuration is a live TypeScript project edited daily and reloaded
# with /reload, and Pi's untracked runtime state (auth.json, sessions, ...)
# lives in the same directory, which a read-only store path cannot hold.
#
# Activation runs shared/dotfiles/pi/link.sh, which symlinks the tracked files in,
# preserves anything already there, and prunes links whose source is gone.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # The Mac (hosts/macmini/home.nix) imports this file without the nixstart options,
  # and always has the agents.
  cfg = config.nixstart.home or { };
  inherit (pkgs.stdenv.hostPlatform) system;
  checkout = cfg.checkout or "${config.home.homeDirectory}/nixstart";
  piRepo = "${checkout}/shared/dotfiles/pi";
in
{
  config = lib.mkIf (cfg.agents or true) {
    home.packages = [
      pkgs.nodejs
      pkgs.bun
    ]
    # pi itself, which has no ARM Linux build.
    ++ lib.optional (
      inputs.coding-agents.packages ? ${system}
    ) inputs.coding-agents.packages.${system}.pi;

    home.activation.linkPi = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ -x ${piRepo}/link.sh ]; then
        run ${pkgs.bash}/bin/bash ${piRepo}/link.sh
      fi
    '';
  };
}
