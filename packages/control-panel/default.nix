# The control panel: a small GPUI window. Everything about it lives in
# this directory — the UI (src/), what it runs (panel.zsh, compiled in), and
# the system and home configuration it needs (nixos.nix, home.nix).
{
  lib,
  craneLib,
  stdenvNoCC,
  pkg-config,
  makeWrapper,
  makeDesktopItem,
  fontconfig,
  freetype,
  libxkbcommon,
  libx11,
  libxcb,
  vulkan-loader,
  zsh,
  bluez,
  wireplumber,
  pipewire,
  jq,
  coreutils,
  gnused,
  gnugrep,
  util-linux,
  systemd,
  xrandr,
  gawk,
  zenity,
  writeShellScript,
  runCommand,
  imagemagick,
  # The laptop's own output (eDP-1, …), from the dock settings. Without it the
  # panel has no Video section.
  internalOutput ? null,
  # The nixstart checkout, for the System section (rebuild, roll back, easy
  # boot). Without it the panel has no System section.
  repo ? null,
  # The wallpapers directory, for the Wallpaper section. Without it the panel
  # has no Wallpaper section.
  wallpapers ? null,
}:
let
  # Thumbnails for the Wallpaper section, made once at build time: the
  # originals are up to 4800x3600, and decoding six of them to show a grid
  # would cost hundreds of megabytes. 640x360 stays sharp at a quarter of a
  # wide window; same filenames, so a thumbnail names its wallpaper.
  thumbs = runCommand "control-panel-wallpaper-thumbs" { nativeBuildInputs = [ imagemagick ]; } ''
    mkdir -p $out
    for f in ${wallpapers}/*; do
      case "$f" in
        *.png | *.jpg | *.jpeg | *.webp)
          magick "$f" -thumbnail 640x360^ -gravity center -extent 640x360 "$out/$(basename "$f")"
          ;;
      esac
    done
  '';

  # SUDO_ASKPASS for the System section: sudo runs it with the prompt as $1
  # and reads the password from its stdout. Also asks for the disk
  # passphrase when easy boot has no saved one.
  askpass = writeShellScript "control-panel-askpass" ''
    exec ${zenity}/bin/zenity --password --title="''${1:-Password}"
  '';

  # Only what the binary is built from, so editing home.nix or nixos.nix does
  # not recompile it. Rooted at packages/ for the ui crate (packages/ui, by
  # path); the build runs in control-panel/.
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
      ./panel.zsh
      ./icons
      ../ui/Cargo.toml
      ../ui/src
    ];
  };

  # gpui 0.2.2 -> zed-async-tar -> xattr 0.2.3, which uses libc::ENOATTR; libc
  # 0.2.19x dropped that on Linux, where it was always ENODATA. Patched as it
  # is vendored. shortcut: drop this once gpui on crates.io stops depending on
  # xattr 0.2.
  overrideVendorCargoPackage =
    p: drv:
    if p.name == "xattr" && p.version == "0.2.3" then
      drv.overrideAttrs (_: {
        patches = [ ./xattr-enoattr.patch ];
      })
    # GPUI scrolls from X11's smooth-scroll valuators and skips the wheel
    # button events sent alongside them; for a mouse behind keyd's virtual
    # pointer the valuator path scrolled nothing. Patched to scroll on the
    # wheel buttons instead, one step a notch.
    else if p.name == "gpui" && p.version == "0.2.2" then
      drv.overrideAttrs (_: {
        patches = [ ./gpui-x11-wheel.patch ];
      })
    else
      drv;
  cargoVendorDir = craneLib.vendorCargoDeps {
    cargoLock = ./Cargo.lock;
    inherit overrideVendorCargoPackage;
  };

  common = {
    inherit src cargoVendorDir;
    pname = "control-panel";
    version = "0.1.0";
    cargoLock = ./Cargo.lock;
    cargoToml = ./Cargo.toml;
    postUnpack = ''
      cd $sourceRoot/control-panel
      sourceRoot="."
    '';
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

  # Built in three layers so a change only rebuilds its own layer:
  #   deps     GPUI and its ~700 crates; rebuilt only when Cargo.lock moves
  #   binary   src/ and panel.zsh, a few seconds on top of deps
  #   wrapper  this file's settings (repo, screen); no compiling at all
  deps = craneLib.buildDepsOnly common;
  binary = craneLib.buildPackage (common // { cargoArtifacts = deps; });

  desktopItem = makeDesktopItem {
    name = "control-panel";
    desktopName = "Control Panel";
    genericName = "Audio, Video and System";
    comment = "Headphones, JBL speaker, laptop speakers, meeting mode, mute, the laptop screen, wallpaper, rebuild, roll back and disk encryption";
    exec = "control-panel";
    icon = "audio-headphones";
    categories = [
      "Audio"
      "AudioVideo"
      "Settings"
    ];
    keywords = [
      "audio"
      "bluetooth"
      "headphones"
      "speaker"
      "jbl"
      "meeting"
      "mic"
      "bt"
      "screen"
      "monitor"
      "display"
      "laptop"
      "video"
      "nixos"
      "rebuild"
      "rollback"
      "easy boot"
      "disk encryption"
      "wallpaper"
      "background"
      "mute"
      "luks"
      "encryption"
      "system"
    ];
  };
in
stdenvNoCC.mkDerivation {
  pname = "control-panel";
  version = "0.1.0";
  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];

  # GPUI dlopens Vulkan, xcb and xkbcommon rather than linking them. The
  # system's own bin dirs go on PATH too — sudo is the setuid wrapper in
  # /run/wrappers/bin, and nix and git are the system's — because a launcher
  # can start this with a PATH that has neither.
  installPhase = ''
    mkdir -p $out/bin $out/share
    cp -r ${desktopItem}/share/applications $out/share/
    makeWrapper ${binary}/bin/control-panel $out/bin/control-panel \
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
          zsh
          bluez
          wireplumber
          pipewire
          jq
          coreutils
          gnused
          gnugrep
          util-linux
          systemd
          xrandr
          gawk
        ]
      } \
      --prefix PATH : /run/wrappers/bin:/run/current-system/sw/bin \
      --set PANEL_ASKPASS ${askpass} \
      ${
        lib.optionalString (
          internalOutput != null
        ) "--set PANEL_INTERNAL_OUTPUT ${lib.escapeShellArg internalOutput}"
      } \
      ${lib.optionalString (repo != null) "--set PANEL_REPO ${lib.escapeShellArg repo}"} \
      ${lib.optionalString (wallpapers != null) "--set PANEL_WALLPAPER_THUMBS ${thumbs}"}
  '';

  passthru = {
    inherit
      binary
      deps
      cargoVendorDir
      overrideVendorCargoPackage
      ;
  };

  meta = {
    description = "Control panel: audio devices, laptop screen, NixOS rebuild and disk encryption";
    mainProgram = "control-panel";
    platforms = lib.platforms.linux;
  };
}
