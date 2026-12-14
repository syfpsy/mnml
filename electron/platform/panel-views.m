// Layout is in AppKit points, matching the 440 × 540 compact panel.
static NSColor *rgb(int value) {
    return [NSColor colorWithSRGBRed:((value>>16)&255)/255.0 green:((value>>8)&255)/255.0 blue:(value&255)/255.0 alpha:1];
}
static NSColor *ink(BOOL light) { return rgb(light ? 0x15151a : 0xe8e8e6); }
static NSColor *muted(BOOL light) { return rgb(light ? 0x565660 : 0x9494a0); }
static NSColor *accent(BOOL light) { return rgb(light ? 0x047857 : 0x34d399); }
static NSColor *wash(BOOL light,CGFloat opacity) {
    return [(light ? NSColor.blackColor : NSColor.whiteColor) colorWithAlphaComponent:opacity];
}
static NSFont *font(CGFloat size) { return [NSFont systemFontOfSize:size weight:NSFontWeightMedium]; }
static NSImage *symbol(NSString *name, CGFloat size) {
    return [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
static void box(NSRect frame,CGFloat radius,NSColor *fill,NSColor *stroke) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(frame,.5,.5) xRadius:radius yRadius:radius];
    if (fill) { [fill setFill]; [path fill]; }
    if (stroke) { [stroke setStroke]; [path stroke]; }
}
static void drawText(NSString *text,NSRect frame,CGFloat size,NSColor *color,NSTextAlignment align,NSString *term) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSString *line = text;
    if ([text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location!=NSNotFound)
        line = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    NSMutableAttributedString *string = [[NSMutableAttributedString alloc] initWithString:line ?: @"" attributes:
        @{NSFontAttributeName:font(size),NSForegroundColorAttributeName:color,NSParagraphStyleAttributeName:style}];
    for (NSString *word in [term componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
        if (word.length < 2) continue;
        NSRange match = [line rangeOfString:word options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch];
        if (match.location!=NSNotFound && match.length)
            [string addAttribute:NSBackgroundColorAttributeName value:[rgb(0xfbbf24) colorWithAlphaComponent:.25] range:match];
    }
    if (frame.size.height>30) {
        style.lineBreakMode=NSLineBreakByWordWrapping;
        [string addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0,string.length)];
        [string drawWithRect:frame options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingTruncatesLastVisibleLine context:nil];
    } else [string drawInRect:frame];
}
static NSString *age(long long ms) {
    long long n = ((long long)(NSDate.date.timeIntervalSince1970*1000)-ms)/60000;
    if (n<1) return @"now";
    return [NSString stringWithFormat:@"%lld%@",n<60?n:n<1440?n/60:n<10080?n/1440:n<43200?n/10080:n/43200,
        n<60?@"m":n<1440?@"h":n<10080?@"d":n<43200?@"w":@"mo"];
}
static NSString *fileSize(long long bytes) {
    if (bytes>=1048576) return [NSString stringWithFormat:@"%.1f MB",bytes/1048576.];
    if (bytes>=1024) return [NSString stringWithFormat:@"%.0f KB",bytes/1024.];
    return [NSString stringWithFormat:@"%lld B",bytes];
}
static NSTextField *label(NSView *view,NSString *text,NSRect frame,CGFloat size,NSColor *color) {
    NSTextField *v = [NSTextField labelWithString:text ?: @""];
    v.font = font(size); v.textColor = color; v.frame = frame;
    v.lineBreakMode = NSLineBreakByTruncatingTail;
    [view addSubview:v]; return v;
}
static void centeredLabel(NSView *parent,NSString *text,NSRect bounds,CGFloat size,NSColor *color) {
    NSTextField *field=label(parent,text,bounds,size,color);
    field.alignment=NSTextAlignmentCenter;
    [field sizeToFit];
    [field setFrameOrigin:NSMakePoint(round(NSMidX(bounds)-NSWidth(field.frame)/2),
                                     round(NSMidY(bounds)-NSHeight(field.frame)/2))];
}
static NSButton *button(NSView *view,NSRect frame,NSString *title,NSString *icon,id target,SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.bordered = NO; b.frame = frame; b.font = font(12);
    if (icon) {
        b.image = symbol(icon,14);
        b.imageHugsTitle=YES;
        b.imagePosition = title.length ? NSImageLeft : NSImageOnly;
        b.imageScaling = NSImageScaleNone;
    }
    [view addSubview:b]; return b;
}
static void rounded(NSView *view,CGFloat radius,NSColor *color) {
    view.wantsLayer = YES;
    view.layer.cornerRadius = radius;
    view.layer.backgroundColor = color.CGColor;
}
@interface Canvas : NSView
@end
@implementation Canvas
- (BOOL)isFlipped { return YES; }
@end

@interface ClipRow : NSButton
@property Clip *clip;
@property BOOL light, quick, selected, lead, hovering, armed;
@property NSString *query, *path;
@property PanelImages *cache;
@property NSImage *glyph;
@property NSColor *tint;
@property NSArray<NSButton *> *tools;
- (void)prepare;
- (void)showTools;
@end
@implementation ClipRow
- (BOOL)isFlipped { return YES; }
- (void)prepare {
    self.bordered = NO;
    self.title = @"";
    self.focusRingType = NSFocusRingTypeNone;
    [self setAccessibilityLabel:[NSString stringWithFormat:@"%@ %@",_clip.kind,_clip.title]];
    NSString *kind = _clip.kind;
    NSString *s = _clip.title;
    _tint = rgb(_light ? 0x2563eb : 0x60a5fa);
    if ([kind isEqual:@"link"]) { _tint=rgb(_light ? 0x7c3aed : 0xa78bfa); _glyph=symbol(@"link",14); }
    else if ([kind isEqual:@"image"]) { _tint=rgb(0xfb7185); _glyph=symbol(@"photo",14); }
    else if ([kind isEqual:@"saved"]) { _tint=rgb(_light ? 0x0369a1 : 0x38bdf8); _glyph=symbol(@"bookmark",14); }
    else if (_clip.target) {
        _tint=accent(_light);
        NSURL *url = appURL(_clip);
        _glyph = url.isFileURL ? [NSWorkspace.sharedWorkspace iconForFile:url.path] : symbol(@"gearshape",15);
    } else if ([s rangeOfString:@"^#([a-fA-F0-9]{3}|[a-fA-F0-9]{6})$" options:NSRegularExpressionSearch].location!=NSNotFound) {
        NSString *hex = [s substringFromIndex:1];
        if (hex.length==3) hex=[hex stringByReplacingOccurrencesOfString:@"(.)" withString:@"$1$1" options:NSRegularExpressionSearch range:NSMakeRange(0,3)];
        _tint = rgb((int)strtol(hex.UTF8String,NULL,16));
        _glyph = [NSImage new];
    } else if ([s rangeOfString:@"^[^ @]+@[^ @]+\\.[^ @]+$" options:NSRegularExpressionSearch].location!=NSNotFound) _glyph=symbol(@"envelope",14);
    else if ([s rangeOfString:@"^(npm|npx|pnpm|yarn|git|brew|cargo|docker|curl|pip|python3?)\\s" options:NSRegularExpressionSearch].location!=NSNotFound) _glyph=symbol(@"chevron.left.forwardslash.chevron.right",12);
    if (_glyph.isTemplate && !_path) {
        NSImageView *icon = [NSImageView imageViewWithImage:_glyph];
        icon.frame = NSMakeRect(10,(self.bounds.size.height-28)/2,28,28);
        icon.contentTintColor = _tint;
        [self addSubview:icon];
    }
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)showTools {
    BOOL show = _hovering && !_quick && !_clip.target;
    if (show && !_tools) {
        NSMutableArray *tools = [NSMutableArray array];
        NSArray *names = [_clip.kind isEqual:@"saved"] ? @[@"trash"] : [_clip.kind isEqual:@"image"] ?
            @[@"trash",@"pin"] : @[@"trash",@"pin",@"bookmark"];
        for (NSString *name in names) {
            NSString *hint = [name isEqual:@"trash"] ? @"Delete" : [name isEqual:@"pin"] ? (_clip.pinned ? @"Unpin" : @"Pin") : @"Save as snippet";
            NSButton *tool = button(self,NSMakeRect(390-27*(NSInteger)tools.count,(self.bounds.size.height-26)/2,26,26),@"",
                [name isEqual:@"pin"] && _clip.pinned ? @"pin.fill" : name,self.target,@selector(rowTool:));
            tool.identifier=name; tool.toolTip=hint; [tool setAccessibilityLabel:hint];
            tool.contentTintColor=muted(_light);
            [tools addObject:tool];
        }
        _tools=tools;
    }
    for (NSButton *b in _tools) b.hidden=!show;
    self.needsDisplay=YES;
}
- (void)mouseEntered:(NSEvent *)event { _hovering=YES; [self showTools]; }
- (void)mouseExited:(NSEvent *)event { _hovering=NO; [self showTools]; }
- (void)drawRect:(NSRect)dirty {
    CGFloat mid = NSMidY(self.bounds);
    BOOL active = _selected || self.window.firstResponder==self;
    if (active || _hovering || _lead)
        box(self.bounds,9,active?[accent(_light) colorWithAlphaComponent:.1]:wash(_light,.055),active?accent(_light):nil);
    NSRect tile=NSMakeRect(10,mid-14,28,28);
    NSImage *frame = [_cache image:_path priority:NO];
    if (frame || (_clip.target && !_glyph.isTemplate)) {
        NSImage *image=frame ?: _glyph;
        [NSGraphicsContext saveGraphicsState];
        [[NSBezierPath bezierPathWithRoundedRect:tile xRadius:8 yRadius:8] addClip];
        CGFloat scale=28/MAX(1,MIN(image.size.width,image.size.height));
        NSRect dest = NSMakeRect(24-image.size.width*scale/2,mid-image.size.height*scale/2,image.size.width*scale,image.size.height*scale);
        [image drawInRect:dest fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        [NSGraphicsContext restoreGraphicsState];
    } else {
        BOOL swatch = _glyph && !_glyph.isTemplate;
        box(tile,8,swatch ? _tint : [_tint colorWithAlphaComponent:.11],swatch ? wash(_light,.25) : nil);
        if (!_glyph) drawText(@"Aa",NSMakeRect(10,mid-9,28,19),14,_tint,NSTextAlignmentCenter,nil);
        else if (_path) drawText(@"▧",NSMakeRect(10,mid-9,28,19),14,_tint,NSTextAlignmentCenter,nil);
    }
    NSString *detail = _clip.detail;
    if ([_clip.kind isEqual:@"image"] && _clip.bytes) detail=[NSString stringWithFormat:@"%@ · %@",detail,fileSize(_clip.bytes)];
    CGFloat width = _clip.target ? 358 : 274;
    BOOL wrap=[_clip.kind isEqual:@"text"] && [_clip.title sizeWithAttributes:@{NSFontAttributeName:font(13.5)}].width>width;
    drawText(_clip.title,NSMakeRect(49,mid-(wrap?17:detail.length?16:9),width,wrap?35:18),13.5,ink(_light),NSTextAlignmentNatural,_query);
    if (detail.length) drawText(detail,NSMakeRect(49,mid+1,width,16),11.5,muted(_light),NSTextAlignmentNatural,_query);
    if (_clip.target || (_hovering && !_quick)) return;
    if (_clip.pinned) drawText(@"●",NSMakeRect(319,mid-7,10,14),10,rgb(0xf59e0b),NSTextAlignmentCenter,nil);
    drawText(age(_clip.timestamp),NSMakeRect(330,mid-7,53,16),11,muted(_light),NSTextAlignmentRight,nil);
    if (self.tag<9) {
        BOOL highlighted=active || _lead;
        NSColor *key=accent(_light);
        box(NSMakeRect(394,mid-10,21,20),5,_quick ? key : highlighted ? [key colorWithAlphaComponent:.13] : wash(_light,.05),
            highlighted ? [key colorWithAlphaComponent:.28] : wash(_light,.1));
        drawText(@(self.tag+1).stringValue,NSMakeRect(394,mid-7,21,16),11,
            _quick ? rgb(_light?0xffffff:0x0e0f12) : highlighted ? key : muted(_light),NSTextAlignmentCenter,nil);
    }
}
@end
