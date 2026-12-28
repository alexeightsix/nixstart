# speak TEXT..., or text on standard input: reads it aloud. Ctrl+C stops it.
# The engine runs with the network denied by macOS, and the sound file is deleted after.
if [[ $# -gt 0 ]]; then text=$*; else text=$(cat); fi

# Code blocks aren't read; of Markdown's links only the words are.
text=$(printf '%s\n' "$text" | /usr/bin/awk '/^[[:space:]]*```/ { code = !code; next } !code' |
  /usr/bin/sed -E 's/\[([^]]*)\]\([^)]*\)/\1/g; s/[`*|#]+/ /g')
[[ $text =~ [^[:space:]] ]] || { echo "speak: nothing to read" >&2; exit 1; }

umask 077
tmp=$(/usr/bin/mktemp -d)
trap '/bin/rm -rf "$tmp"' EXIT

/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' "$engine" \
  --pocket-lm-flow="$model/lm_flow.int8.onnx" \
  --pocket-lm-main="$model/lm_main.int8.onnx" \
  --pocket-encoder="$model/encoder.onnx" \
  --pocket-decoder="$model/decoder.int8.onnx" \
  --pocket-text-conditioner="$model/text_conditioner.onnx" \
  --pocket-vocab-json="$model/vocab.json" \
  --pocket-token-scores-json="$model/token_scores.json" \
  --reference-audio="$model/bria.wav" \
  --num-threads=2 \
  --output-filename="$tmp/speech.wav" \
  -- "$text" >"$tmp/log" 2>&1 || { cat "$tmp/log" >&2; exit 1; }
/usr/bin/afplay "$tmp/speech.wav"
