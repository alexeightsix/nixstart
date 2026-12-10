# The drawer: a GPUI panel on the right quarter of the screen ($mod+a).
#
# Its crates all come from control-panel's lock, so it takes control-panel's vendored
# crates and compiled GPUI rather than building ~700 crates a second time.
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
}:
let
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };

  binary = craneLib.buildPackage {
    inherit src;
    inherit (control-panel) cargoVendorDir;
    cargoArtifacts = control-panel.deps;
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

  # Claude has no terminal to type a sudo password into, so it runs
  # `sudo -A` (src/agent.rs tells it to) and sudo asks with this dialog,
  # after the command was allowed in the drawer.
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
