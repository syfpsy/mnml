// Compiled only into the disposable test executable.
static NSPasteboard *privateBoard;
static NSPasteboard *testBoard(void) {
    if (getenv("MNML_TEST_LIVE")) return NSPasteboard.generalPasteboard;
    privateBoard = [NSPasteboard pasteboardWithUniqueName];
    return privateBoard;
}

static void seedBoard(void) {
    if (!privateBoard) return;
    for (int i=0; i<14; i++) {
        NSPasteboardItem *item = [NSPasteboardItem new];
        [item setString:i == 0 ? @"https://example.com" : [NSString stringWithFormat:@"fixture %d",i] forType:NSPasteboardTypeString];
        if (i == 1) [item setData:[NSData dataWithContentsOfFile:@"build/icon-512.png"] forType:NSPasteboardTypePNG];
        if (i == 13) [item setString:@"x" forType:@"org.nspasteboard.ConcealedType"];
        [privateBoard clearContents];
        [privateBoard writeObjects:@[item]];
        [history poll];
    }
    if (![history restore:3 saved:NO] || ![privateBoard dataForType:NSPasteboardTypePNG]) exit(4);
    [history poll];
    if (![history restore:1 saved:NO] || ![[privateBoard stringForType:NSPasteboardTypeString] isEqual:@"https://example.com"]) exit(5);
    [history poll];
}

static void captureImages(void) {
    NSString *file = [history.profile stringByAppendingPathComponent:@"fixtures.json"];
    NSArray *records = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] options:0 error:nil];
    if (records.count != 14 || !privateBoard) exit(6);
    for (NSDictionary *fixture in records) @autoreleasepool {
        NSPasteboardItem *item = [NSPasteboardItem new];
        NSData *png = [NSData dataWithContentsOfFile:fixture[@"file"]];
        [item setData:png forType:NSPasteboardTypePNG];
        [privateBoard clearContents];
        [privateBoard writeObjects:@[item]];
        [history poll];
    }
    printf("captured\n"); fflush(stdout);
}

static void verify(BOOL passed,const char *message) {
    if (!passed) { fprintf(stderr,"FAILED %s\n",message); exit(8); }
}
static void press(unsigned short key, NSEventModifierFlags flags, NSString *chars) {
    for (int i=0; i<2; i++) {
        NSEvent *e=[NSEvent keyEventWithType:i?NSEventTypeKeyUp:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:panel.windowNumber
            context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:key];
        [panel sendEvent:e];
    }
}
static void screenshot(NSString *name) {
    NSString *dir=NSProcessInfo.processInfo.environment[@"MNML_TEST_SHOTS"];
    if (!privateBoard || !dir) return;
    NSView *v=panel.contentView;
    [panel displayIfNeeded];
    NSBitmapImageRep *bitmap=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:bitmap];
    [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dir stringByAppendingPathComponent:name] options:NSDataWritingWithoutOverwriting error:nil];
}
static void checks(void) {
    verify(privateBoard && panel.isVisible && panel.rows.count==14 && panel.buttons.count==10,"bounded private history");
    verify(panel.buttons[@8] && NSContainsRect(panel.scroll.contentView.bounds,panel.buttons[@8].frame),"nine visible");
    screenshot(@"dark.png");
    press(kVK_ForwardDelete,0,@"\uF728");
    verify(panel.clipCount==14 && panel.selected==-1,"forward delete does not remove an unselected copy");
    press(kVK_DownArrow,0,@""); press(kVK_Space,0,@" ");
    verify(panel.ready && [panel.text.string isEqual:@"fixture 12"],"Space preview");
    press(kVK_RightArrow,0,@"");
    verify([panel.text.string isEqual:@"fixture 11"],"next preview");
    press(kVK_Escape,0,@"");
    verify(panel.look.hidden && panel.selected==1,"return to selection");
    press(kVK_Return,NSEventModifierFlagShift,@"\r");
    verify([[privateBoard stringForType:NSPasteboardTypeString] isEqual:@"fixture 11"],"plain text copy");
    verify(panel.copyFeedback>0,"copy confirmation");
    [history update:@"autoPaste" value:@NO];
    [panel build];
    press(kVK_ANSI_9,NSEventModifierFlagControl,@"9");
    verify([[privateBoard stringForType:NSPasteboardTypeString] isEqual:@"fixture 4"],"Ctrl+9");
    screenshot(@"copied.png");
    press(kVK_Tab,NSEventModifierFlagControl,@"\t");
    verify([lastTab isEqual:@"text"] && panel.clipCount==12,"text tab");
    [panel selectTab:@"all"];
    panel.search.stringValue=@"fixture 12"; [panel resetList];
    verify([panel.rows.firstObject.title isEqual:@"fixture 12"],"FTS ranking");
    panel.search.stringValue=@"safari"; [panel resetList];
    verify([panel.rows.firstObject.title isEqual:@"Safari"],"Safari");
    panel.search.stringValue=@"wifi"; [panel resetList];
    verify([panel.rows.firstObject.kind isEqual:@"setting"],"settings alias");
    [panel clearQuery];
    ClipRow *row=panel.buttons[@2];
    row.hovering=YES; [row showTools]; [panel rowTool:row.tools[2]]; [panel rowTool:row.tools[1]];
    verify(panel.rows.firstObject.pinned,"pin");
    [panel selectTab:@"saved"];
    verify(panel.clipCount==1,"save from row");
    [panel addSnippet]; panel.editor.string=@"Kıyı 🌙\n    example"; panel.snippetName.stringValue=@"Test";
    press(kVK_Return,NSEventModifierFlagControl,@"\r");
    verify(panel.clipCount==2,"save form");
    [panel preview:0 page:0];
    verify([panel.text.string isEqual:@"Kıyı 🌙\n    example"],"saved preview");
    press(kVK_Return,NSEventModifierFlagShift,@"\r");
    verify([[privateBoard stringForType:NSPasteboardTypeString] isEqual:@"Kıyı 🌙\n    example"],"saved restore");
    [panel selectTab:@"all"];
    [panel settings]; screenshot(@"settings.png");
    for (NSView *v in panel.overlay.subviews) if ([v.identifier isEqual:@"lightTheme"]) {
        NSSwitch *toggle=(NSSwitch *)v; toggle.state=YES; [panel toggle:toggle]; break;
    }
    [panel done]; verify(panel.light,"light theme"); screenshot(@"light.png");
    verify([history update:@"maxItems" value:@3],"limit");
    [panel refresh]; verify(panel.clipCount==4 && panel.rows[0].pinned,"pin survives trim");
    verify([history useFolder:[history.profile stringByAppendingPathComponent:@"sync"]],"copy folder");
    verify([history clearHistory] && [history search:@"" category:@"saved"].count==2,"clear protects snippets");
    verify([history useFolder:history.profile] && [history search:@"" category:@"all"].count==4,"original intact");
    if (getenv("MNML_TEST_SHOTS")) {
        [history update:@"maxItems" value:@200];
        [history update:@"autoPaste" value:@YES];
        [history clearHistory];
        for (NSString *line in @[@"npm run test:mac:agent",@"İzmir · 14 Aralık", @"https://developer.apple.com/documentation/appkit",
            @"hello@example.com",@"image",@"#34D399",@"git diff --check",@"https://github.com/syfpsy/mnml",
            @"Toplantı notları ve tasarım dosyaları hazır. Güncel bağlantıyı aşağıya ekledim."]) {
            [privateBoard clearContents];
            if ([line isEqual:@"image"]) [privateBoard setData:[NSData dataWithContentsOfFile:@"build/icon-512.png"] forType:NSPasteboardTypePNG];
            else [privateBoard setString:line forType:NSPasteboardTypeString];
            [history poll];
        }
        [panel build]; [panel displayIfNeeded];
        [panel.images.queue waitUntilAllOperationsAreFinished];
        dispatch_async(dispatch_get_main_queue(),^{
            screenshot(@"list-light.png");
            [history update:@"lightTheme" value:@NO];
            [panel build]; screenshot(@"list.png");
            [panel preview:4 page:0];
            verify(panel.image.image!=nil,"list cache reused for Quick Look");
            screenshot(@"preview.png"); [panel closePreview];
            printf("checks-ok\n"); fflush(stdout);
        });
        return;
    }
    printf("checks-ok\n"); fflush(stdout);
}
static void completeFrame(int retries) {
    if (!panel.ready && retries>0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ completeFrame(retries-1); });
        return;
    }
    verify(panel.ready && !panel.look.hidden,"reader ready");
    if (!panel.image.hidden) {
        NSSize size=panel.image.image.size;
        verify(size.width==880 && size.height==550,"2x image");
    } else verify([panel.text.string hasPrefix:@"Kıyı"],"text");
    [panel displayIfNeeded];
    verify(panel.images.cost<=32*1024*1024 && panel.images.lru.count<=16,"cache limit");
    printf("frame %ld %lu\n",panel.selected,(unsigned long)panel.images.cost); fflush(stdout);
}
static void testClick(NSTask *receiver,int attempts) {
    verify(attempts>0 && receiver.running,"receiver focus");
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=receiver.processIdentifier) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,40*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            testClick(receiver,attempts-1);
        });
        return;
    }
    summon();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        verify(NSApp.active && panel.target.processIdentifier==receiver.processIdentifier,"captured receiver");
        ClipRow *row=panel.buttons[@0];
        verify([row.clip.title isEqual:@"fixture 12"],"first row");
        setenv("MNML_TEST_DENIED","1",1);
        [row performClick:nil];
        verify(panel.isVisible && panel.copiedManually &&
            [[privateBoard stringForType:NSPasteboardTypeString] isEqual:@"fixture 12"],"denied paste fallback");
        unsetenv("MNML_TEST_DENIED");
        verify(pasteAllowed(),"test process needs permission to post events");
        [row performClick:nil];
    });
}
static void testPaste(void) {
    verify(privateBoard && getenv("MNML_TEST_PASTE"),"paste requires private test");
    NSRunningApplication *previous=NSWorkspace.sharedWorkspace.frontmostApplication;
    NSTask *receiver=[NSTask new];
    receiver.executableURL=[NSURL fileURLWithPath:@(getenv("MNML_TEST_PASTE"))];
    receiver.arguments=@[privateBoard.name];
    receiver.standardInput=NSFileHandle.fileHandleWithNullDevice;
    receiver.terminationHandler=^(NSTask *task) {
        dispatch_async(dispatch_get_main_queue(),^{
            [previous activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            verify(task.terminationStatus==0 && !panel,"one paste into foreground text view");
            printf("paste-ok\n"); fflush(stdout);
        });
    };
    verify([receiver launchAndReturnError:NULL],"launch receiver");
    testReceiver=receiver.processIdentifier;
    testClick(receiver,75);
}
static void command(char key) {
    switch (key) {
        case 'v': {
            verify(privateBoard!=nil,"private large list");
            [panel selectTab:@"saved"];
            verify(panel.clipCount==500 && panel.buttons.count==10,"bounded saved rows");
            press(kVK_End,NSEventModifierFlagControl,@"");
            verify(panel.selected==499 && panel.buttons[@499].selected && !panel.buttons[@0],"jump to last snippet");
            [panel.scroll.contentView scrollToPoint:NSMakePoint(0,8205)];
            verify(panel.buttons[@206] && !panel.buttons[@499] && panel.buttons.count<=12,"scroll to middle");
            press(kVK_Home,NSEventModifierFlagControl,@"");
            verify(panel.selected==0 && panel.buttons[@0].selected,"jump back to first snippet");
            panel.search.stringValue=@"snippet-302"; [panel resetList];
            verify(panel.clipCount==1 && panel.buttons.count==1,"filter large list");
            [panel.buttons[@0] performClick:nil];
            verify([[privateBoard stringForType:NSPasteboardTypeString] isEqual:@"body-302"],"filtered click");
            printf("saved-ok\n"); fflush(stdout); return;
        }
        case 'p': testPaste(); return;
        case 't': checks(); return;
        case 'h': [panel dismiss]; return;
        case 'a': press(kVK_LeftArrow,0,@""); break;
        case 'd': press(kVK_RightArrow,0,@""); break;
        case 'i': press(kVK_Space,0,@" "); break;
        case 'n': press(kVK_Space,0,@" "); press(kVK_DownArrow,0,@""); break;
        case 'b': press(kVK_Space,0,@" "); press(kVK_Home,0,@""); break;
        case 'l': {
            NSMutableString *body=[NSMutableString stringWithString:panel.text.string];
            NSInteger pages=1;
            while (panel.more && pages<10) {
                press(kVK_RightArrow,NSEventModifierFlagOption,@"");
                [body appendString:panel.text.string]; pages++;
            }
            NSString *expected=[NSString stringWithContentsOfFile:[history.profile stringByAppendingPathComponent:@"article.txt"]
                encoding:NSUTF8StringEncoding error:nil];
            verify(pages>1 && [body isEqual:expected],"page roundtrip");
            printf("pages-ok\n"); fflush(stdout); return;
        }
        default: exit(9);
    }
    if (panel.look.hidden) { printf("closed\n"); fflush(stdout); }
    else completeFrame(600);
}
static void startTest(void) {
    if (privateBoard) [NSFileManager.defaultManager createDirectoryAtPath:[history.profile stringByAppendingPathComponent:@"sync"]
        withIntermediateDirectories:YES attributes:nil error:nil];
    seedBoard();
    printf("ready\n"); fflush(stdout);
    [NSFileHandle fileHandleWithStandardInput].readabilityHandler = ^(NSFileHandle *input) {
        NSData *data = input.availableData;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!data.length || ((char *)data.bytes)[0] == 'q') {
                [privateBoard releaseGlobally];
                [NSApp terminate:nil];
            } else if (((char *)data.bytes)[0] == 'c') {
                captureImages();
            } else if (((char *)data.bytes)[0] == 's') {
                for (int i=0; i<4; i++) {
                    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint
                        modifierFlags:i%2 ? 0 : NSEventModifierFlagCommand timestamp:NSProcessInfo.processInfo.systemUptime
                        windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:55];
                    [NSApp postEvent:event atStart:NO];
                }
            } else command(((char *)data.bytes)[0]);
        });
    };
}
