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
      # rex-wine's patched Wine (home/dev/rex.nix), for the same reason.
      extra-substituters = [ "https://ghostty.cachix.org" "https://rex-wine.cachix.org" ];
      extra-trusted-public-keys = [
        "ghostty.cachix.org-1:QB389yTa6gTyneehvqG58y0WnHjQOqgnA+wBnpWWxns="
        "rex-wine.cachix.org-1:uO/GaLHixJlDUnqNWQIygR50e600qLf5guzI25Zqc0w="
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

    # Builds run at idle CPU and IO priority, so a long compile (GPUI's
    # Rust dependencies, say) never locks up the desktop: they get whatever
    # the session leaves ("ensure when building we dont lock up the CPU").
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
    # Idle priority alone still let a build fill every core (heat, fans) and
    # take as much RAM as rustc wanted ("it bogs down my pc"). So builds are
    # also capped, by job count here and by the daemon's cgroup below: two
    # derivations at a time, six cores each (cargo's -j, NIX_BUILD_CORES),
    # which is all six the cgroup allows. Six, not four, so rebuilds are
    # faster while two performance cores stay free ("limited to 6 cores").
    settings.max-jobs = 2;
    settings.cores = 6;

    # Keep what builds were built from. The Rust apps' dependency layers
    # (GPUI's ~700 crates, packages/control-panel) are
    # build-time only, so GC used to delete them and the next build compiled
    # them all again, now on six cores. With these, anything the current
    # system was built from stays until its generation goes.
    settings.keep-outputs = true;
    settings.keep-derivations = true;

    # Hard-link identical files in the store. Runs at idle priority below, so
    # the scan is never what makes the machine feel slow.
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
  };

  system.stateVersion = "25.05";

  # The build caps Docker's --cpus and --memory would give, on the daemon's
  # own cgroup, so every build is held to them with the store's cache intact
  # ("it should never take 100% cpu", "same for RAM"). Sized for the Core
  # Ultra 7 258V and 32 GB:
  #   AllowedCPUs   builds run on six cores: the four efficiency cores (4-7)
  #                 and two performance cores (2-3), so two performance
  #                 cores (0-1) are always free for the desktop.
  #   MemoryHigh    past 10 GiB the kernel reclaims hard (the store's file
  #                 cache first) and slows the build. rustc itself uses 2-3.
  #   MemoryMax     past 14 GiB the build is killed, not the desktop, which
  #                 keeps at least 17 GiB.
  #   MemorySwapMax a build cannot push the desktop into swap.
  # Agents building Rust: the compiling-rust skill.
  systemd.services.nix-daemon.serviceConfig = {
    AllowedCPUs = "2-7";
    MemoryHigh = "10G";
    MemoryMax = "14G";
    MemorySwapMax = "2G";
  };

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
