# Packages this repository builds, layered onto nixpkgs.
inputs: final: prev: {
  dracula-zsh-theme = final.callPackage ./packages/dracula-zsh-theme { };
  weather-wallpaper = final.callPackage ./packages/weather-wallpaper {
    craneLib = inputs.crane.mkLib final;
  };
  glow-rose-pine = final.callPackage ./packages/glow-rose-pine { };

  # Only the desktop uses this (system/hardware/rgb.nix), but the overlay is
  # machine-independent — the module that references it is what is gated.
  fury-renegade-rgb = final.callPackage ./packages/fury-renegade-rgb { };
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

  tern = final.callPackage ./packages/tern { };

  claude-desktop = final.callPackage ./packages/claude-desktop { };

  opencode-desktop = final.callPackage ./packages/opencode-desktop { };

  control-panel = final.callPackage ./packages/control-panel {
    craneLib = inputs.crane.mkLib final;
  };

  backup-dev = final.callPackage ./packages/backup-dev { };

  # Discord 1.0.171 dropped the legacy module updater, so it no longer looks in
  # the directory nixpkgs stages its modules into and dies at startup with
  # "Cannot find module 'discord_desktop_core'". These two build_info.json keys
  # point it at the modules in the store instead.
  #
  # Backport of NixOS/nixpkgs#596428. Remove once nixos-unstable has it; until
  # then applying it twice is harmless.
  discord = prev.discord.override {
    unwrappedDiscord = prev.discord.unwrappedDiscord.overrideAttrs (old: {
      nativeBuildInputs = old.nativeBuildInputs ++ [ final.jq ];
      postInstall = (old.postInstall or "") + ''
        resources=$out/opt/Discord/resources
        jq --arg root "$out/opt/Discord/modules" \
          '. + { disableUpdater: true, localModulesRoot: $root }' \
          $resources/build_info.json > build_info.json
        install -m444 build_info.json $resources/build_info.json
      '';
    });
  };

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

}
