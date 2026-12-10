{
  pkgs,
  ...
}:
{
  hardware.bluetooth = {
    enable = true;
    # Radio on from boot. The audio panel's laptop speakers still power it
    # down; that lasts until the next boot rather than sticking.
    powerOnBoot = true;
  };

  # Tools only; the applets are not autostarted.
  environment.systemPackages = with pkgs; [
    blueman
    bluez-tools
  ];
}
