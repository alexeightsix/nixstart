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
  # go through it. Nobody sees its output, so a failure is a notification.
  tvOn = app "TV On" "on" ''
    out=$(${lib.getExe pkgs.tv} "''${TV_COMMAND:=on}" 2>&1) && exit
    out=$(tail -n 1 <<<"$out")
    /usr/bin/osascript - "tv $TV_COMMAND failed" "''${out:-It did not answer.}" <<'END'
    on run argv
      display notification (item 2 of argv) with title (item 1 of argv)
    end run
    END
    exit 1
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
