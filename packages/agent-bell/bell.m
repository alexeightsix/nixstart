// The menu bar item. The rest is in main.go.
#import <Cocoa/Cocoa.h>

extern void bellClicked(char *id);

@interface Bell : NSObject
@property NSStatusItem *item;
@end

static Bell *bell;

@implementation Bell
- (void)clicked:(NSMenuItem *)m { bellClicked((char *)[m.representedObject UTF8String]); }
@end

void bell_run(void) {
  @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    if (!bell) bell = [Bell new];
    [app run];
  }
}

// json is a list of {id, title, text}. Nothing waits: no item in the menu bar.
void bell_menu(const char *json) {
  NSData *data = [NSData dataWithBytes:json length:strlen(json)];
  dispatch_async(dispatch_get_main_queue(), ^{
    NSArray *all = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (!all.count) {
      if (bell.item) [NSStatusBar.systemStatusBar removeStatusItem:bell.item];
      bell.item = nil;
      return;
    }
    if (!bell.item) bell.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = bell.item.button;
    NSImage *image = [NSImage imageWithSystemSymbolName:@"hand.raised.fill" accessibilityDescription:@"Waiting for you"];
    button.image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ NSColor.systemOrangeColor ]]];
    button.imagePosition = NSImageLeft;
    button.title = [NSString stringWithFormat:@" %lu", all.count];
    NSMenu *menu = [NSMenu new];
    for (NSDictionary *w in all) {
      NSString *text = w[@"text"];
      if (text.length > 80) text = [[text substringToIndex:79] stringByAppendingString:@"…"];
      NSMenuItem *m = [[NSMenuItem alloc] initWithTitle:w[@"title"] action:@selector(clicked:) keyEquivalent:@""];
      [m setValue:text forKey:@"subtitle"]; // macOS 14.4, newer than the SDK of Nix
      m.target = bell;
      m.representedObject = w[@"id"];
      [menu addItem:m];
    }
    bell.item.menu = menu;
  });
}

int bell_rex_in_front(void) {
  return [NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier isEqual:@"com.superlogical.rex"];
}
