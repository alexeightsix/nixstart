# The drawer: a GPUI panel on the right quarter of the screen ($mod+a).
#
# Its lock is control-panel's plus markdown and syntax highlighting (in
# the ui crate, ui/), so it vendors and builds its own deps, with
# control-panel's patches to them.
{
  lib,
  craneLib,
  control-panel,
  stdenvNoCC,
  pkg-config,
  makeWrapper,
  makeDesktopItem,
  i3,
  jq,
  fontconfig,
  freetype,
  libxkbcommon,
  libx11,
  libxcb,
  vulkan-loader,
  coreutils,
  neovim-unwrapped,
  xclip,
  writeShellScript,
  zenity,
  claude-agent-acp,
  libnotify,
  pipewire,
}:
let
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
      ./ui
      ./skill # compiled into the drawer: every chat's Claude gets it
    ];
  };

  common = {
    inherit src;
    cargoVendorDir = craneLib.vendorCargoDeps {
      inherit src;
      inherit (control-panel) overrideVendorCargoPackage;
    };
    pname = "drawer";
    version = "0.1.0";
    strictDeps = true;
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [
      fontconfig
      freetype
      libxkbcommon
      libx11
      libxcb
    ];
  };
  # Deps (GPUI and the rest) rebuild only when Cargo.lock moves.
  binary = craneLib.buildPackage (common // { cargoArtifacts = craneLib.buildDepsOnly common; });

  # Claude has no terminal to type a sudo password into, so it runs
  # `sudo -A` (src/agent.rs tells it to) and sudo asks with this dialog.
  askpass = writeShellScript "drawer-askpass" ''
    exec ${lib.getExe zenity} --password --title="sudo"
  '';

  desktopItem = makeDesktopItem {
    name = "drawer";
    desktopName = "Drawer";
    comment = "Show or hide the side drawer";
    exec = "drawer";
    icon = "view-right-pane";
    categories = [ "Utility" ];
  };
in
stdenvNoCC.mkDerivation {
  pname = "drawer";
  version = "0.1.0";
  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];

  # GPUI dlopens Vulkan, xcb and xkbcommon rather than linking them.
  installPhase = ''
    mkdir -p $out/bin $out/share
    cp -r ${desktopItem}/share/applications $out/share/
    makeWrapper ${binary}/bin/drawer $out/bin/drawer \
      --set SUDO_ASKPASS ${askpass} \
      --prefix LD_LIBRARY_PATH : ${
        lib.makeLibraryPath [
          vulkan-loader
          libxkbcommon
          libx11
          libxcb
          fontconfig
          freetype
        ]
      } \
      --prefix PATH : ${
        lib.makeBinPath [
          i3
          jq
          coreutils
          # The prompt's editor, run with --clean (src/nvim.rs), and the
          # clipboard it and pasted files go through.
          neovim-unwrapped
          xclip
          # The agent: Claude Code over the Agent Client Protocol (src/agent.rs).
          claude-agent-acp
          libnotify # notify-send, when a chat wants the user while hidden
          pipewire # pw-play, for sound files in a chat
          zenity # the folder picker
        ]
      }
  '';

  passthru = { inherit binary; };

  meta = {
    description = "Side drawer for the i3 desktop";
    mainProgram = "drawer";
    platforms = lib.platforms.linux;
  };
}
