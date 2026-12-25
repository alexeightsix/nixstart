# `midi-volume`: a MIDI knob as the Mac's volume (hosts/macmini/audio.nix).
{ lib, stdenv }:
stdenv.mkDerivation {
  pname = "midi-volume";
  version = "1.0";
  src = ./midi-volume.c;
  dontUnpack = true;

  buildPhase = ''
    $CC -O2 -Wall -Wno-deprecated-declarations $src -o midi-volume \
      -framework CoreMIDI -framework CoreAudio -framework AudioToolbox -framework CoreFoundation
  '';
  installPhase = ''
    install -Dm755 midi-volume $out/bin/midi-volume
  '';

  meta = {
    description = "Use a MIDI knob as the Mac's volume";
    mainProgram = "midi-volume";
    platforms = lib.platforms.darwin;
  };
}
