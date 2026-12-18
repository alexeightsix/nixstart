# The drawer's voice, all on this machine: `speak <port> [en|fr|it]`, a server
# that reads text aloud in English (the default), French or Italian (Kyutai's
# Pocket TTS, MIT; in every voice it publishes, voices.nix, "alba" the default), and
# `listen`, which writes down what the mic heard (Moondream's Parakeet Ultra,
# CC-BY-4.0, on sherpa-onnx). The models are fixed here, so nothing is ever
# downloaded, or sent, while it runs.
{
  lib,
  stdenv,
  fetchurl,
  fetchzip,
  runCommand,
  writeShellScript,
  linkFarm,
  pocket-tts,
  sherpa-onnx,
  util-linux,
}:
let
  kyutai =
    lang: rev: path: sha256:
    fetchurl {
      url = "https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/resolve/${rev}/languages/${lang}/${path}";
      inherit sha256;
    };

  published = import ./voices.nix;

  # A language's model, tokenizer and voices (a folder of `<name>.safetensors`),
  # and its own config with those files in place of downloads.
  language =
    lang: model: tokenizerRev: hash:
    let
      weights = kyutai lang model "model.safetensors" hash.weights;
      tokenizer = kyutai lang tokenizerRev "tokenizer.json" hash.tokenizer;
    in
    {
      voices = linkFarm "pocket-tts-${lang}-voices" (
        lib.mapAttrs' (
          name: sha256: lib.nameValuePair "${name}.safetensors" (kyutai lang published.rev "embeddings/${name}.safetensors" sha256)
        ) published.${lang}
      );
      config = runCommand "pocket-tts-${lang}.yaml" { } ''
        sed -E 's#^weights_path: .*#weights_path: ${weights}#; s#^( *tokenizer_path:) .*#\1 ${tokenizer}#' \
          ${pocket-tts}/lib/python*/site-packages/pocket_tts/config/${lang}.yaml > $out
        grep -q '^weights_path: /nix' $out && grep -q 'tokenizer_path: /nix' $out
      '';
    };
  languages = {
    en = language "english" "a7056f505a4a8ca72d8b5fb1440071d6f1a35739" "00eac05ed3d16bdc3f6b5d598874019c34a89214" {
      weights = "4c56cbd171c63e8a26ea61f5d48b8a0cd8f3c51f4652c0ab9a19bfcced8c931d";
      tokenizer = "f498428e1eafee50492f7be13dc9bfafcfc12e508cd0eb1b01c92ecd5d8c6687";
    };
    fr = language "french" "1e08e6a23401048648a9fdcfde2f89348215c2a7" "8843db76457a91db32077edf8dfcd1c0e3e755fd" {
      weights = "56366cfed6c25bfcd3bf4c61e66e06efaf52e78a5d06e1dcade1c588495bc699";
      tokenizer = "6211acffe9cb95172f71f0051f18e26ea305b2b32ea00b331ee976551c70887f";
    };
    it = language "italian" "1e08e6a23401048648a9fdcfde2f89348215c2a7" "4e1e0a3e611c51c0b4ed8174fc10f32a54644303" {
      weights = "16365c43eaabee9b222cd414d6a48f0976b4800a21fe5d55253f645eff7eeb1f";
      tokenizer = "4bc1c0d4d54f9480183e94c94cfabf74fd89b0912537d4ef607d1982c4a381ec";
    };
  };

  parakeet = fetchzip {
    url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-ultra-int8.tar.bz2";
    hash = "sha256-pxl2DxW/PYBQ9pcfV7AzDwM6wpZQZKl64XWdp06uNQg=";
  };
  listen = stdenv.mkDerivation {
    name = "drawer-listen";
    dontUnpack = true;
    buildInputs = [ sherpa-onnx ];
    installPhase = "$CC -O2 -Wall -Werror ${./listen.c} -lsherpa-onnx-c-api -Wl,-rpath,${sherpa-onnx}/lib -o $out";
  };
in
linkFarm "drawer-voice" {
  # `speak <port> [language] [voice]`; it ends with the drawer, also when the drawer is killed.
  speak = writeShellScript "drawer-speak" ''
    export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1
    case "''${2:-en}" in
    ${lib.concatStrings (lib.mapAttrsToList (code: l: "${code}) config=${l.config} voices=${l.voices} ;;\n") languages)}
    *) echo "speak: no language '$2' (en, fr, it)" >&2; exit 2 ;;
    esac
    voice="$voices/''${3:-alba}.safetensors"
    [ -e "$voice" ] || { echo "speak: no voice '$3'" >&2; exit 2; }
    exec ${util-linux}/bin/setpriv --pdeathsig TERM ${lib.getExe pocket-tts} serve --quantize \
      --host 127.0.0.1 --port "$1" --config "$config" --default-voice "$voice"
  '';
  listen = writeShellScript "drawer-listen" "exec ${util-linux}/bin/setpriv --pdeathsig TERM ${listen} ${parakeet}";
}
