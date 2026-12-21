# The workstation — MSI PRO B650M-A WIFI, Ryzen 9 7900X, Radeon RX 580.
#
# A machine file is the facts that are true of this machine and no other.
# Everything shared lives in system/ and home/, and is reached the same way
# from here as from system/machine-laptop.nix.
{ ... }:
{
  imports = [
    ./hardware/hw-studio-desktop.nix
    ./hardware/desktop.nix
    # The Fury Renegade DIMMs, held dark. Desktop only — importing it here is
    # the gate; see the header in that file.
    ./hardware/rgb.nix
  ];

  networking.hostName = "studio-desktop";

  nixstart.system = {
    # First-boot password only, and world-readable in the store — run
    # `passwd` on the first login and this is ignored from then on. Replace it
    # with a `user-password` secret in secrets/HOSTNAME.yaml when sops is set
    # up; that wins over this whenever it exists.
    user.initialPassword = "changeme";
  };

  home-manager.users.alex.nixstart.home = {
    desktop = {
      weather.enable = true;

      # No dock: both outputs are permanently attached, so there is nothing to
      # follow. The TV caps at 4K30 on this link — 1920x1080@120 is available
      # if smoothness ever matters more than pixels. The 27" monitor runs
      # 1080p because 4K on a 27" panel is unreadable without fractional
      # scaling, which X does not do well.
      monitors = ''
        xrandr --output DisplayPort-1 --mode 3840x2160 --rate 30.00 --pos 0x0    --rotate normal --primary \
               --output HDMI-A-0      --mode 1920x1080 --rate 60.00 --pos 3840x0 --rotate normal
      '';

      # Both screens are ~81dpi, so X's own detection is right and Xft.dpi
      # should stay out of it.
      dpi = null;
    };

    languages = [
      "go"
      "node"
      "python"
      "rust"
      "lua"
    ];
    databases = true;
    agents = true;
  };
}
