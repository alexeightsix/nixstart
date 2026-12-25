# Neural Amp Modeler for macOS: the AU and VST3 plug-ins and the standalone
# app, unpacked from the release's installer. Homebrew has no cask for it, and
# the installer itself is unsigned. hosts/macmini/audio.nix puts them in place.
{
  lib,
  stdenvNoCC,
  fetchurl,
  _7zz,
  cpio,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "neural-amp-modeler";
  version = "0.8.2";

  src = fetchurl {
    url = "https://github.com/sdatkinson/NeuralAmpModelerPlugin/releases/download/v${finalAttrs.version}/NeuralAmpModeler-v${finalAttrs.version}-mac.dmg";
    sha256 = "bca252765cd60822a925d63f067b683d8ed0bdfef75dfb29cad6649972f484d2";
  };

  nativeBuildInputs = [
    _7zz
    cpio
  ];

  unpackPhase = ''
    runHook preUnpack
    7zz x -y -odmg "$src" >/dev/null || true
    pkg=$(find dmg -name '*Installer.pkg' -type f | head -1)
    [ -n "$pkg" ]
    7zz x -y -opkg "$pkg" >/dev/null
    runHook postUnpack
  '';

  # Leave the binaries as released: stripping would break their signatures.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    for part in VST3 AU APP; do
      mkdir -p "$out/$part"
      (cd "$out/$part" && gunzip -c "$NIX_BUILD_TOP/pkg/NeuralAmpModeler_$part.pkg/Payload" | cpio -idm)
    done
    find "$out" -name '._*' -delete
    test -d "$out/VST3/NeuralAmpModeler.vst3"
    runHook postInstall
  '';

  meta = {
    description = "Guitar amp and pedal capture player";
    homepage = "https://www.neuralampmodeler.com";
    license = lib.licenses.mit;
    platforms = lib.platforms.darwin;
  };
})
