# Rex Rune, the unofficial open-source (MIT) Linux client for Rex, until
# Superlogical ships its own. Upstream's flake builds Rust and Zig from source
# with no binary cache, so this is the prebuilt release tarball, pinned.
# Version and hash from SHA256SUMS on https://github.com/shuv1337/rex-rune/releases.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  fontconfig,
  libxkbcommon,
  wayland,
  libGL,
  vulkan-loader,
  libx11,
  libxcursor,
  libxi,
  libxrandr,
}:
let
  # dlopen'd, so autoPatchelfHook cannot see them: the same list upstream's
  # nix/package.nix adds to the rpath.
  runtimeLibraries = [
    (lib.getLib fontconfig) # its default output is bin, without libfontconfig.so
    libxkbcommon
    wayland
    libGL
    vulkan-loader
    libx11
    libxcursor
    libxi
    libxrandr
  ];
in
stdenv.mkDerivation rec {
  pname = "rex-rune";
  version = "0.23.1";

  src = fetchurl {
    url = "https://github.com/shuv1337/rex-rune/releases/download/v${version}/rex-rune-${version}-x86_64-linux-gnu.tar.gz";
    sha256 = "a8b8befd8c0334e14b1527001b8551290e1267f3530294412a4f2d98fa7b0c3c";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    install -Dm755 bin/rex-rune $out/bin/rex-rune
    install -Dm644 resources/dev.shuv.rex-rune.desktop $out/share/applications/dev.shuv.rex-rune.desktop
    for size in 32 128 256; do
      install -Dm644 resources/icons/''${size}x''${size}/apps/dev.shuv.rex-rune.png \
        $out/share/icons/hicolor/''${size}x''${size}/apps/dev.shuv.rex-rune.png
    done
    runHook postInstall
  '';

  # autoPatchelfHook rewrites the rpath last, so a patchelf --add-rpath of
  # these would be lost; it keeps runtimeDependencies.
  runtimeDependencies = runtimeLibraries;

  meta = {
    description = "Unofficial native Linux client for the Rex terminal multiplexer";
    homepage = "https://github.com/shuv1337/rex-rune";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "rex-rune";
  };
}
