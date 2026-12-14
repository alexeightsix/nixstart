# Nix itself.
{ pkgs, ... }:
{
  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      warn-dirty = false;

      # Ghostty is tracked from main (see flake.nix), which is a from-source Zig
      # and GTK build without this. Ghostty declares the cache in its own
      # flake nixConfig, but that does not carry to a flake consuming it.
      extra-substituters = [ "https://ghostty.cachix.org" ];
      extra-trusted-public-keys = [
        "ghostty.cachix.org-1:QB389yTa6gTyneehvqG58y0WnHjQOqgnA+wBnpWWxns="
      ];
    };

    # Two layers of garbage collection, because a scheduled one alone is not
    # enough: a heavy week of rebuilds can fill a disk long before the next
    # timer fires.
    #
    #   min-free / max-free   the important one. The daemon collects on its
    #                         own the moment free space drops below 5 GiB,
    #                         and stops once it has recovered 20 GiB. This is
    #                         what actually prevents a full disk.
    #   gc.automatic          the routine sweep, for generations nothing has
    #                         referenced in a month.
    settings.min-free = 5 * 1024 * 1024 * 1024;
    settings.max-free = 20 * 1024 * 1024 * 1024;

    gc = {
      automatic = true;
      dates = "weekly";
      randomizedDelaySec = "45min";
      persistent = true;
      options = "--delete-older-than 30d";
    };

    # Builds run at idle CPU and IO priority, so a long compile (the drawer's
    # Rust dependencies, say) never locks up the desktop: they get whatever
    # the session leaves ("ensure when building we dont lock up the CPU").
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";

    # Hard-link identical files in the store. Runs at idle priority below, so
    # the scan is never what makes the machine feel slow.
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
  };

  system.stateVersion = "25.05";

  # Collecting and optimising are both IO-bound and neither is urgent.
  systemd.services.nix-gc.serviceConfig = {
    Nice = 19;
    IOSchedulingClass = "idle";
  };
  systemd.services.nix-optimise.serviceConfig = {
    Nice = 19;
    IOSchedulingClass = "idle";
  };

  # Logs are the other thing that grows without anyone watching it.
  services.journald.settings.Journal = {
    SystemMaxUse = "2G";
    SystemMaxFileSize = "128M";
    MaxRetentionSec = "1month";
  };

  boot.tmp.cleanOnBoot = true;
  boot.kernel.sysctl."kernel.dmesg_restrict" = 1;

  environment.systemPackages = with pkgs; [
    nixd
    nixfmt
    nvd # package diff between generations; scripts/apply/apply.sh runs it
  ];
}
