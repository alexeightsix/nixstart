# Disbar hides macOS's System & App Protection Override indicator in the menu bar.
# The developer's own notarized app, unchanged. To update: version and hash.
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "disbar";
  version = "1.7.2";

  src = fetchurl {
    url = "https://github.com/stuible/disbar/releases/download/v${finalAttrs.version}/Disbar-${finalAttrs.version}.zip";
    hash = "sha256-veXbmXsHDJHickC35pfiDUgWKpLbjUqfIePcB0NJJxk=";
  };

  nativeBuildInputs = [ unzip ];
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    mkdir -p $out/Applications
    cp -R Disbar.app $out/Applications/
    runHook postInstall
  '';
  dontFixup = true; # any change breaks its signature

  meta = {
    description = "Hides the macOS Protection Override indicator";
    homepage = "https://github.com/stuible/disbar";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "aarch64-darwin" ];
  };
})
