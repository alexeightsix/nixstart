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

  # i3config kills blueman-applet and nm-applet at startup, so the applets
  # are deliberately not autostarted here — only the tools are installed.
  environment.systemPackages = with pkgs; [
    blueman
    bluez-tools
  ];
}
