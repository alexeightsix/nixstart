# RustyFiles, a fast file manager. The developer's own notarized Mac app (a beta),
# unchanged. To update: version and hash.
{
  lib,
  stdenvNoCC,
  fetchurl,
  _7zz,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "rustyfiles";
  version = "1.3.4";

  src = fetchurl {
    url = "https://github.com/gelenmedya/rustyfiles/releases/download/v${finalAttrs.version}/rustyfiles-mac.dmg";
    sha256 = "53723c429843a433a4ba940f0282abd8b95d4b453569b8284f48bd0bbb96d9d1";
  };

  nativeBuildInputs = [ _7zz ];
  sourceRoot = ".";
  unpackPhase = ''
    runHook preUnpack
    7zz x -snld -xr'!*:com.apple.*' "$src"
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/Applications
    cp -R "$(find . -name rustyfiles.app -type d -prune | head -1)" $out/Applications/
    runHook postInstall
  '';
  dontFixup = true; # any change breaks its signature

  meta = {
    description = "Fast file manager with tabs, dual panes and previews";
    homepage = "https://github.com/gelenmedya/rustyfiles";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "aarch64-darwin" ];
  };
})
