# OpenCode Desktop, the native rewrite (2.6, no more Electron), from its
# GitHub release AppImage. nixpkgs' opencode-desktop is still the Electron
# 2.5 one; this overrides it. Hash: the release asset's sha256 digest
# (`gh release view v<version> -R anomalyco/opencode --json assets`), in SRI form.
{
  lib,
  appimageTools,
  fetchurl,
}:
let
  pname = "opencode-desktop";
  version = "2.6.1";
  src = fetchurl {
    url = "https://github.com/anomalyco/opencode/releases/download/v${version}/opencode-desktop-linux-x86_64.AppImage";
    hash = "sha256-wu0a4SNtoSCHow3BTHuMgLz53tS36AfIKyv51yzhTQM=";
  };
  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # Its own .desktop file and icons, pointed at the wrapper.
  extraInstallCommands = ''
    for f in ${contents}/*.desktop; do
      install -Dm644 "$f" "$out/share/applications/$(basename "$f")"
      sed -i -E "s|^Exec=[^ ]*|Exec=${pname}|" "$out/share/applications/$(basename "$f")"
    done
    if [ -d ${contents}/usr/share/icons ]; then
      cp -r ${contents}/usr/share/icons $out/share/
    fi
  '';

  meta = {
    description = "OpenCode Desktop, the native app";
    homepage = "https://github.com/anomalyco/opencode";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
  };
}
