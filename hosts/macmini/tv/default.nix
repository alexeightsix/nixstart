# The LG TV and the PS5: the `tv` command, and its apps for Tinycast.
{ lib, pkgs, ... }:
let
  # `tv on`, `tv off`, `tv hdmi1`: the LG TV, over the network (tv.py). HDMI
  # alone can't do it, since macOS has no way to send the TV commands over the cable.
  tvScreen = pkgs.runCommandCC "tv-screen" { } ''
    mkdir -p $out/bin
    $CC -Wall -framework ApplicationServices ${./tv-screen.c} -o $out/bin/tv-screen
  '';
  playactor = pkgs.callPackage ./playactor.nix { };
  # The link is a key to the PS5, in ~/.config/playactor, readable by you only and
  # never in the repo. tv.py does the waking.
  tv = pkgs.writeShellScriptBin "tv" ''
    ps5() {
      umask 077
      ${lib.getExe playactor} "$@" --ps5 --timeout 10000
    }
    case "$1" in
      ps5-link) ps5 login; exit ;;
      ps5-off)
        # For a while after it starts, the PS5 refuses.
        for _ in 1 2 3 4 5; do
          ps5 standby --no-auth && exit
          sleep 4
        done
        exit 1
        ;;
      monitor) exec ${tvScreen}/bin/tv-screen off ;;
      mac) ${tvScreen}/bin/tv-screen on ;;
      mirror) ${tvScreen}/bin/tv-screen mirror || exit 1 ;;
    esac
    exec ${pkgs.python3.withPackages (p: [ p.aiowebostv ])}/bin/python3 ${./tv.py} "$@"
  '';

  # An app for Tinycast, which lists apps, that runs a script. Compiled, since macOS
  # only offers a real program access to the home network.
  app =
    name: id: script:
    pkgs.runCommandCC "tv-app-${id}" { } ''
      app="$out/Applications/${name}.app/Contents"
      mkdir -p "$app/MacOS"
      cp ${
        pkgs.writeText "Info.plist" (
          lib.generators.toPlist { escape = true; } {
            CFBundleName = name;
            CFBundleIdentifier = "org.nixstart.tv-${id}";
            CFBundleExecutable = "tv";
            CFBundlePackageType = "APPL";
            CFBundleShortVersionString = "1.0";
            LSUIElement = true;
            NSLocalNetworkUsageDescription = "Controls the TV and the PS5.";
          }
        )
      } "$app/Info.plist"
      $CC -x c - -o "$app/MacOS/tv" <<'EOF'
      #include <stdlib.h>
      int main(int argc, char **argv) {
        if (argc > 1) setenv("TV_COMMAND", argv[1], 1);
        return system("${pkgs.writeShellScript "tv-${id}" script}") != 0;
      }
      EOF
    '';

  # macOS allows the home network per app, so only this one uses it and the others
  # go through it. It says so if the TV doesn't answer.
  tvOn = app "TV On" "on" ''
    case "''${TV_COMMAND:=on}" in
      ps5) what="The TV or the PS5" ;;
      ps5-off) what="The PS5" ;;
      *) what="The TV" ;;
    esac
    ${tv}/bin/tv "$TV_COMMAND" ||
      /usr/bin/osascript -e "display notification \"$what did not answer.\" with title \"TV\""
  '';
  tvApp =
    name: command:
    app name command ''
      exec /usr/bin/open -gn "/Applications/Nix Apps/TV On.app" --args ${command}
    '';
in
{
  environment.systemPackages = [
    tv
    tvOn
    (tvApp "TV Off" "off")
    (tvApp "Switch to Mac" "mac")
    (tvApp "Switch to PS5" "ps5")
    (tvApp "PS5 Off" "ps5-off")
    (tvApp "Mirror" "mirror")
    (tvApp "Monitor Only" "monitor")
  ];
}
