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

  # nixpkgs' Claude Code, with its alsa-lib LD_LIBRARY_PATH kept from the
  # processes it starts (packages/claude-code). hosts/vm/tools.nix uses it too.
  claude-code = final.callPackage ./packages/claude-code { inherit (prev) claude-code; };
  claude-desktop = final.callPackage ./packages/claude-desktop { };
  # Hex from upstream's prebuilt binary; the flake input gives its module and
  # desktop entry (packages/hex).
  hex-bin = final.callPackage ./packages/hex { src = inputs.hex; };

  opencode-desktop = final.callPackage ./packages/opencode-desktop { };

  # Upstream's prebuilt binary: the source tree lacks the web UI it embeds
  # (packages/agentsview).
  agentsview = final.callPackage ./packages/agentsview { };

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

}
