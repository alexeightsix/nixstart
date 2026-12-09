# Claude Desktop, from Anthropic's official Linux beta.
#
# Upstream ships it only as a .deb in its apt repository
# (https://code.claude.com/docs/en/desktop-linux), so this unpacks that .deb
# and patches the bundled Electron, the same way nixpkgs packages slack.
# Version and hash come from
# https://downloads.claude.ai/claude-desktop/apt/stable/dists/stable/main/binary-amd64/Packages
# (its SHA256 field is the hex form of `hash`).
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  glib,
  gtk3,
  libdrm,
  libgbm,
  libGL,
  libnotify,
  libpulseaudio,
  libsecret,
  libuuid,
  libxkbcommon,
  libappindicator-gtk3,
  nspr,
  nss,
  pango,
  pipewire,
  systemd,
  xdg-utils,
  libx11,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxrandr,
  libxtst,
  libxcb,
  libxshmfence,
  libseccomp,
  libcap_ng,
}:
stdenv.mkDerivation rec {
  pname = "claude-desktop";
  version = "18.19841.1";

  src = fetchurl {
    url = "https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${version}_amd64.deb";
    sha256 = "e286a4897154b8703ff3ff82cba09a40cf9ec8a8097064b06a15cea9f4e24959";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gtk3
    libdrm
    libgbm
    libnotify
    libsecret
    libuuid
    libxkbcommon
    nspr
    nss
    pango
    pipewire
    stdenv.cc.cc.lib
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxtst
    libxcb
    libxshmfence
    # virtiofsd, for the Cowork VM.
    libseccomp
    libcap_ng
  ];

  # dlopen'd by Electron, so autoPatchelfHook cannot see them.
  runtimeDependencies = [
    (lib.getLib systemd)
    libGL
    libnotify
    libpulseaudio
    libappindicator-gtk3
  ];

  # Driver stubs Anthropic ships for the Cowork VM; they link against the
  # vendor GPU stacks, which only exist on a machine that has that GPU.
  autoPatchelfIgnoreMissingDeps = [
    "libnvidia-*"
    "libGLX_nvidia.so.0"
  ];

  # chrome-sandbox is setuid in the .deb, which the build sandbox refuses.
  unpackPhase = "dpkg-deb --fsys-tarfile $src | tar -x --no-same-permissions --no-same-owner";

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/lib
    cp -r usr/lib/claude-desktop $out/lib/
    cp -r usr/share $out/
    makeWrapper $out/lib/claude-desktop/claude-desktop $out/bin/claude-desktop \
      --prefix PATH : ${lib.makeBinPath [ xdg-utils ]}
    runHook postInstall
  '';

  meta = {
    description = "Claude desktop app (official Linux beta)";
    homepage = "https://claude.com/download";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "claude-desktop";
  };
}
