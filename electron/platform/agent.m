// Mac bundle entry point. No Electron, Node, or web view in the resident process.
#import "history.h"
#import <Carbon/Carbon.h>
#import <ServiceManagement/ServiceManagement.h>
#import <sys/file.h>
#import <malloc/malloc.h>
static History *history;
static NSStatusItem *status;
static NSString *lastTab = @"all";
#ifndef MNML_TEST
static void syncLogin(BOOL desired) {
    SMAppService *service = SMAppService.mainAppService;
    NSError *error;
    if (desired && service.status == SMAppServiceStatusNotRegistered) [service registerAndReturnError:&error];
    if (!desired && service.status == SMAppServiceStatusEnabled) [service unregisterAndReturnError:&error];
    if (error) NSLog(@"mnml: login item error %ld", (long)error.code);
}
#endif

#include "mac-updates.m"
#include "launcher.m"
#include "panel-images.m"
#include "panel-views.m"
#include "first-panel.m"

static void updateUI(NSString *title) {
    updateState=title; panel.updateButton.title=title;
    if (panel) [panel drawFooter];
}

static void summon(void) {
    if (NSApp.modalWindow) return;
    if (panel) { [panel dismiss]; return; }
    [history poll];
    panel = [[ClipboardPanel alloc] initWithContentRect:NSMakeRect(0,0,440,540)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    [panel present];
#ifdef MNML_TEST
    printf("native-ready\n"); fflush(stdout);
#endif
}

// Only flags and clicks are observed. A shortcut, wheel or extra modifier
// cancels the gesture. Never register for text or system-wide keyDown events.
static void gesture(NSEvent *event) {
    static BOOL held, interrupted;
    static NSTimeInterval last, suppressed;
    static uint32_t keys, scrolls;
    BOOL down = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    CGEventSourceStateID state = kCGEventSourceStateCombinedSessionState;
    uint32_t k = CGEventSourceCounterForEventType(state,kCGEventKeyDown);
    uint32_t s = CGEventSourceCounterForEventType(state,kCGEventScrollWheel);
    BOOL click = event.type != NSEventTypeFlagsChanged;
    if (click || k != keys || s != scrolls || held == down) { interrupted = held; last = 0; }
    keys = k; scrolls = s;
    if (click) return;
    if (held == down) return;
    held = down;
    if (down) {
        interrupted = (event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl |
            NSEventModifierFlagOption | NSEventModifierFlagFunction)) != 0;
        return;
    }
    NSTimeInterval now = event.timestamp;
    if (interrupted || now < suppressed) { last = 0; return; }
    if (last && now - last <= .45) { suppressed = now+1; last = 0; summon(); }
    else last = now;
}

static OSStatus fallback(EventHandlerCallRef ref, EventRef e, void *data) {
    summon();
    return noErr;
}

#ifdef MNML_TEST
#include "../../scripts/test/mac-agent-fixture.m"
#endif

@interface Agent : NSObject <NSApplicationDelegate>
@end
@implementation Agent
- (void)toggle:(id)sender { summon(); }
- (void)reload:(id)sender { if (panel) [panel refresh]; else summon(); }
- (void)log:(id)sender {
    NSURL *url = [NSURL fileURLWithPath:[history.profile stringByAppendingPathComponent:@"mnml.log"]];
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
}
- (void)quit:(id)sender {
    [NSApp terminate:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)flag {
    if (!panel) summon(); else [panel makeKeyAndOrderFront:nil];
    return NO;
}
- (void)applicationDidResignActive:(NSNotification *)note {
#ifndef MNML_TEST
    if (!NSApp.modalWindow && !panel.attachedSheet) [panel dismiss];
#endif
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    status = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *image = [NSBundle.mainBundle imageForResource:@"build/tray.png"];
    if (!image) image = [NSImage imageWithSystemSymbolName:@"clipboard" accessibilityDescription:@"mnml"];
    image.size = NSMakeSize(17,17);
    status.button.image = image;
    status.button.toolTip = @"mnml · ⌘⌘";
    NSMenu *menu = [NSMenu new];
    for (NSArray *pair in @[@[@"Show / Hide",@"toggle:"],@[@"Reload panel",@"reload:"],@[@"Open log",@"log:"],@[@"Quit mnml",@"quit:"]]) {
        NSMenuItem *item = [menu addItemWithTitle:pair[0] action:NSSelectorFromString(pair[1]) keyEquivalent:@""];
        item.target = self;
    }
    status.menu = menu;
    NSEventMask mask = NSEventMaskFlagsChanged | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *e){ gesture(e); return e; }];
#ifndef MNML_TEST
    [NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:^(NSEvent *e){ gesture(e); }];
    EventTypeSpec spec = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(fallback,1,&spec,NULL,NULL);
    EventHotKeyRef hotKey;
    RegisterEventHotKey(kVK_ANSI_V,cmdKey|shiftKey,(EventHotKeyID){'mnml',1},GetApplicationEventTarget(),0,&hotKey);
    if (!AXIsProcessTrusted()) AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
    syncLogin(history.login);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{ checkVersion(); });
    [NSTimer scheduledTimerWithTimeInterval:86400 repeats:YES block:^(NSTimer *timer){ checkVersion(); }];
#else
    startTest();
#endif
    NSTimer *timer = [NSTimer timerWithTimeInterval:.5 repeats:YES block:^(NSTimer *timer) {
        @autoreleasepool { [history poll]; }
    }];
    timer.tolerance = .05;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSString *root = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"mnml"];
        NSPasteboard *board = NSPasteboard.generalPasteboard;
#ifdef MNML_TEST
        root = NSProcessInfo.processInfo.environment[@"MNML_TEST_PROFILE"];
        if (![root.lastPathComponent hasPrefix:@"mnml-agent-"]) return 2;
        board = testBoard();
#endif
        [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
        int lock = open([root stringByAppendingPathComponent:@"agent.lock"].fileSystemRepresentation,O_CREAT|O_RDWR|O_CLOEXEC,0600);
        if (lock < 0) return 1;
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--mnml-relaunch"]) {
            for (int i=0;i<100 && flock(lock,LOCK_EX|LOCK_NB);i++) usleep(50000);
        }
        if (flock(lock,LOCK_EX|LOCK_NB)) return 1;
        history = [[History alloc] initWithProfile:root board:board];
        history.notify = ^(NSString *line) { [panel historyChanged]; };
        if (![history configure]) return 2;
        static Agent *agent;
        agent = [Agent new];
        NSApp.delegate = agent;
        [NSApp run];
    }
    return 0;
}
