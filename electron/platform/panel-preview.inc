// ClipboardPanel — a single reusable image view and selectable text reader.
- (void)createReader {
    _look=[[Canvas alloc] initWithFrame:self.contentView.bounds];
    _look.wantsLayer=YES;
    [self.contentView addSubview:_look];
    _look.hidden=YES;
    label(_look,@"Quick Look",NSMakeRect(18,16,90,22),14,ink(_light));
    _metadata=label(_look,@"",NSMakeRect(110,18,153,19),12,muted(_light));
    _previous=button(_look,NSMakeRect(266,10,29,29),@"",@"chevron.left",self,@selector(prevItem));
    _counter=label(_look,@"",NSMakeRect(295,18,64,19),12,muted(_light));
    _counter.alignment=NSTextAlignmentCenter;
    _next=button(_look,NSMakeRect(359,10,29,29),@"",@"chevron.right",self,@selector(nextItem));
    [button(_look,NSMakeRect(397,10,29,29),@"",@"xmark",self,@selector(closePreview)) setAccessibilityLabel:@"Close preview"];
    [_previous setAccessibilityLabel:@"Previous item"]; [_next setAccessibilityLabel:@"Next item"];
    for (int y=49;y<=500;y+=451) {
        NSView *line=[[NSView alloc] initWithFrame:NSMakeRect(0,y,440,1)];
        [_look addSubview:line]; rounded(line,0,wash(_light,.09));
    }
    NSRect frame=NSMakeRect(0,50,440,450);
    _image=[[NSImageView alloc] initWithFrame:frame];
    _image.imageScaling=NSImageScaleProportionallyUpOrDown;
    [_image setAccessibilityLabel:@"Clipboard image"];
    [_look addSubview:_image];
    _reader=[NSTextView scrollableTextView];
    _reader.wantsLayer=YES;
    _reader.frame=frame;
    _reader.drawsBackground=NO;
    _reader.autohidesScrollers=YES;
    _text=(NSTextView *)_reader.documentView;
    _text.editable=NO; _text.selectable=YES; _text.drawsBackground=NO; _text.richText=NO;
    _text.textContainerInset=NSMakeSize(16,18);
    _text.font=[NSFont systemFontOfSize:15]; _text.textColor=ink(_light);
    [_text setAccessibilityLabel:@"Text preview"];
    [_look addSubview:_reader];
    _notice=label(_look,@"",NSMakeRect(15,258,410,24),13,muted(_light));
    _notice.alignment=NSTextAlignmentCenter;
    _pageBack=button(_look,NSMakeRect(12,505,27,29),@"",@"chevron.left",self,@selector(prevPage));
    _pageNext=button(_look,NSMakeRect(113,505,27,29),@"",@"chevron.right",self,@selector(nextPage));
    [_pageBack setAccessibilityLabel:@"Previous page"]; [_pageNext setAccessibilityLabel:@"Next page"];
    _pageLabel=label(_look,@"",NSMakeRect(41,512,70,20),12,muted(_light));
    _pageLabel.alignment=NSTextAlignmentCenter;
    button(_look,NSMakeRect(224,505,106,29),@"Space   Close",nil,self,@selector(closePreview));
    _activate=button(_look,NSMakeRect(333,505,94,29),[_prefs[@"autoPaste"] boolValue]?@"↩   Paste":@"↩   Copy",nil,self,@selector(accept));
}
- (void)displayImage:(NSImage *)image {
    _image.image=image;
    _notice.stringValue=image?@"":@"Preview unavailable. Try another copy.";
    _ready=_activate.enabled=image!=nil;
}
- (void)updatePreviewHeader {
    _counter.stringValue=[NSString stringWithFormat:@"%ld / %ld",_selected+1,_clipCount];
    _previous.enabled=_selected>0; _next.enabled=_selected+1<_clipCount;
}
- (void)preview:(NSInteger)idx page:(NSInteger)page {
    if (idx<0 || idx>=_clipCount || page<0) return;
    if (!_look) [self createReader];
    _selected=idx; _pageIndex=page;
    // Leave the list hierarchy intact below the opaque preview. Rebuilding
    // the search field editor on every Space press is expensive on macOS.
    if (_look.hidden) {
        rounded(_look,0,rgb(_light ? 0xfafaf8 : 0x0e0f12));
        _look.hidden=NO;
        [self.contentView setAccessibilityChildren:@[_look]];
    }
    [self updatePreviewHeader];
    Clip *clip=_rows[idx];
    _previewID=clip.key;
    _previewPath=nil;
    _more=NO;
    _ready=_activate.enabled=NO;
    BOOL picture=[clip.kind isEqual:@"image"];
    _image.hidden=!picture; _reader.hidden=picture;
    _notice.stringValue=@"";
    _metadata.stringValue=picture ? [NSString stringWithFormat:@"%@ · %@",clip.detail,fileSize(clip.bytes)] :
        clip.bytes ? fileSize(clip.bytes) : clip.title;
    if (picture) {
        [self makeFirstResponder:nil];
        _previewPath=[history fileFor:clip];
        NSImage *frame=[_images image:_previewPath priority:YES];
        if (frame || !_previewPath) [self displayImage:frame];
        else { _image.image=nil; _notice.stringValue=@"Loading preview…"; }
    } else {
        _image.image=nil;
        NSString *identity=[NSString stringWithFormat:@"%@-%lld-%@-%ld",clip.kind,clip.key,clip.hashKey,page];
        if (![identity isEqual:_textIdentity]) {
            NSString *body=[history page:page of:clip more:&_more];
            _text.string=body ?: @"";
            _textIdentity=body ? identity : nil;
            if (!body) _notice.stringValue=@"Preview unavailable. Try another copy.";
        } else _more=_pageNext.enabled;
        if (_text.selectedRange.length || _text.selectedRange.location) [_text setSelectedRange:NSMakeRange(0,0)];
        if (_reader.contentView.bounds.origin.y!=0) [_reader.contentView scrollToPoint:NSZeroPoint];
        [self makeFirstResponder:nil];
        _ready=_activate.enabled=_textIdentity!=nil;
    }
    _pageLabel.stringValue=[NSString stringWithFormat:@"Page %ld",page+1];
    _pageNext.hidden=_pageBack.hidden=_pageLabel.hidden=!(_more || page);
    _pageBack.enabled=page>0;
    if (!picture) _pageNext.enabled=_more;
}
- (void)movePreview:(NSInteger)step pages:(BOOL)pages {
    if (!pages) [self preview:_selected+step page:0];
    else if (step<0 || _more) [self preview:_selected page:_pageIndex+step];
}
- (void)prevPage { [self movePreview:-1 pages:YES]; }
- (void)nextPage { [self movePreview:1 pages:YES]; }
- (void)prevItem { [self movePreview:-1 pages:NO]; }
- (void)nextItem { [self movePreview:1 pages:NO]; }
- (void)closePreview {
    _previewPath=nil; _image.image=nil; _look.hidden=YES;
    [self.contentView setAccessibilityChildren:nil];
    [self makeFirstResponder:nil];
    for (ClipRow *row in _buttons.allValues) {
        if (row.lead || row.selected!=(row.tag==_selected)) {
            row.selected=row.tag==_selected; row.lead=NO; row.needsDisplay=YES;
        }
    }
    [self revealSelection];
}
- (void)activatePreview:(BOOL)copy {
    [self closePreview]; [self chooseIndex:_selected copyOnly:copy];
}
- (void)accept { [self activatePreview:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift)!=0]; }
