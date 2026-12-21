# Tern, Stencil's terminal workspace (https://stencil.so/tern).
#
# Upstream only ships `curl -fsSL https://stencil.so/tern.sh | sh`, which
# unpacks the release tarball into ~/.local/share/tern/build and links
# ~/.local/bin/tern. This is the same tarball, pinned. Version, build id and
# sha256 come from
# https://build.stencil.so/api/products/tern/latest/linux-x86_64?channel=stable
#
# The launcher entry and icons are Tern's own, made at build time by
# `tern register` into $out/share. Tern registers again at each launch, into
# ~/.local/share under the same desktop file ids, so the launcher shows one
# Tern either way. Its entries run the binary itself, not a wrapper, so the
# libraries it dlopens are on its RPATH rather than LD_LIBRARY_PATH. Its
# self-update cannot replace a store path; bump the pin here instead.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  alsa-lib,
  libGL,
  libpulseaudio,
  libxcb,
  libxkbcommon,
  linux-pam,
  vulkan-loader,
  wayland,
}:
stdenv.mkDerivation rec {
  pname = "tern";
  version = "1.0.1";
  build = "20261220-234644-5803524";

  src = fetchurl {
    url = "https://build.stencil.so/d/tern/${build}/Tern-${version}-linux-x86_64.tar.gz";
    hash = "sha256-qfRVenGzHYBBJRl0kqe/fIhLm3tZ7EF+lfrjcYFf23E=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  # Graphics, audio, input and PAM are dlopen'd rather than linked, so
  # autoPatchelfHook cannot see them; it adds these to the RPATH.
  runtimeDependencies = [
    alsa-lib
    libGL
    libpulseaudio
    libxcb
    libxkbcommon
    linux-pam
    vulkan-loader
    wayland
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 tern $out/bin/tern
    install -Dm644 LICENSE THIRD-PARTY-NOTICES.txt -t $out/share/doc/tern
    runHook postInstall
  '';

  # The binary is patched here, by hand, because register has to run after
  # the patch and the hook's own run comes after postFixup. Its handler
  # choices (mimeapps.list) and xfce's helper are left out: Tern sets those
  # itself at first launch.
  dontAutoPatchelf = true;
  postFixup = ''
    autoPatchelf $out
    HOME=$TMPDIR XDG_CONFIG_HOME=$TMPDIR/config XDG_DATA_HOME=$out/share \
      $out/bin/tern register > /dev/null
    rm -rf $out/share/xfce4
    test -f $out/share/applications/so.stencil.tern.desktop
  '';

  meta = {
    description = "Rust-native terminal workspace with persistent sessions";
    homepage = "https://stencil.so/tern";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "tern";
  };
}
