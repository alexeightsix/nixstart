# Packages this repository builds, layered onto nixpkgs.
inputs: final: prev: {
  dracula-zsh-theme = final.callPackage ./packages/dracula-zsh-theme { };
  weather-wallpaper = final.callPackage ./packages/weather-wallpaper {
    src = inputs.weather-wallpaper;
  };
  glow-rose-pine = final.callPackage ./packages/glow-rose-pine {
    src = inputs.glow-rose-pine;
  };
  rose-pine-gtk-theme = final.callPackage ./packages/rose-pine-gtk-theme {
    src = inputs.rose-pine-gtk-theme;
  };

  # Not a derivation but an attrset: the SDK, plus the handful of paths inside
  # it that Expo and Gradle need spelled out — ANDROID_HOME, the NDK root, the
  # aapt2 that AGP has to be pointed at. All three are built from versions the
  # package pins, so exporting the derivation alone would put
  # "build-tools/36.0.0/aapt2" in home/dev/toolchains.nix as a second place to edit
  # whenever Expo moves.
  android-sdk = final.callPackage ./packages/android-sdk { };

  herdr-app = final.callPackage ./packages/herdr-app { };

  # witr builds itself; this only lifts its package into the same namespace
  # as everything else so modules do not have to reach into `inputs`.
  #
  # Its checkPhase does not survive a Linux sandbox, so the tests are off.
  # Both failures are in the harness rather than the program — every
  # `Building subPackage` step passes and the binary is fine:
  #
  #   internal/launchd   launchd is macOS-only, so on Linux the package has no
  #                      eligible files at all and `go test ./...` fails at
  #                      setup with "build constraints exclude all Go files".
  #   internal/proc      TestGetLockedFilesFindsHeldLock asserts that a lock it
  #                      just took shows up in /proc; inside the sandbox it
  #                      does not.
  #
  # Narrower options do not cover both: -skip takes a test name, and the
  # launchd failure is a whole package failing to configure, which has no test
  # name to skip. Upstream would have to fix the filter in its own flake.
  witr = (inputs.witr.packages.${prev.stdenv.hostPlatform.system}.default).overrideAttrs (_: {
    doCheck = false;
  });

  # Obsidian 1.15.1 on Electron 45 dies at startup with "Cannot read
  # properties of undefined (reading 'origin')" in main.js. nixpkgs moved
  # its electron from 43 to 45 between 2026-10-27 and 2026-11-27 with the
  # Obsidian version unchanged, and 43 runs it fine. Pinned here rather than
  # in system/desktop/apps.nix so the i3 autostart gets the same build.
  # Drop this once a newer Obsidian starts on the default electron.
  obsidian = prev.obsidian.override { electron = final.electron_43; };

}
