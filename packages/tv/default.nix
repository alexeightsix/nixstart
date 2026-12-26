# tv: the LG TV and the PS5, over the home network, on the Mac and Linux. HDMI alone
# can't do it: neither can send the TV commands over the cable. On Linux it brings
# its launcher entries; the Mac's are in hosts/studio/tv.nix.
{
  lib,
  stdenv,
  callPackage,
  runCommandCC,
  writeShellScript,
  writeShellScriptBin,
  makeDesktopItem,
  symlinkJoin,
  python3,
  libnotify,
}:
let
  inherit (stdenv.hostPlatform) isDarwin;

  # Using the TV as a screen of the Mac. On Linux home/desktop/display/dock.nix
  # lays out the screens.
  tvScreen = runCommandCC "tv-screen" { } ''
    mkdir -p $out/bin
    $CC -Wall -framework ApplicationServices ${./tv-screen.c} -o $out/bin/tv-screen
  '';
  screens =
    if isDarwin then
      ''
        monitor) exec ${tvScreen}/bin/tv-screen off ;;
        mac | here)
          # A TV that is off may not show up as a screen until it is awake.
          if ! ${tvScreen}/bin/tv-screen on 2>/dev/null; then
            control on || exit 1
            for _ in 1 2 3 4 5 6 7 8 9 10; do
              ${tvScreen}/bin/tv-screen on 2>/dev/null && break
              sleep 1
            done
            ${tvScreen}/bin/tv-screen on || exit 1
          fi
          ;;
        mirror) ${tvScreen}/bin/tv-screen mirror || exit 1 ;;
      ''
    else
      ''
        monitor | mirror) echo "tv $1 is only for the Mac." >&2; exit 2 ;;
      '';

  playactor = callPackage ./playactor.nix { };

  # The link is a key to the PS5, in ~/.config/playactor, readable by you only and
  # never in the repo. tv.py does the waking.
  tv = writeShellScriptBin "tv" ''
    ps5() {
      umask 077
      ${lib.getExe playactor} "$@" --ps5 --timeout 10000
    }
    control() {
      ${python3.withPackages (p: [ p.aiowebostv ])}/bin/python3 ${./tv.py} "$@"
    }
    case "''${1:-}" in
      ps5-link) ps5 login; exit ;;
      ps5-off)
        # For a while after it starts, the PS5 refuses.
        for _ in 1 2 3 4 5; do
          ps5 standby --no-auth && exit
          sleep 4
        done
        exit 1
        ;;
      ${screens}
    esac
    control "$@"
  '';

  # From the launcher nobody sees the output, so a failure is a notification.
  launch = writeShellScript "tv-launch" ''
    out=$(${lib.getExe tv} "$1" 2>&1) ||
      ${lib.getExe libnotify} -a TV TV "$(tail -n 3 <<<"''${out:-It did not answer.}")"
  '';
  entry =
    command: desktopName: icon: keywords:
    makeDesktopItem {
      name = "tv-${command}";
      inherit desktopName icon;
      exec = "${launch} ${command}";
      categories = [ "Utility" ];
      keywords = [ "tv" ] ++ keywords;
    };
in
if isDarwin then
  tv
else
  symlinkJoin {
    name = "tv";
    paths = [
      tv
      (entry "on" "TV On" "video-display" [ "lg" ])
      (entry "off" "TV Off" "video-display" [ "lg" ])
      (entry "here" "Switch to Laptop" "video-display" [ "hdmi" ])
      (entry "ps5" "Switch to PS5" "input-gaming" [ "playstation" ])
      (entry "ps5-off" "PS5 Off" "input-gaming" [ "playstation" ])
    ];
    meta.mainProgram = "tv";
  }
