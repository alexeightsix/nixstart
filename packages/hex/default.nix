# Hex, from upstream's prebuilt Linux binary rather than its flake's source
# build: compiling it took 30+ minutes on every `nix flake update` that moved
# nixpkgs, though Hex itself had not changed. This only downloads, and changes
# only when the version below does.
#
# The binary's libraries are patched in (autoPatchelf), so it runs on this
# system's glibc and finds this system's Vulkan driver. What Hex dlopens, and
# its environment, are as upstream's nix/package.nix sets them. The desktop
# entry and icons come from the flake's source (`src`), only read, not built.
#
# To update: the version, and the sha256 GitHub lists for hex-<v>-linux-x64:
#   gh release view v<v> -R anomalyco/hex --json assets \
#     -q '.assets[] | select(.name|endswith("linux-x64")) | .digest'
{
  lib,
  stdenv,
  fetchurl,
  src,
  autoPatchelfHook,
  makeWrapper,
  symlinkJoin,
  openssl,
  libxkbcommon,
  vulkan-loader,
  alsa-lib,
  alsa-plugins,
  wayland,
  fontconfig,
  libxcb,
  libx11,
  libxcursor,
  libxi,
  pipewire,
  libva,
  curl,
  wl-clipboard,
  wtype,
  ffmpeg-headless,
}:

let
  # Loaded with dlopen, so no DT_NEEDED entry finds them (upstream's list).
  dlopened = [
    vulkan-loader
    alsa-lib
    wayland
    libxkbcommon
    fontconfig
    libxcb
    libx11
    libxcursor
    libxi
    pipewire
    libva
  ];
  alsaPlugins = symlinkJoin {
    name = "hex-alsa-plugins";
    paths = [
      "${pipewire}/lib/alsa-lib"
      "${alsa-plugins}/lib/alsa-lib"
    ];
  };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "hex";
  version = "3.9.1";

  release = fetchurl {
    url = "https://github.com/anomalyco/hex/releases/download/v${finalAttrs.version}/hex-${finalAttrs.version}-linux-x64";
    hash = "sha256:c954afdfa9cc596fe56c4b8cd4f7c48a72544ff62c453c1ab85669a2d8a5889e";
  };

  dontUnpack = true;
  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    openssl
    libxkbcommon
    vulkan-loader
    alsa-lib
    stdenv.cc.cc.lib
  ];
  runtimeDependencies = dlopened;

  installPhase = ''
    runHook preInstall
    install -Dm755 $release $out/bin/hex
    install -Dm644 ${src}/packaging/anomaly.hex.desktop $out/share/applications/anomaly.hex.desktop
    substituteInPlace $out/share/applications/anomaly.hex.desktop \
      --replace-fail '@HEX_BIN@' "$out/bin/hex"
    mkdir -p $out/share/icons
    cp -R ${src}/packaging/linux/icons/hicolor $out/share/icons/hicolor
    runHook postInstall
  '';

  postFixup = ''
    wrapProgram $out/bin/hex \
      --prefix PATH : ${
        lib.makeBinPath [
          curl
          wl-clipboard
          wtype
          ffmpeg-headless
        ]
      } \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened} \
      --set ALSA_PLUGIN_DIR ${alsaPlugins}
  '';

  meta = {
    description = "Local-first voice dictation (Linux beta), upstream's binary";
    homepage = "https://github.com/anomalyco/hex";
    license = lib.licenses.mit;
    mainProgram = "hex";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
