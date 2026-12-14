// The native panel owns every screen for the lifetime of one summon.
@class ClipboardPanel;
static ClipboardPanel *panel;
#include "panel-paste.inc"
static NSArray *categories(void) { return @[@"all",@"text",@"link",@"image",@"saved"]; }

@interface ClipboardPanel : NSPanel <NSTextFieldDelegate>
@property NSRunningApplication *target;
@property Canvas *home, *list, *overlay, *look;
@property NSTextField *search,*counter,*metadata,*notice,*limit,*snippetName,*pageLabel;
@property NSButton *clearSearch,*previous,*next,*pageBack,*pageNext,*activate,*updateButton;
@property NSScrollView *scroll,*reader;
@property NSTextView *text,*editor;
@property NSImageView *image;
@property NSArray<Clip *> *rows;
@property NSMutableDictionary<NSNumber *,ClipRow *> *buttons;
@property NSString *rowQuery;
@property CGFloat rowHeight;
@property NSRange rendered;
@property NSArray<NSButton *> *tabs;
@property PanelImages *images;
@property NSDictionary *prefs;
@property NSInteger selected, pageIndex, clipCount;
@property BOOL quick, light, more, ready, dirty;
@property BOOL copiedManually;
@property NSTimeInterval copyFeedback;
@property NSString *previewPath, *textIdentity;
@property long long previewID;
@property NSView *footer;
- (void)refresh;
- (void)dismiss;
- (void)historyChanged;
- (void)present;
- (void)rowTool:(NSButton *)sender;
- (void)displayImage:(NSImage *)image;
@end

@implementation ClipboardPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
- (BOOL)saved { return [lastTab isEqual:@"saved"]; }
- (void)present {
    pasteGeneration++;
    _target = NSWorkspace.sharedWorkspace.frontmostApplication;
    _images = [PanelImages new];
    __weak ClipboardPanel *weak=self;
    _images.onFrame=^(NSString *path,NSImage *image){
        ClipboardPanel *owner=weak;
        if ([owner.previewPath isEqual:path]) [owner displayImage:image];
        // The original requester may have scrolled offscreen or been replaced by a search.
        if (image) for (ClipRow *row in owner.buttons.allValues) {
            if ([row.path isEqual:path]) row.needsDisplay=YES;
        }
    };
    self.level = NSScreenSaverWindowLevel;
    self.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary;
    self.hidesOnDeactivate = NO;
    self.hasShadow = YES;
    self.movableByWindowBackground = YES;
    self.releasedWhenClosed = NO;
    NSPoint p = NSEvent.mouseLocation;
    NSRect area = NSScreen.mainScreen.visibleFrame;
    for (NSScreen *screen in NSScreen.screens) if (NSPointInRect(p,screen.frame)) area = screen.visibleFrame;
    CGFloat x = p.x+448 > NSMaxX(area) ? p.x-440 : p.x;
    CGFloat y = p.y-548 < NSMinY(area) ? p.y+540 : p.y;
    [self setFrameTopLeftPoint:NSMakePoint(MAX(NSMinX(area)+8,MIN(x,NSMaxX(area)-448)),
                                            MIN(NSMaxY(area)-8,MAX(y,NSMinY(area)+548)))];
    [self build];
    [NSApp activateIgnoringOtherApps:YES];
    [self makeKeyAndOrderFront:nil];
    [self makeFirstResponder:_search];
    [self displayIfNeeded];
}
- (void)dismiss {
    if (panel!=self) return;
    [self orderOut:nil];
    [self close];
    [_images clear];
    panel = nil;
    if (NSApp.active) [NSApp hide:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (!panel) malloc_zone_pressure_relief(NULL,0);
    });
#ifdef MNML_TEST
    printf("hidden\n"); fflush(stdout);
#endif
}
- (void)build {
    if (_scroll) [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewBoundsDidChangeNotification object:_scroll.contentView];
    _buttons=nil;
    _footer=nil;
    _copyFeedback=0;
    _prefs=history.preferences;
    _light=[_prefs[@"lightTheme"] boolValue];
    self.appearance = [NSAppearance appearanceNamed:_light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    self.opaque=NO;
    self.backgroundColor=NSColor.clearColor;
    self.contentView = [[Canvas alloc] initWithFrame:NSMakeRect(0,0,440,540)];
    rounded(self.contentView,11,rgb(_light ? 0xfafaf8 : 0x0e0f12));
    self.contentView.layer.masksToBounds=YES;
    _home = [[Canvas alloc] initWithFrame:self.contentView.bounds];
    _home.wantsLayer=YES;
    [self.contentView addSubview:_home];
    _look=nil; _textIdentity=nil; _overlay=nil; _selected=-1;
    _limit=nil; _text=nil; _reader=nil; _image=nil;
    NSView *field = [[Canvas alloc] initWithFrame:NSMakeRect(10,10,332,36)];
    [_home addSubview:field];
    rounded(field,8,rgb(_light?0xeeeeeb:0x1a1c21));
    NSImageView *glass=[NSImageView imageViewWithImage:symbol(@"magnifyingglass",15)];
    glass.frame=NSMakeRect(10,8,20,20); glass.contentTintColor=accent(_light);
    [field addSubview:glass];
    _search=[[NSTextField alloc] initWithFrame:NSMakeRect(47,17,264,23)];
    _search.bordered=NO; _search.drawsBackground=NO;
    _search.focusRingType=NSFocusRingTypeNone;
    _search.font=[NSFont systemFontOfSize:16]; _search.textColor=ink(_light);
    [(NSTextFieldCell *)_search.cell setUsesSingleLineMode:YES];
    _search.delegate=self;
    [_home addSubview:_search];
    _clearSearch=button(_home,NSMakeRect(312,14,26,26),@"",@"xmark.circle.fill",self,@selector(clearQuery));
    [_clearSearch setAccessibilityLabel:@"Clear search"];
    BOOL paused=![_prefs[@"monitoring"] boolValue];
    NSButton *hint=button(_home,NSMakeRect(348,16,47,24),paused?@"Paused":@"⌘⌘",nil,self,@selector(settings));
    hint.font=font(paused?11:13); hint.contentTintColor=paused?rgb(0xf59e0b):muted(_light);
    rounded(hint,6,wash(_light,.055));
    NSButton *settings=button(_home,NSMakeRect(399,10,32,36),@"",@"gearshape",self,@selector(settings));
    settings.toolTip=@"Settings"; [settings setAccessibilityLabel:@"Settings"];
    NSMutableArray *tabs=[NSMutableArray array];
    int positions[]={12,82,161,242,337,428};
    for (int i=0;i<5;i++) {
        NSString *name=@[@"All",@"Text",@"Links",@"Images",@"Saved"][i];
        NSButton *b=button(_home,NSMakeRect(positions[i],55,positions[i+1]-positions[i]-3,29),
            [@" " stringByAppendingString:name],@[@"square.3.layers.3d",@"text.alignleft",@"link",@"photo",@"bookmark"][i],self,@selector(tab:));
        b.tag=i; [tabs addObject:b];
    }
    _tabs=tabs;
    for (int y=91;y<=500;y+=409) {
        NSView *line=[[NSView alloc] initWithFrame:NSMakeRect(0,y,440,1)];
        [_home addSubview:line]; rounded(line,0,wash(_light,.09));
    }
    _scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(8,98,424,396)];
    _scroll.drawsBackground=NO; _scroll.hasVerticalScroller=YES;
    _scroll.scrollerStyle=NSScrollerStyleOverlay; _scroll.autohidesScrollers=YES;
    _scroll.verticalLineScroll=44; _scroll.automaticallyAdjustsContentInsets=NO;
    _list=[[Canvas alloc] initWithFrame:NSMakeRect(0,0,424,396)];
    _scroll.documentView=_list; [_home addSubview:_scroll];
    _scroll.contentView.postsBoundsChangedNotifications=YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrollChanged:)
        name:NSViewBoundsDidChangeNotification object:_scroll.contentView];
    [self selectTab:lastTab];
}
- (void)tab:(NSButton *)sender { [self selectTab:categories()[sender.tag]]; [self makeFirstResponder:_search]; }
- (void)selectTab:(NSString *)category {
    lastTab=category;
    for (NSButton *b in _tabs) {
        BOOL current=[categories()[b.tag] isEqual:category];
        b.contentTintColor=current?accent(_light):muted(_light);
        b.attributedTitle=[[NSAttributedString alloc] initWithString:b.title attributes:@{
            NSForegroundColorAttributeName:b.contentTintColor,NSFontAttributeName:font(12)}];
        rounded(b,8,current?[accent(_light) colorWithAlphaComponent:.12]:NSColor.clearColor);
        [b setAccessibilityValue:current?@"Selected":@""];
    }
    _search.placeholderString=self.saved ? @"Search saved snippets…" : @"Search clipboard and apps…";
    [_search setAccessibilityLabel:_search.placeholderString];
    [_home viewWithTag:630].hidden=!self.saved;
    if (self.saved && ![_home viewWithTag:630]) {
        NSButton *add=button(_home,NSMakeRect(14,96,134,29),@" New snippet",@"plus",self,@selector(addSnippet));
        add.tag=630; add.contentTintColor=accent(_light);
    }
    _scroll.frame=self.saved ? NSMakeRect(8,134,424,360) : NSMakeRect(8,98,424,396);
    [self resetList];
}
- (void)resetList {
    _selected=-1;
    _buttons=nil;
    if (_copiedManually) _footer.hidden=YES;
    _copiedManually=NO;
    [_scroll.contentView scrollToPoint:NSZeroPoint];
    [self refresh];
}
- (void)clearQuery {
    _search.stringValue=@"";
    [self makeFirstResponder:_search];
    [self resetList];
}
- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object==_search) [self resetList];
}
- (void)historyChanged {
    if (self.saved) return;
    if (_dirty) return;
    _dirty=YES;
    __weak ClipboardPanel *weak=self;
    dispatch_async(dispatch_get_main_queue(),^{
        if (weak==panel && weak.dirty) [weak refresh];
    });
}
- (NSRect)rowFrame:(NSInteger)index {
    return NSMakeRect(0,index*_rowHeight,_list.bounds.size.width,_rowHeight);
}
- (void)scrollChanged:(NSNotification *)note {
    if (!_buttons || !_rows.count) return;
    NSRect bounds=_scroll.contentView.bounds;
    NSInteger first=MAX(0,(NSInteger)floor(NSMinY(bounds)/_rowHeight)-1);
    NSInteger end=MIN((NSInteger)_rows.count,(NSInteger)ceil(NSMaxY(bounds)/_rowHeight)+1);
    if (end<=first) return;
    NSRange next=NSMakeRange(first,end-first);
    if (NSEqualRanges(next,_rendered)) return;
    _rendered=next;
    for (NSNumber *key in _buttons.allKeys) {
        if (NSLocationInRange(key.unsignedIntegerValue,next)) continue;
        [_buttons[key] removeFromSuperview];
        [_buttons removeObjectForKey:key];
    }
    for (NSInteger idx=first;idx<end;idx++) {
        if (_buttons[@(idx)]) continue;
        Clip *clip=_rows[idx];
        ClipRow *row=[[ClipRow alloc] initWithFrame:[self rowFrame:idx]];
        row.clip=clip; row.light=_light; row.tag=idx; row.cache=_images;
        row.target=self; row.action=@selector(choose:);
        row.quick=_quick; row.selected=idx==_selected; row.lead=idx==0 && _selected==-1;
        row.query=_rowQuery; row.path=[clip.kind isEqual:@"image"] ? [history fileFor:clip] : nil;
        if (row.path && NSIntersectsRect(row.frame,bounds)) [_images image:row.path priority:NO];
        [row prepare];
        _buttons[@(idx)]=row;
        [_list addSubview:row];
    }
}
- (void)revealSelection {
    if (_selected>=0 && _selected<_rows.count) [_list scrollRectToVisible:[self rowFrame:_selected]];
    [self scrollChanged:nil];
}
- (void)refresh {
    _dirty=NO;
    BOOL hadClips=_clipCount>0, hadRows=_rows.count>0, hadQuery=_rowQuery.length>0;
    NSString *query=[_search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    _clearSearch.hidden=!query.length;
    Clip *old=_selected>=0 && _selected<_rows.count ? _rows[_selected] : nil;
    NSInteger position=_selected;
    NSArray *clips=[history search:query category:lastTab];
    _clipCount=clips.count;
    _rows=query.length && !self.saved ? [clips arrayByAddingObjectsFromArray:applications(query)] : clips;
    if (old) {
        NSUInteger i=[_rows indexOfObjectPassingTest:^BOOL(Clip *obj,NSUInteger idx,BOOL *stop) {
            return old.target ? [old.target isEqual:obj.target] : old.key==obj.key && [old.hashKey isEqual:obj.hashKey];
        }];
        if (i==NSNotFound && _look && !_look.hidden) [self closePreview];
        _selected=i==NSNotFound ? MIN(position,(NSInteger)_rows.count-1) : (NSInteger)i;
    }
    _rowHeight=self.saved?40:44;
    _rowQuery=query;
    _buttons=nil;
    _list.subviews=@[];
    CGFloat width=_scroll.contentSize.width;
    _list.frame=NSMakeRect(0,0,width,MAX(_scroll.contentSize.height,_rows.count*_rowHeight));
    _rendered=NSMakeRange(0,0);
    _buttons=[NSMutableDictionary dictionary];
    if (!_rows.count) {
        NSString *title=query.length?@"No matches":self.saved?@"No saved snippets":@"Your clipboard is empty";
        NSString *hint=query.length?@"Try a different search.":self.saved?@"Save a copy or add a new snippet.":
            [_prefs[@"monitoring"] boolValue]?@"Copy text, a link or an image to get started.":@"Turn on monitoring in Settings.";
        label(_list,title,NSMakeRect(4,148,416,24),15,ink(_light)).alignment=NSTextAlignmentCenter;
        label(_list,hint,NSMakeRect(4,175,416,22),12,muted(_light)).alignment=NSTextAlignmentCenter;
    }
    [self revealSelection];
    if (_look && !_look.hidden) [self updatePreviewHeader];
    if (!_footer || _footer.hidden || hadClips!=(_clipCount>0) || hadRows!=(_rows.count>0) || hadQuery!=(query.length>0))
        [self drawFooter];
}
- (void)confirmCopy {
    NSTimeInterval receipt=_copyFeedback=NSProcessInfo.processInfo.systemUptime;
    [self drawFooter];
    __weak ClipboardPanel *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (weak!=panel || weak.copyFeedback!=receipt) return;
        weak.copyFeedback=0;
        [weak drawFooter];
    });
}
- (void)drawFooter {
    [_footer removeFromSuperview];
    _footer=[[Canvas alloc] initWithFrame:NSMakeRect(0,501,440,39)];
    [_home addSubview:_footer];
    if (_copyFeedback && !_copiedManually) {
        NSTextField *receipt=label(_footer,@"✓ Copied",NSMakeRect(14,10,72,20),12,accent(_light));
        [receipt setAccessibilityLabel:@"Copied"];
    } else {
        NSView *dot=[[NSView alloc] initWithFrame:NSMakeRect(15,17,5,5)];
        [_footer addSubview:dot]; rounded(dot,2.5,rgb(0xfb923c));
        centeredLabel(_footer,@"mnml",NSMakeRect(25,0,42,39),13,ink(_light));
    }
    BOOL paste=[_prefs[@"autoPaste"] boolValue];
    if (paste && (_copiedManually || !pasteAllowed())) {
        if (_copiedManually) {
            label(_footer,@"Copied · Esc then ⌘V",NSMakeRect(90,11,160,20),12,ink(_light));
            if (!pasteAllowed()) {
                NSButton *allow=button(_footer,NSMakeRect(244,4,183,30),@"Allow Accessibility ↗",nil,self,@selector(permissions));
                allow.contentTintColor=accent(_light);
            }
        } else {
            button(_footer,NSMakeRect(90,4,338,30),@"Allow Accessibility for auto-paste ↗",nil,self,@selector(permissions));
        }
        return;
    }
    if (stagedUpdate) {
        button(_footer,NSMakeRect(156,4,271,30),updateState,nil,self,@selector(checkUpdates));
        return;
    }
    NSArray *hints=@[@[_rowQuery.length?@"Esc":_clipCount?@"Space":@"Esc",_rowQuery.length?@"Clear":_clipCount?@"Preview":@"Hide"],
        _clipCount && paste ? @[@"Shift ↩",@"Copy"] : @[], _clipCount ? @[@"Ctrl 1–9",paste?@"Paste":@"Copy"] :
        _rows.count ? @[@"↩",@"Open"] : @[]];
    CGFloat right=428;
    for (NSArray *pair in hints) {
        if (!pair.count) continue;
        CGFloat w=ceil([pair[1] sizeWithAttributes:@{NSFontAttributeName:font(11)}].width)+5;
        right-=w;
        centeredLabel(_footer,pair[1],NSMakeRect(right,0,w,39),11,muted(_light));
        w=ceil([pair[0] sizeWithAttributes:@{NSFontAttributeName:font(11)}].width)+12;
        right-=w+4;
        NSView *key=[[NSView alloc] initWithFrame:NSMakeRect(right,10,w,19)];
        [_footer addSubview:key]; rounded(key,5,wash(_light,.07));
        centeredLabel(key,pair[0],key.bounds,11,ink(_light));
        right-=14;
    }
}
- (void)permissions {
    [self dismiss];
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)focusRow:(NSInteger)index {
    NSInteger old=MAX(_selected,0);
    _selected=MAX(-1,MIN(index,(NSInteger)_rows.count-1));
    if (!_rows.count) return;
    for (NSNumber *n in @[@(old),@(MAX(0,_selected))]) {
        ClipRow *row=_buttons[n];
        row.selected=_selected==n.integerValue; row.lead=_selected<0 && !n.integerValue; row.needsDisplay=YES;
    }
    if (_selected>=0) [self revealSelection];
    else [self makeFirstResponder:_search];
}
- (void)choose:(ClipRow *)row {
    if (row.tag>=_rows.count || row.clip!=_rows[row.tag]) return;
    [self chooseIndex:row.tag copyOnly:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift)!=0];
}
- (void)chooseIndex:(NSInteger)idx copyOnly:(BOOL)copyOnly {
    if (idx<0 || idx>=_rows.count) return;
    Clip *clip=_rows[idx];
    if (clip.target) {
        NSURL *url=appURL(clip);
        if (url) { [self dismiss]; [NSWorkspace.sharedWorkspace openURL:url]; }
        else NSBeep();
        return;
    }
    if (![history restore:clip.key saved:self.saved]) { NSBeep(); return; }
    if (copyOnly || ![_prefs[@"autoPaste"] boolValue]) {
        if (self.saved) { _selected=-1; [self refresh]; }
        [self confirmCopy];
        return;
    }
    NSRunningApplication *target=_target;
    if (!pasteAllowed() || !target || target.terminated || target.processIdentifier==getpid()) {
        _copiedManually=YES;
        [self drawFooter];
        return;
    }
    NSPasteboard *board=history.board;
    NSInteger count=history.change;
#ifdef MNML_TEST
    // Never post synthetic paste to a user's application or the system board.
    if (!testReceiver || board==NSPasteboard.generalPasteboard ||
        target.processIdentifier!=testReceiver) { [self dismiss]; return; }
#endif
    NSUInteger generation=++pasteGeneration;
    [self dismiss];
    [target activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    awaitPasteTarget(target,board,count,generation,NSProcessInfo.processInfo.systemUptime+.85,NO);
}
- (void)rowTool:(NSButton *)sender {
    ClipRow *row=(ClipRow *)sender.superview;
    if (row.tag>=_rows.count || row.clip!=_rows[row.tag]) return;
    if ([sender.identifier isEqual:@"trash"]) {
        if (!row.armed) {
            row.armed=YES; sender.image=symbol(@"checkmark",13); sender.contentTintColor=NSColor.systemRedColor;
            sender.toolTip=@"Confirm delete";
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                row.armed=NO; sender.image=symbol(@"trash",13); sender.contentTintColor=muted(row.light); sender.toolTip=@"Delete";
            });
            return;
        }
        if (![history remove:row.clip]) NSBeep();
    } else if ([sender.identifier isEqual:@"pin"]) {
        if (![history pin:row.clip]) NSBeep();
    } else {
        NSString *text=[history page:0 of:row.clip more:NULL];
        if (![history save:text label:@""]) { NSBeep(); return; }
        sender.image=symbol(@"checkmark",13); sender.contentTintColor=accent(_light);
        sender.enabled=NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
            sender.image=symbol(@"bookmark",13); sender.contentTintColor=muted(row.light); sender.enabled=YES;
        });
        return;
    }
    [self refresh];
}

- (void)sendEvent:(NSEvent *)e {
    BOOL shift=(e.modifierFlags & NSEventModifierFlagShift)!=0;
    BOOL ctrl=(e.modifierFlags & NSEventModifierFlagControl)!=0;
    BOOL option=(e.modifierFlags & NSEventModifierFlagOption)!=0;
    BOOL cmd=(e.modifierFlags & NSEventModifierFlagCommand)!=0;
    if (e.type==NSEventTypeFlagsChanged && _quick!=(ctrl&&!cmd&&!shift&&!option)) {
        _quick=ctrl&&!cmd&&!shift&&!option;
        for (ClipRow *row in _buttons.allValues) { row.quick=_quick; [row showTools]; }
    }
    if (e.type==NSEventTypeLeftMouseDown && !_overlay && (!_look || _look.hidden) &&
        NSPointInRect([self.contentView convertPoint:e.locationInWindow fromView:nil],_search.frame)) [self focusRow:-1];
    if (e.type!=NSEventTypeKeyDown || ([self.firstResponder isKindOfClass:NSTextView.class] && [(NSTextView *)self.firstResponder hasMarkedText])) {
        [super sendEvent:e]; return;
    }
    unsigned short key=e.keyCode;
    BOOL enter=key==kVK_Return || key==kVK_ANSI_KeypadEnter;
    if (cmd) {
        if (key==kVK_ANSI_Comma && !_overlay && (!_look || _look.hidden)) { [self settings]; return; }
        NSDictionary *edits=@{@"a":@"selectAll:",@"c":@"copy:",@"v":@"paste:",@"x":@"cut:",@"z":shift?@"redo:":@"undo:"};
        NSString *action=edits[e.charactersIgnoringModifiers.lowercaseString];
        if (action && _look && !_look.hidden && !_reader.hidden &&
            ([action isEqual:@"selectAll:"] || [action isEqual:@"copy:"])) {
            [NSApp sendAction:NSSelectorFromString(action) to:_text from:self]; return;
        }
        if (action && [NSApp sendAction:NSSelectorFromString(action) to:nil from:self]) return;
        [super sendEvent:e]; return;
    }
    if (_overlay) {
        if (key==kVK_Escape) [self done];
        else if (enter && ctrl && _editor) [self saveSnippet];
        else if (enter && _limit.currentEditor) [self commitLimit];
        else [super sendEvent:e];
        return;
    }
    if (_look && !_look.hidden) {
        if (key==kVK_Escape || (key==kVK_Space && !shift && !option)) { if (!e.isARepeat) [self closePreview]; }
        else if (key==kVK_LeftArrow || key==kVK_RightArrow) [self movePreview:key==kVK_RightArrow?1:-1 pages:option];
        else if (enter && _ready && !e.isARepeat) [self activatePreview:shift];
        else if (!_reader.hidden) {
            if (key==kVK_PageDown) [_text pageDown:nil];
            else if (key==kVK_PageUp) [_text pageUp:nil];
            else if (key==kVK_DownArrow) [_reader.contentView scrollToPoint:NSMakePoint(0,MIN(MAX(0,_text.frame.size.height-450),_reader.contentView.bounds.origin.y+32))];
            else if (key==kVK_UpArrow) [_reader.contentView scrollToPoint:NSMakePoint(0,MAX(0,_reader.contentView.bounds.origin.y-32))];
            else [super sendEvent:e];
        }
        return;
    }
    if (ctrl && key==kVK_Tab) {
        NSUInteger n=[categories() indexOfObject:lastTab];
        [self selectTab:categories()[(n+(shift?4:1))%5]];
        [self makeFirstResponder:_search]; return;
    }
    if (ctrl && !shift && !option) {
        NSInteger digit=e.charactersIgnoringModifiers.integerValue;
        if (digit>=1 && digit<=9) {
            if (!e.isARepeat && digit<=_clipCount) [self chooseIndex:digit-1 copyOnly:NO];
            return;
        }
    }
    if ([_tabs containsObject:(id)self.firstResponder] && (key==kVK_LeftArrow || key==kVK_RightArrow)) {
        NSUInteger next=([categories() indexOfObject:lastTab]+(key==kVK_LeftArrow?4:1))%5;
        [self selectTab:categories()[next]]; [self makeFirstResponder:_tabs[next]]; return;
    }
    if ([self.firstResponder isKindOfClass:NSButton.class] && (enter || key==kVK_Space)) {
        [(NSButton *)self.firstResponder performClick:nil]; return;
    }
    if (key==kVK_Escape) {
        if (_search.stringValue.length && !_copiedManually) [self clearQuery]; else [self dismiss];
    } else if (key==kVK_DownArrow || key==kVK_UpArrow) {
        [self focusRow:_selected+(key==kVK_UpArrow?-1:1)];
    } else if ((ctrl || _selected>=0) && (key==kVK_Home || key==kVK_End)) {
        [self focusRow:key==kVK_Home?0:(NSInteger)_rows.count-1];
    } else if (enter) {
        if (!e.isARepeat) [self chooseIndex:MAX(_selected,0) copyOnly:shift];
    } else if (key==kVK_Space && (!_search.stringValue.length || _selected>=0) && !shift && !ctrl && !option) {
        if (!e.isARepeat && MAX(_selected,0)<_clipCount) [self preview:MAX(0,_selected) page:0];
    } else if ((key==kVK_ForwardDelete || key==kVK_Delete) && _selected>=0 && _selected<_clipCount) {
        if (!e.isARepeat && [history remove:_rows[_selected]]) [self refresh];
    } else {
        if (!_search.currentEditor && key!=kVK_Tab) [self focusRow:-1];
        [super sendEvent:e];
    }
}
#include "panel-preview.inc"
#include "panel-settings.inc"
@end
