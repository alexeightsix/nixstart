# computer-use-linux: an MCP server that lets Claude Code see the screen and
# drive the mouse and keyboard (and read apps' accessibility trees). Built
# from source: the npm package downloads a prebuilt binary NixOS can't run.
{
  lib,
  rustPlatform,
  fetchFromGitHub,
  makeWrapper,
  glib,
  gsettings-desktop-schemas,
  xdotool,
  xprop,
  wmctrl,
  i3,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "computer-use-linux";
  version = "0.7.68";

  src = fetchFromGitHub {
    owner = "agent-sh";
    repo = "computer-use-linux";
    tag = "v${finalAttrs.version}";
    hash = "sha256-5jc1IKmGtpB+fTjuqKekRTtx1vAn7QjLw0hsokRsR3k=";
  };

  cargoHash = "sha256-L2A2ht0MidRCuadFJpOZwcZ6Hd/YennhkJE/Aao4rfw=";

  nativeBuildInputs = [ makeWrapper ];

  # Its tests drive a live desktop session.
  doCheck = false;

  # On i3 it lists and focuses windows with i3-msg and xprop, and types and
  # scrolls with xdotool (XTEST), and checks accessibility with gdbus and
  # gsettings; screenshots it takes itself.
  postInstall = ''
    wrapProgram $out/bin/computer-use-linux \
      --prefix PATH : ${
        lib.makeBinPath [
          glib
          xdotool
          xprop
          wmctrl
          i3
        ]
      } \
      --prefix XDG_DATA_DIRS : ${gsettings-desktop-schemas}/share/gsettings-schemas/${gsettings-desktop-schemas.name} \
      --set-default COMPUTER_USE_LINUX_INDICATOR_BIN $out/bin/computer-use-linux-indicator
  '';

  meta = {
    description = "Linux desktop control for AI agents over MCP";
    homepage = "https://github.com/agent-sh/computer-use-linux";
    license = lib.licenses.mit;
    mainProgram = "computer-use-linux";
    platforms = lib.platforms.linux;
  };
})
