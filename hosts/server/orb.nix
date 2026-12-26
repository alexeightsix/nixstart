# The Orbs (hosts/orb) on the server: their daemon, as the user `server`, and their tabs in
# its Rex.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  checkout = "/home/server/${import ../../lib/checkout.nix}";
  rexInit = pkgs.writeText "rex-init.lua" ''
    require("keys")
    require("orbs")
    require("blocks")
    require("agentwidgets.plugins")
  '';
in
{
  imports = [ inputs.orbs.nixosModules.host ];

  services.orbs = {
    enable = true;
    user = "server";
    rex = {
      enable = true;
      command = lib.getExe inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
    };
  };

  environment.systemPackages = [
    pkgs.workspace # `workspace up`, as on the Mac
    inputs.agentvim.packages.${pkgs.stdenv.hostPlatform.system}.default # `agentvim claude`
  ];

  # As home/checkout.nix does it on the machines with home-manager.
  systemd.services.move-checkout = {
    description = "Move ~/nixstart to ~/dev/nixstart";
    wantedBy = [ "multi-user.target" ];
    before = [ "orbs.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = "server";
      ExecStart = lib.getExe pkgs.move-checkout;
    };
  };

  systemd.tmpfiles.rules = [
    "d /home/server/.config 0755 server users -"
    "d /home/server/.config/orbs 0700 server users -"
    # Out of the store, so an edit applies at once.
    "L+ /home/server/.config/orbs/config.toml - - - - ${checkout}/hosts/orb/config.toml"
    # The Orbs in Rex's menu, and the widgets (shared/dotfiles/rex/agent-widgets).
    "d /home/server/.config/rex 0755 server users -"
    "L+ /home/server/.config/rex/init.lua - - - - ${rexInit}"
    "L+ /home/server/.config/rex/keys.lua - - - - ${../../shared/dotfiles/rex/keys.lua}"
    "L+ /home/server/.config/rex/orbs.lua - - - - ${../../shared/dotfiles/rex/orbs.lua}"
    "L+ /home/server/.config/rex/blocks.lua - - - - ${../../shared/dotfiles/rex/blocks.lua}"
    "L+ /home/server/.config/rex/agentwidgets - - - - ${checkout}/shared/dotfiles/rex/agent-widgets"
  ];
}
