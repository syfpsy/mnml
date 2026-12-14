// Separate foreground application for the --paste test. Never read the system clipboard.
#import <AppKit/AppKit.h>

@interface Receiver : NSTextView
@property NSPasteboard *source;
@end
@implementation Receiver
- (void)paste:(id)sender {
    if (self.string.length || !self.window.keyWindow) exit(3);
    [self readSelectionFromPasteboard:self.source];
    if (![self.string isEqual:@"fixture 12"]) exit(4);
    // A duplicate paste before the receiver closes must fail the test.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ exit(0); });
}
@end

int main(int argc,const char **argv) {
    @autoreleasepool {
        if (argc!=2 || [@(argv[1]) isEqual:NSPasteboardNameGeneral]) return 2;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSMenu *menu=[NSMenu new];
        NSMenuItem *edit=[menu addItemWithTitle:@"Edit" action:nil keyEquivalent:@""];
        edit.submenu=[[NSMenu alloc] initWithTitle:@"Edit"];
        [edit.submenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        NSApp.mainMenu=menu;
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,320,90)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.title=@"mnml · private paste test";
        Receiver *view=[[Receiver alloc] initWithFrame:window.contentView.bounds];
        view.source=[NSPasteboard pasteboardWithName:@(argv[1])];
        window.contentView=view;
        [window center];
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:view];
        [NSApp activateIgnoringOtherApps:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC),dispatch_get_main_queue(),^{ exit(5); });
        [NSApp run];
    }
    return 6;
}
