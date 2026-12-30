// The menu bar item. The rest is in main.go and package bar.
#import <Cocoa/Cocoa.h>

extern void barClicked(char *action);

@interface Bar : NSObject
@property NSStatusItem *item;
@end

static Bar *bar;
static NSMutableDictionary<NSString *, NSImage *> *marks; // provider -> its template mark

@implementation Bar
- (void)clicked:(NSMenuItem *)m { barClicked((char *)[m.representedObject UTF8String]); }
@end

void bar_run(void) {
  @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    if (!bar) bar = [Bar new];
    [app run];
  }
}

// One provider mark at one scale: a PNG, black on transparent. The scales go into one NSImage, so
// AppKit picks the sharp one for the screen. Called at start, before anything is drawn.
void bar_mark(const char *name, int scale, const void *data, int length) {
  if (!marks) marks = [NSMutableDictionary new];
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithData:[NSData dataWithBytes:data length:length]];
  if (!rep) return;
  rep.size = NSMakeSize((CGFloat)rep.pixelsWide / scale, (CGFloat)rep.pixelsHigh / scale);
  NSString *key = [NSString stringWithUTF8String:name];
  NSImage *image = marks[key] ?: [[NSImage alloc] initWithSize:rep.size];
  [image addRepresentation:rep];
  image.template = YES; // black glyph with an alpha: macOS draws it in the menu bar's own colour
  marks[key] = image;
}

static const CGFloat kBarHeight = 18;
static const CGFloat kMarkGap = 4;    // between a mark and its figure
static const CGFloat kSegmentGap = 11; // between providers

static NSAttributedString *figure(NSString *text) {
  NSFont *font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium];
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : NSColor.blackColor}];
  // "!" is a blocked limit, "?" a figure that may be old: the first heavier, the second paler.
  for (NSUInteger i = 0; i < text.length; i++) {
    unichar c = [text characterAtIndex:i];
    if (c == '!') [s addAttribute:NSFontAttributeName value:[NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightBold] range:NSMakeRange(i, 1)];
    if (c == '?') [s addAttribute:NSForegroundColorAttributeName value:[NSColor colorWithWhite:0 alpha:0.5] range:NSMakeRange(i, 1)];
  }
  return s;
}

// The bar's picture: each provider's mark and figure side by side, drawn black so that, as a
// template image, macOS tints it for a light or a dark menu bar. segments is [{provider,letter,text}].
static NSImage *compose(NSArray *segments, NSString *fallback) {
  NSMutableArray *parts = [NSMutableArray array];
  CGFloat width = 0;
  if (!segments.count) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithAttributedString:figure(fallback)];
    [parts addObject:@{@"text" : s}];
    width = ceil(s.size.width);
  }
  for (NSDictionary *seg in segments) {
    NSImage *mark = marks[seg[@"provider"] ?: @""];
    NSAttributedString *text = figure(seg[@"text"] ?: @"");
    NSAttributedString *letter = mark ? nil : [[NSAttributedString alloc] initWithString:seg[@"letter"] ?: @"?" attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:13 weight:NSFontWeightBold], NSForegroundColorAttributeName : NSColor.blackColor}];
    CGFloat markWidth = mark ? mark.size.width : ceil(letter.size.width);
    if (parts.count) width += kSegmentGap;
    NSMutableDictionary *p = [@{@"text" : text, @"x" : @(width), @"markWidth" : @(markWidth)} mutableCopy];
    if (mark) p[@"mark"] = mark; else p[@"letter"] = letter;
    [parts addObject:p];
    width += markWidth + kMarkGap + ceil(text.size.width);
  }
  NSImage *image = [NSImage imageWithSize:NSMakeSize(MAX(width, 1), kBarHeight) flipped:NO drawingHandler:^BOOL(NSRect rect) {
    for (NSDictionary *p in parts) {
      CGFloat x = [p[@"x"] doubleValue];
      NSAttributedString *text = p[@"text"];
      NSSize ts = text.size;
      if (!p[@"markWidth"]) { // only text: the fallback
        [text drawAtPoint:NSMakePoint(0, round((kBarHeight - ts.height) / 2) + 0.5)];
        continue;
      }
      NSImage *mark = p[@"mark"];
      if (mark) {
        NSSize ms = mark.size;
        [mark drawInRect:NSMakeRect(x, round((kBarHeight - ms.height) / 2), ms.width, ms.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
      } else {
        NSAttributedString *l = p[@"letter"];
        [l drawAtPoint:NSMakePoint(x, round((kBarHeight - l.size.height) / 2) + 0.5)];
      }
      [text drawAtPoint:NSMakePoint(x + [p[@"markWidth"] doubleValue] + kMarkGap, round((kBarHeight - ts.height) / 2) + 0.5)];
    }
    return YES;
  }];
  image.template = YES;
  return image;
}

// json is a list of {kind, text, action}: header, row, note, separator or action. Only actions
// can be clicked; the rest is information, drawn in full colour rather than greyed out.
// segmentsJson is the bar's figures; spoken is what a screen reader says for the bar.
void bar_set(const char *title, const char *json, const char *segmentsJson, const char *spoken) {
  NSString *t = [NSString stringWithUTF8String:title];
  NSString *say = [NSString stringWithUTF8String:spoken];
  NSData *data = [NSData dataWithBytes:json length:strlen(json)];
  NSData *segData = [NSData dataWithBytes:segmentsJson length:strlen(segmentsJson)];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!bar.item) bar.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSArray *segments = [NSJSONSerialization JSONObjectWithData:segData options:0 error:nil];
    NSStatusBarButton *button = bar.item.button;
    NSImage *picture = compose([segments isKindOfClass:NSArray.class] ? segments : @[], t);
    picture.accessibilityDescription = say;
    button.image = picture;
    button.imagePosition = NSImageOnly;
    button.title = @"";
    button.accessibilityLabel = say; // read aloud as the item's name
    button.toolTip = say;
    NSArray *items = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    for (NSDictionary *i in items) {
      NSString *kind = i[@"kind"];
      NSString *text = i[@"text"] ?: @"";
      if ([kind isEqual:@"separator"]) {
        [menu addItem:NSMenuItem.separatorItem];
        continue;
      }
      NSMenuItem *m = [[NSMenuItem alloc] initWithTitle:text action:nil keyEquivalent:@""];
      if ([kind isEqual:@"action"]) {
        m.action = @selector(clicked:);
        m.target = bar;
        m.representedObject = i[@"action"];
        m.enabled = YES;
      } else {
        NSFont *font = [kind isEqual:@"header"] ? [NSFont boldSystemFontOfSize:NSFont.systemFontSize] : [NSFont menuFontOfSize:0];
        m.attributedTitle = [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : NSColor.labelColor}];
        m.enabled = NO;
      }
      [menu addItem:m];
    }
    bar.item.menu = menu;
  });
}

// A test picture of the bar as the screen would draw it: the composed image over a light or a dark
// menu bar, tinted the way macOS tints a template image, at the given scale. Writes a PNG.
int bar_render(const char *path, const char *title, const char *segmentsJson, int dark, int scale) {
  @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication;
    (void)app;
    NSArray *segments = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:segmentsJson length:strlen(segmentsJson)] options:0 error:nil];
    NSImage *picture = compose([segments isKindOfClass:NSArray.class] ? segments : @[], [NSString stringWithUTF8String:title]);
    NSColor *ink = dark ? [NSColor colorWithWhite:1 alpha:0.92] : [NSColor colorWithWhite:0 alpha:0.88];
    NSColor *ground = dark ? [NSColor colorWithWhite:0.13 alpha:1] : [NSColor colorWithWhite:0.90 alpha:1];
    NSImage *tinted = [NSImage imageWithSize:picture.size flipped:NO drawingHandler:^BOOL(NSRect r) {
      [picture drawInRect:r];
      [ink set];
      NSRectFillUsingOperation(r, NSCompositingOperationSourceIn);
      return YES;
    }];
    CGFloat pad = 22, h = 24;
    NSSize size = NSMakeSize(ceil(picture.size.width) + 2 * pad, h);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(size.width * scale) pixelsHigh:(NSInteger)(size.height * scale) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = size;
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = ctx;
    [ground set];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    [tinted drawAtPoint:NSMakePoint(pad, round((h - picture.size.height) / 2)) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    [NSGraphicsContext restoreGraphicsState];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES] ? 0 : 1;
  }
}

// What AppKit holds right now, as JSON, for `burn-bar -uitest`. The caller frees it.
char *bar_dump(void) {
  __block NSString *out = @"{}";
  dispatch_sync(dispatch_get_main_queue(), ^{
    NSMutableArray *items = [NSMutableArray array];
    for (NSMenuItem *m in bar.item.menu.itemArray) {
      [items addObject:@{
        @"title" : m.isSeparatorItem ? @"-" : (m.title ?: @""),
        @"enabled" : @(m.enabled),
        @"clickable" : @(m.action != NULL && m.target != nil),
        @"action" : m.representedObject ?: @"",
      }];
    }
    NSStatusBarButton *button = bar.item.button;
    NSWindow *w = button.window;
    NSDictionary *d = @{
      @"title" : button.title ?: @"",
      @"imageSize" : button.image ? NSStringFromSize(button.image.size) : @"none",
      @"imageIsTemplate" : @(button.image.isTemplate),
      @"accessibilityLabel" : button.accessibilityLabel ?: @"",
      @"toolTip" : button.toolTip ?: @"",
      @"marksLoaded" : [marks.allKeys sortedArrayUsingSelector:@selector(compare:)] ?: @[],
      @"itemVisible" : @(bar.item.isVisible),
      @"windowVisible" : @(w.isVisible),
      @"frame" : w ? NSStringFromRect(w.frame) : @"",
      @"items" : items,
    };
    out = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:d options:0 error:nil] encoding:NSUTF8StringEncoding];
  });
  return strdup(out.UTF8String);
}
