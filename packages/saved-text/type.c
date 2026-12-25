// Types what it reads on stdin into the app in front. Presses no Enter.
// Double-tap End starts it from AeroSpace, whose Accessibility permission it uses.
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(void) {
  char text[1024];
  size_t n = fread(text, 1, sizeof text, stdin);
  if (n && text[n - 1] == '\n') n--;
  if (!n) return 1;
  if (!CGPreflightPostEventAccess()) return 2;

  CFStringRef s = CFStringCreateWithBytes(NULL, (UInt8 *)text, n, kCFStringEncodingUTF8, false);
  memset_s(text, sizeof text, 0, sizeof text);
  if (!s) return 1;
  for (CFIndex i = 0, end = CFStringGetLength(s); i < end;) {
    CFRange r = CFStringGetRangeOfComposedCharactersAtIndex(s, i);
    UniChar c[16];
    if (r.length > 16) return 1;
    CFStringGetCharacters(s, r, c);
    for (int down = 1; down >= 0; down--) {
      CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, down);
      CGEventSetFlags(e, 0);
      CGEventKeyboardSetUnicodeString(e, r.length, c);
      CGEventPost(kCGHIDEventTap, e);
      CFRelease(e);
      usleep(4000);
    }
    i = r.location + r.length;
  }
  return 0;
}
