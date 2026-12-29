// How this Mac uses the LG TV: tv-screen on | mirror | off | status
// "on" gives it its own desktop to the right of the monitor, which is the main screen, "mirror" shows the monitor's picture on it, and
// "off" leaves only the monitor; windows on the TV move to it. The TV itself is
// not touched. Logging out also undoes it. macOS has no public call for turning a
// screen off, so it uses the one System Settings and display utilities use.
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

extern CGError CGSConfigureDisplayEnabled(CGDisplayConfigRef, CGDirectDisplayID, bool);
extern CGError CGSGetDisplayList(uint32_t, CGDirectDisplayID *, uint32_t *); // disabled ones too

#define LG 0x1E6D

static CGDirectDisplayID tv, monitor;
static bool in_use, mirrored;

static void look(void) {
  CGDirectDisplayID all[16], online[16];
  uint32_t n = 0, m = 0;
  tv = monitor = 0;
  in_use = mirrored = false;
  CGSGetDisplayList(16, all, &n);
  CGGetOnlineDisplayList(16, online, &m);
  for (uint32_t i = 0; i < n; i++)
    if (CGDisplayVendorNumber(all[i]) == LG) tv = all[i];
  for (uint32_t i = 0; i < m; i++) {
    if (CGDisplayVendorNumber(online[i]) == LG) tv = online[i], in_use = true;
    else if (!monitor) monitor = online[i];
  }
  mirrored = in_use && CGDisplayIsInMirrorSet(tv);
}

static CGError enable(CGDisplayConfigRef c, bool on) { return CGSConfigureDisplayEnabled(c, tv, on); }
static CGError mirror(CGDisplayConfigRef c, bool on) {
  // Undone from whichever of the two macOS made the copy.
  if (!on && CGDisplayMirrorsDisplay(monitor) == tv)
    return CGConfigureDisplayMirrorOfDisplay(c, monitor, kCGNullDirectDisplay);
  return CGConfigureDisplayMirrorOfDisplay(c, tv, on ? monitor : kCGNullDirectDisplay);
}

// The main screen is the one at 0,0. macOS may pick the TV, and all windows go there.
// The TV stands to the right of the monitor.
static bool placed(void) {
  CGRect m = CGDisplayBounds(monitor), t = CGDisplayBounds(tv);
  return CGMainDisplayID() == monitor && t.origin.x == m.size.width && t.origin.y == 0;
}
static CGError place(CGDisplayConfigRef c, bool on) {
  CGError e = CGConfigureDisplayOrigin(c, monitor, 0, 0);
  return e ? e : CGConfigureDisplayOrigin(c, tv, CGDisplayBounds(monitor).size.width, 0);
}

static bool apply(CGError (*change)(CGDisplayConfigRef, bool), bool on) {
  CGDisplayConfigRef config;
  CGError e = CGBeginDisplayConfiguration(&config);
  if (!e && (e = change(config, on))) CGCancelDisplayConfiguration(config);
  else if (!e) e = CGCompleteDisplayConfiguration(
      config, change == place ? kCGConfigurePermanently : kCGConfigureForSession);
  if (e) fprintf(stderr, "macOS refused (error %d).\n", e);
  return !e;
}

int main(int argc, char **argv) {
  const char *cmd = argc == 2 ? argv[1] : "";
  look();
  if (!strcmp(cmd, "status")) {
    printf("TV %s, %s\n", tv ? "connected" : "not found",
           mirrored ? "mirroring" : in_use ? "in use" : "not in use");
    return 0;
  }
  bool off = !strcmp(cmd, "off"), mirroring = !strcmp(cmd, "mirror");
  if (!off && !mirroring && strcmp(cmd, "on"))
    return fprintf(stderr, "tv-screen on | mirror | off | status\n"), 2;
  if (!tv) return fprintf(stderr, "No LG TV is plugged into this Mac.\n"), 1;
  if (!monitor && !(in_use && !strcmp(cmd, "on")))
    return fprintf(stderr, "The TV is the only screen, so it stays as it is.\n"), 1;

  if (mirrored && !mirroring && !apply(mirror, false)) return 1;
  if (off) return in_use && !apply(enable, false);
  if (!in_use) {
    if (!apply(enable, true)) return 1;
    for (int i = 0; i < 25 && !in_use; i++) usleep(200000), look(); // it takes a moment
  }
  if (mirroring) return !mirrored && !apply(mirror, true);
  look(); // the end of mirroring moves them too
  return monitor && in_use && !mirrored && !placed() && !apply(place, true);
}
