# saved-text: a text kept in the system's keyring, never in the repo, for scripts
# to use and to type into the app in front. The same command on the Mac (login
# keychain) and Linux (GNOME keyring, X11).
{
  lib,
  stdenv,
  runCommandCC,
  writeShellApplication,
  libsecret,
  xdotool,
}:
let
  inherit (stdenv.hostPlatform) isDarwin;
  item = "nixstart-saved-text";

  typeStdin = runCommandCC "type-stdin" { } ''
    mkdir -p $out/bin
    $CC -Wall -framework ApplicationServices ${./type.c} -o $out/bin/type-stdin
  '';
in
writeShellApplication {
  name = "saved-text";
  runtimeInputs = lib.optionals (!isDarwin) [
    libsecret
    xdotool
  ];
  text =
    (
      if isDarwin then
        ''
          store() { /usr/bin/security add-generic-password -U -a "$USER" -s ${item} -w; }
          load() { /usr/bin/security find-generic-password -a "$USER" -s ${item} -w 2>/dev/null; }
          type_it() { ${typeStdin}/bin/type-stdin; }
          say() { /usr/bin/osascript -e "display notification \"$1\" with title \"Saved text\""; }
        ''
      else
        ''
          store() { secret-tool store --label="Saved text" service ${item}; }
          load() { secret-tool lookup service ${item}; }
          type_it() { xdotool type --clearmodifiers --file -; }
          say() { echo "$1" >&2; }
        ''
    )
    + ''

      case "''${1:-}" in
        set)
          echo "Nothing shows while you type."
          store
          echo "Saved."
          ;;
        print)
          text=$(load) && [[ -n $text ]] || { echo "Nothing saved. Run: saved-text set" >&2; exit 1; }
          printf '%s' "$text"
          ;;
        type)
          text=$(load) && [[ -n $text ]] || { say "Nothing saved. Run: saved-text set"; exit 1; }
          printf '%s' "$text" | type_it || { say "Could not type it."; exit 1; }
          ;;
        test)
          echo "Double-tap End here, then press Enter."
          IFS= read -rs typed
          if [[ -n $typed && $typed == "$(load)" ]]; then
            echo "It works."
          else
            echo "It didn't arrive as saved (''${#typed} characters came in)."
            exit 1
          fi
          ;;
        *)
          echo "usage: saved-text set | type | print | test"
          echo "  set    save it, typed twice and never shown"
          echo "  type   type it into the app in front"
          echo "  print  give it to another program: saved-text print | ..."
          echo "  test   check double-tap End"
          exit 2
          ;;
      esac
    '';
}
