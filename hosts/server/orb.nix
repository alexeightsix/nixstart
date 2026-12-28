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
  agentPicker = pkgs.callPackage ../../packages/agent-picker { };
  # The picker for the orbs' "+" (`open` in hosts/orb/config.toml runs /var/cache/shared/bin/agent-picker,
  # which is ~/.cache/orbs/bin here). The plain script, not agentPicker: the orbs have no access to this
  # store, so a link or the wrapper with store paths would break there; they bring their own bash, curl and jq.
  agentPickerShared = ../../packages/agent-picker/agent-picker;
  # A new tab asks which agent to start (shared/dotfiles/rex/agent-tab.lua). Only this server loads it.
  agentTab = pkgs.writeText "agent-tab.lua" (
    builtins.replaceStrings [ "@picker@" ] [ (lib.getExe agentPicker) ] (
      builtins.readFile ../../shared/dotfiles/rex/agent-tab.lua
    )
  );
  rexInit = pkgs.writeText "rex-init.lua" ''
    require("keys")
    require("orbs")
    require("blocks")
    require("agent-tab")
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
    "L+ /home/server/.config/rex/agent-tab.lua - - - - ${agentTab}"
    # Removed and copied again at every boot and switch: a deleted, edited or outdated copy is put back, and
    # a picker that is running keeps its file (the copy is a new file). Without it `open` falls back to claude.
    "d /home/server/.cache/orbs/bin 0755 server users -"
    "r /home/server/.cache/orbs/bin/agent-picker"
    "C /home/server/.cache/orbs/bin/agent-picker 0755 server users - ${agentPickerShared}"
    "L+ /home/server/.config/rex/agentwidgets - - - - ${checkout}/shared/dotfiles/rex/agent-widgets"
  ];
}
