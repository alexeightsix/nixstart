# The Orbs (hosts/orb) on a desktop: their daemon, as the user, in Incus, and their tabs in
# its Rex (home/dev/rex.nix). An Orb runs only when someone starts it. Off, only the command
# is there, for Rex's menu on the other machines' Orbs, and the firewall is the iptables one.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.system;
  # hosts/orb/config.toml with what these may take of this machine. The server's disk isn't
  # here.
  settings = lib.recursiveUpdate (lib.importTOML ../../hosts/orb/config.toml) {
    incus = {
      inherit (cfg.orbs) cpu memory;
      share = [ ];
    };
  };
in
{
  imports = [ inputs.orbs.nixosModules.host ];

  config = lib.mkMerge [
    {
      environment.systemPackages = [
        inputs.orbs.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
      environment.pathsToLink = [ "/share/orbs" ];
    }

    (lib.mkIf cfg.orbs.enable {
      services.orbs = {
        enable = true;
        user = cfg.user.name;
        rex = {
          enable = true;
          command = "/etc/profiles/per-user/${cfg.user.name}/bin/rex";
        };
      };
      users.users.${cfg.user.name}.linger = false; # Rex runs while you are logged in, as before

      # Not with the machine: Incus would start again what ran at the last shutdown.
      systemd.services.orbs-no-autostart = {
        description = "Don't start the Orbs at boot";
        wantedBy = [ "multi-user.target" ];
        requires = [ "incus-preseed.service" ];
        after = [ "incus-preseed.service" ];
        path = [ config.virtualisation.incus.clientPackage ];
        serviceConfig.Type = "oneshot";
        script = "incus profile set default boot.autostart=false";
      };

      home-manager.users.${cfg.user.name}.xdg.configFile."orbs/config.toml".source =
        (pkgs.formats.toml { }).generate "orbs-config.toml"
          settings;
    })
  ];
}
