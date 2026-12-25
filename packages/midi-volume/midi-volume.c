// midi-volume <device name> <CC number> [--print]: a MIDI knob as the Mac's volume.
//
// Follows how far the knob turns, not where it points, so the first touch never
// makes the volume jump. At either end an endless knob keeps sending 0 or 127,
// which counts as one more step. --print shows every CC instead of acting on it.
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreMIDI/CoreMIDI.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *wanted;
static int cc, print_only, last = -1;
static MIDIPortRef port;

static AudioObjectPropertyAddress addr(AudioObjectPropertySelector s, AudioObjectPropertyScope c) {
  return (AudioObjectPropertyAddress){s, c, kAudioObjectPropertyElementMain};
}

static void nudge(float by) {
  AudioDeviceID dev = 0;
  UInt32 size = sizeof dev;
  AudioObjectPropertyAddress a =
      addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal);
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &dev)) return;

  Float32 vol = 0;
  size = sizeof vol;
  a = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput);
  if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &size, &vol)) return;
  vol += by;
  if (vol < 0) vol = 0;
  if (vol > 1) vol = 1;
  AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof vol, &vol);
}

static void on_cc(int number, int value) {
  if (print_only) {
    printf("CC %d = %d\n", number, value);
    fflush(stdout);
    return;
  }
  if (number != cc) return;
  int step = last < 0 ? 0 : value - last;
  if (last == value && value == 127) step = 1;
  if (last == value && value == 0) step = -1;
  last = value;
  if (step) nudge(step / 127.0f);
}

static void on_midi(const MIDIPacketList *list, void *a, void *b) {
  const MIDIPacket *p = &list->packet[0];
  for (UInt32 i = 0; i < list->numPackets; i++, p = MIDIPacketNext(p))
    for (int j = 0; j + 2 < p->length; j++)
      if ((p->data[j] & 0xF0) == 0xB0 && p->data[j + 1] < 128 && p->data[j + 2] < 128) {
        on_cc(p->data[j + 1], p->data[j + 2]);
        j += 2;
      }
}

// Connecting a source twice is harmless, so this just runs again on every change.
static void connect_all(void) {
  for (ItemCount i = 0; i < MIDIGetNumberOfSources(); i++) {
    MIDIEndpointRef src = MIDIGetSource(i);
    CFStringRef name = NULL;
    char buf[256] = "";
    if (MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &name) || !name) continue;
    CFStringGetCString(name, buf, sizeof buf, kCFStringEncodingUTF8);
    CFRelease(name);
    if (!strstr(buf, wanted)) continue;
    MIDIPortDisconnectSource(port, src);
    OSStatus err = MIDIPortConnectSource(port, src, NULL);
    fprintf(stderr, "%s: %s\n", buf, err ? "could not connect" : "connected");
  }
}

static void on_change(const MIDINotification *n, void *ctx) {
  if (n->messageID == kMIDIMsgSetupChanged) {
    last = -1;
    connect_all();
  }
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: midi-volume <device name> <CC number> [--print]\n");
    return 2;
  }
  wanted = argv[1];
  cc = atoi(argv[2]);
  print_only = argc > 3 && !strcmp(argv[3], "--print");

  MIDIClientRef client;
  if (MIDIClientCreate(CFSTR("midi-volume"), on_change, NULL, &client) ||
      MIDIInputPortCreate(client, CFSTR("in"), on_midi, NULL, &port)) {
    fprintf(stderr, "midi-volume: no CoreMIDI\n");
    return 1;
  }
  connect_all();
  CFRunLoopRun();
}
