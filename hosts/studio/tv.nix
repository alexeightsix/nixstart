# The LG TV and the PS5: the `tv` command (packages/tv), and its apps for Tinycast.
{ lib, pkgs, ... }:
let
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
    ${lib.getExe pkgs.tv} "$TV_COMMAND" ||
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
    pkgs.tv
    tvOn
    (tvApp "TV Off" "off")
    (tvApp "Switch to Mac" "mac")
    (tvApp "Switch to PS5" "ps5")
    (tvApp "PS5 Off" "ps5-off")
    (tvApp "Mirror" "mirror")
    (tvApp "Monitor Only" "monitor")
  ];
}
