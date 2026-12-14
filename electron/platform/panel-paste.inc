// Only post to the application captured before the panel became active.
// Closing a panel and restoring another app's key window are asynchronous.
static NSUInteger pasteGeneration;
#ifdef MNML_TEST
static pid_t testReceiver;
#endif

static BOOL pasteAllowed(void) {
#ifdef MNML_TEST
    if (getenv("MNML_TEST_DENIED")) return NO;
    if (!testReceiver) return YES;
#endif
    return CGPreflightPostEventAccess();
}

static void awaitPasteTarget(NSRunningApplication *target, NSPasteboard *board, NSInteger count,
                             NSUInteger generation, NSTimeInterval deadline, BOOL settled) {
    if (generation!=pasteGeneration || panel || target.terminated || board.changeCount!=count) return;
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    if (now>deadline) return;
    pid_t front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (front>0 && front!=getpid() && front!=target.processIdentifier) return;

    CGEventFlags held=CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState);
    BOOL focused=front==target.processIdentifier && target.active &&
        !(held & (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift | kCGEventFlagMaskCommand));
    if (!focused || !settled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(focused ? 55 : 20)*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            awaitPasteTarget(target,board,count,generation,deadline,focused);
        });
        return;
    }
    CGEventRef down=CGEventCreateKeyboardEvent(NULL,kVK_ANSI_V,true);
    CGEventRef up=CGEventCreateKeyboardEvent(NULL,kVK_ANSI_V,false);
    if (down && up && pasteAllowed() && board.changeCount==count) {
        CGEventSetFlags(down,kCGEventFlagMaskCommand);
        CGEventSetFlags(up,kCGEventFlagMaskCommand);
        CGEventPostToPid(target.processIdentifier,down);
        CGEventPostToPid(target.processIdentifier,up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
}
