# hidraw access to the Keychron K2 Pro so VIA can flash its layout.
{
  lib,
  pkgs,
  ...
}:
{
  services.udev.extraRules = ''
    # Keychron K2 Pro (3434:0223) — VIA needs raw HID access
    SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", ATTRS{idProduct}=="0223", MODE="0660", GROUP="plugdev"
  '';

  users.groups.plugdev = { };
  nixstart.system.user.extraGroups = [ "plugdev" ];

  # VIA is the flashing tool the layout in keyboard/ is written for.
  # x86_64 only, so not on utm (aarch64).
  environment.systemPackages = lib.optional (lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.via) pkgs.via;
}
