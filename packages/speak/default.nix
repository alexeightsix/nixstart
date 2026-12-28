# `speak`: reads text aloud on this Mac, offline (speak.sh). The engine is sherpa-onnx's own
# build (Apache-2.0): nixpkgs' is in no cache and compiles ONNX Runtime. The voice model is
# Kyutai's Pocket TTS, English (CC BY 4.0). Kokoro in this engine skips digits and unknown words.
{
  lib,
  stdenvNoCC,
  fetchurl,
  writeShellApplication,
}:
let
  releases = "https://github.com/k2-fsa/sherpa-onnx/releases/download";

  engine = stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "sherpa-onnx-bin";
    version = "2.0.4";
    src = fetchurl {
      url = "${releases}/v${finalAttrs.version}/sherpa-onnx-v${finalAttrs.version}-osx-arm64-shared.tar.bz2";
      hash = "sha256-yQdk+mCxqd805n4ncKQdH1Xn5BLA+KOM9DQVtauOAo4=";
    };
    # The program looks for its libraries beside itself.
    installPhase = ''
      mkdir -p $out/libexec
      cp bin/sherpa-onnx-offline-tts lib/*.dylib $out/libexec/
    '';
    dontFixup = true; # any change breaks its signature
    meta = {
      homepage = "https://github.com/k2-fsa/sherpa-onnx";
      license = lib.licenses.asl20;
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      platforms = [ "aarch64-darwin" ];
    };
  });

  model = stdenvNoCC.mkDerivation {
    pname = "pocket-tts-int8";
    version = "2026-01-26";
    src = fetchurl {
      url = "${releases}/tts-models/sherpa-onnx-pocket-tts-int8-2026-01-26.tar.bz2";
      hash = "sha256-9Np8e9Rl97keiRkUh/6QUEOWpR1vC8+U0Hh2M+JlcpM=";
    };
    installPhase = ''
      mkdir $out
      cp *.onnx *.json LICENSE test_wavs/bria.wav $out/
    '';
    dontFixup = true;
    meta = {
      homepage = "https://huggingface.co/kyutai/pocket-tts";
      license = lib.licenses.cc-by-40;
    };
  };
in
writeShellApplication {
  name = "speak";
  text = ''
    engine=${engine}/libexec/sherpa-onnx-offline-tts
    model=${model}
    ${builtins.readFile ./speak.sh}
  '';
  meta = {
    description = "Read text aloud on this Mac, offline";
    platforms = [ "aarch64-darwin" ];
  };
}
