# Hold the RAM RGB at zero brightness.
#
# Desktop only, and not by convention: the Kingston Fury Renegade DIMMs are
# the workstation's. The laptop's 32GB of LPDDR5X is soldered, has no SPD
# write path and no /dev/i2c-10, so there would be nothing for this to talk
# to — it would add a user to an i2c group for nothing and run a oneshot unit
# that fails on every boot.
#
# That is why this is not in system/default.nix. It is imported by
# system/machine-studio-desktop.nix and by nothing else; the import is the gate.
#
# Originally `cargo install fury-renegade-rgb` into ~/.cargo/bin, with a unit
# whose ExecStart had $HOME baked in by an unquoted heredoc. The ExecStart is
# a store path here, so it survives the account being renamed.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  users.groups.i2c = { };
  nixstart.system.user.extraGroups = [ "i2c" ];

  hardware.i2c.enable = true;
  environment.systemPackages = [ pkgs.i2c-tools ];

  systemd.services.rgb = {
    description = "Hold the RAM RGB at zero brightness";
    wantedBy = [ "multi-user.target" ];

    # The i2c bus is a kernel module away; without this the unit races
    # modprobe on a cold boot and fails on a /dev/i2c-10 that is not there yet.
    after = [ "systemd-modules-load.service" ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${lib.getExe pkgs.fury-renegade-rgb} -b /dev/i2c-10 -2 -4 brightness --value 0";
    };
  };
}
