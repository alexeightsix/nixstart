# Packages this repository builds, layered onto nixpkgs.
inputs: final: prev: {
  dracula-zsh-theme = final.callPackage ./packages/dracula-zsh-theme { };
  weather-wallpaper = final.callPackage ./packages/weather-wallpaper {
    craneLib = inputs.crane.mkLib final;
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

  claude-desktop = final.callPackage ./packages/claude-desktop { };

  control-panel = final.callPackage ./packages/control-panel {
    craneLib = inputs.crane.mkLib final;
  };

  drawer = final.callPackage ./packages/drawer {
    craneLib = inputs.crane.mkLib final;
  };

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

  # Neovim 0.13.0 from the neovim-src input. The bundled parsers must be the
  # ones its runtime queries were written for, so they follow
  # cmake.deps/deps.txt at that commit, not nixpkgs' 0.12 list.
  neovim-unwrapped =
    (prev.neovim-unwrapped.override {
      treesitter-parsers =
        let
          parser = url: hash: { src = final.fetchurl { inherit url hash; }; };
          gh = "https://github.com/tree-sitter-grammars";
        in
        {
          c = parser "${gh}/tree-sitter-c/archive/v0.24.3.tar.gz" "sha256:5dfc26299754bfec28fc91db880a16b32c67be28eef728222978b5ae923a00f7";
          diff = parser "${gh}/tree-sitter-diff/archive/v0.2.0.tar.gz" "sha256:6092f7fd11e186d96d3c130fdbe8d03cfc426ee9cc62cf4a2112571b1b0372e6";
          lua = parser "${gh}/tree-sitter-lua/archive/v0.5.0.tar.gz" "sha256:cf01b93f4b61b96a6d27942cf28eeda4cbce7d503c3bef773a8930b3d778a2d9";
          vim = parser "${gh}/tree-sitter-vim/archive/v0.8.1.tar.gz" "sha256:93cafb9a0269420362454ace725a118ff1c3e08dcdfdc228aa86334b54d53c2a";
          vimdoc = parser "https://github.com/neovim/tree-sitter-vimdoc/archive/v4.3.0.tar.gz" "sha256:4c46119abf86fcb29bc66878eb9a37666a936589769bea2b76308cd2119dfaf5";
          query = parser "${gh}/tree-sitter-query/archive/v0.8.0.tar.gz" "sha256:c2b23b9a54cffcc999ded4a5d3949daf338bebb7945dece229f832332e6e6a7d";
          markdown = parser "${gh}/tree-sitter-markdown/archive/v0.5.4.tar.gz" "sha256:481ce2c1cce7b1130bc8455c186052bd0fa461f1ff488666994c6a3da7fca2ac";
        };
    }).overrideAttrs
      (old: {
        version = "0.13.0";
        src = inputs.neovim-src;
        # 0.13 renamed it org.neovim.nvim.desktop; nixpkgs' wrapper still
        # rewrites nvim.desktop and fails without it.
        postInstall = (old.postInstall or "") + ''
          mv $out/share/applications/org.neovim.nvim.desktop $out/share/applications/nvim.desktop
        '';
      });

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
