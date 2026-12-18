// Writes down what was said: loads the model, then reads 16 kHz mono s16 sound
// from stdin to its end and prints the text. Started when the mic opens, so
// the model loads while the user talks; the sound is never in a file.
#include <sherpa-onnx/c-api/c-api.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  char path[4][4096];
  const char *names[4] = {"encoder.int8.onnx", "decoder.int8.onnx", "joiner.int8.onnx", "tokens.txt"};
  for (int i = 0; i < 4; i++) snprintf(path[i], sizeof path[i], "%s/%s", argv[1], names[i]);

  SherpaOnnxOfflineRecognizerConfig config;
  memset(&config, 0, sizeof config);
  config.feat_config.sample_rate = 16000;
  config.feat_config.feature_dim = 80;
  config.model_config.transducer.encoder = path[0];
  config.model_config.transducer.decoder = path[1];
  config.model_config.transducer.joiner = path[2];
  config.model_config.tokens = path[3];
  config.model_config.num_threads = 4;
  config.model_config.provider = "cpu";
  config.model_config.model_type = "nemo_transducer";
  config.decoding_method = "greedy_search";
  const SherpaOnnxOfflineRecognizer *recognizer = SherpaOnnxCreateOfflineRecognizer(&config);
  if (!recognizer) return 1;

  size_t n = 0, room = 1 << 20;
  int16_t *in = malloc(room * sizeof *in);
  while (in) {
    n += fread(in + n, sizeof *in, room - n, stdin);
    if (n < room) break;
    room *= 2;
    int16_t *more = realloc(in, room * sizeof *in);
    if (!more) free(in);
    in = more;
  }
  float *samples = in ? malloc((n + 1) * sizeof *samples) : NULL;
  if (!samples) return 1;
  for (size_t i = 0; i < n; i++) samples[i] = in[i] / 32768.0f;

  const SherpaOnnxOfflineStream *stream = SherpaOnnxCreateOfflineStream(recognizer);
  SherpaOnnxAcceptWaveformOffline(stream, 16000, samples, (int32_t)n);
  SherpaOnnxDecodeOfflineStream(recognizer, stream);
  const SherpaOnnxOfflineRecognizerResult *result = SherpaOnnxGetOfflineStreamResult(stream);
  if (!result) return 1;
  puts(result->text);
  return 0;
}
