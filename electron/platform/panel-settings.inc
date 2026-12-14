- (void)sheet:(NSString *)name {
    [_overlay removeFromSuperview];
    _home.hidden=YES;
    _overlay=[[Canvas alloc] initWithFrame:self.contentView.bounds];
    [self.contentView addSubview:_overlay];
    label(_overlay,name,NSMakeRect(22,19,295,26),17,ink(_light));
    [button(_overlay,NSMakeRect(389,13,32,32),@"",@"xmark",self,@selector(done)) setAccessibilityLabel:@"Close"];
}
- (void)done {
    if (_limit) [self commitLimit];
    [_overlay removeFromSuperview]; _overlay=nil;
    _editor=nil; _snippetName=nil; _limit=nil; _updateButton=nil;
    _home.hidden=NO; [self makeFirstResponder:_search];
    [self refresh];
}
- (void)addSnippet {
    [self sheet:@"New snippet"];
    _snippetName=[[NSTextField alloc] initWithFrame:NSMakeRect(22,64,396,30)];
    _snippetName.placeholderString=@"Label (optional)";
    _snippetName.font=font(14); _snippetName.bezelStyle=NSTextFieldRoundedBezel;
    [_overlay addSubview:_snippetName];
    NSScrollView *field=[NSTextView scrollableTextView];
    field.frame=NSMakeRect(22,112,396,340);
    _editor=(NSTextView *)field.documentView;
    _editor.font=[NSFont systemFontOfSize:14]; _editor.textContainerInset=NSMakeSize(8,10);
    _editor.richText=NO; _editor.automaticQuoteSubstitutionEnabled=NO; _editor.automaticDashSubstitutionEnabled=NO;
    [_editor setAccessibilityLabel:@"Snippet content"];
    [_overlay addSubview:field];
    label(_overlay,@"Paste or type text  ·  Up to 65,536 characters",NSMakeRect(22,462,388,19),12,muted(_light));
    button(_overlay,NSMakeRect(189,491,90,30),@"Cancel",nil,self,@selector(done));
    rounded(button(_overlay,NSMakeRect(291,491,127,30),@"Ctrl ↩   Save",nil,self,@selector(saveSnippet)),8,[accent(_light) colorWithAlphaComponent:.16]);
    [self makeFirstResponder:_snippetName];
}
- (void)saveSnippet {
    if (![history save:_editor.string label:_snippetName.stringValue]) { NSBeep(); return; }
    [self done]; [self clearQuery];
}
- (void)settings {
    [self sheet:@"Settings"];
    NSArray *titles=@[@"Monitor clipboard",@"Auto-paste on restore",@"Launch on startup",@"Light theme"];
    NSArray *keys=@[@"monitoring",@"autoPaste",@"launchOnStartup",@"lightTheme"];
    NSArray *hints=@[@"Keep copied text, links and images.",@"Shift-click to copy without pasting.",@"Start mnml when you log in.",@"Use a lighter background."];
    for (NSInteger i=0;i<4;i++) {
        CGFloat y=57+i*48;
        label(_overlay,titles[i],NSMakeRect(22,y,315,19),13,ink(_light));
        label(_overlay,hints[i],NSMakeRect(22,y+18,320,17),11.5,muted(_light));
        NSSwitch *toggle=[[NSSwitch alloc] initWithFrame:NSMakeRect(366,y+5,52,26)];
        toggle.identifier=keys[i]; toggle.state=[_prefs[keys[i]] boolValue];
        toggle.target=self; toggle.action=@selector(toggle:);
        [toggle setAccessibilityLabel:titles[i]];
        [_overlay addSubview:toggle];
    }
    label(_overlay,@"History size",NSMakeRect(22,250,210,20),13,ink(_light));
    label(_overlay,@"Lower limits remove old copies. Pins stay.",NSMakeRect(22,268,300,17),11.5,muted(_light));
    _limit=[[NSTextField alloc] initWithFrame:NSMakeRect(350,252,68,26)];
    _limit.stringValue=[_prefs[@"maxItems"] stringValue];
    _limit.alignment=NSTextAlignmentCenter; _limit.delegate=self;
    [_limit setAccessibilityLabel:@"History size"];
    [_overlay addSubview:_limit];
    label(_overlay,@"Storage folder",NSMakeRect(22,310,140,20),13,ink(_light));
    NSButton *folder=button(_overlay,NSMakeRect(22,336,396,28),history.directory,@"folder",self,@selector(reveal));
    folder.alignment=NSTextAlignmentLeft; folder.lineBreakMode=NSLineBreakByTruncatingMiddle;
    folder.toolTip=history.directory;
    rounded(folder,6,wash(_light,.07));
    button(_overlay,NSMakeRect(296,305,122,27),@"Choose folder…",nil,self,@selector(pick));
    if (![history.directory isEqual:history.profile]) button(_overlay,NSMakeRect(212,305,78,27),@"Reset",nil,self,@selector(reset));
    label(_overlay,@"Use synced folders on one device at a time.",NSMakeRect(22,372,395,18),11.5,muted(_light));
    label(_overlay,@"Updates",NSMakeRect(22,409,130,20),13,ink(_light));
    _updateButton=button(_overlay,NSMakeRect(205,404,213,28),updateState,nil,self,@selector(checkUpdates));
    _updateButton.contentTintColor=accent(_light);
    NSString *version=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"dev";
    label(_overlay, [@"mnml  " stringByAppendingString:version],NSMakeRect(22,447,138,19),11.5,muted(_light));
    button(_overlay,NSMakeRect(272,440,146,28),@"info@nxyz.art",nil,self,@selector(contact));
    NSButton *clear=button(_overlay,NSMakeRect(14,488,123,32),@"Clear history",nil,self,@selector(clear:));
    clear.contentTintColor=NSColor.systemRedColor;
    NSButton *done=button(_overlay,NSMakeRect(331,488,87,32),@"Done",nil,self,@selector(done));
    rounded(done,8,[accent(_light) colorWithAlphaComponent:.15]);
    [self makeFirstResponder:done];
}
- (void)contact { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"mailto:info@nxyz.art"]]; }
- (void)commitLimit {
    NSInteger n=_limit.integerValue;
    if (n>0 && n<=1000 && n!=[_prefs[@"maxItems"] integerValue]) {
        if (![history update:@"maxItems" value:@(n)]) NSBeep();
        _prefs=history.preferences;
    }
    _limit.stringValue=[_prefs[@"maxItems"] stringValue];
}
- (void)controlTextDidEndEditing:(NSNotification *)note {
    if (note.object==_limit) [self commitLimit];
}
- (void)toggle:(NSSwitch *)sender {
    if (![history update:sender.identifier value:@(sender.state==NSControlStateValueOn)]) { NSBeep(); sender.state=!sender.state; return; }
#ifndef MNML_TEST
    if ([sender.identifier isEqual:@"launchOnStartup"]) syncLogin(history.login);
#endif
    NSString *q=_search.stringValue;
    [self build]; _search.stringValue=q; [self settings];
}
- (void)clear:(NSButton *)sender {
    if (!sender.tag) {
        sender.title=@"Confirm clear"; sender.tag=1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3500*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            sender.title=@"Clear history"; sender.tag=0;
        });
        return;
    }
    if (![history clearHistory]) { NSBeep(); return; }
    [_images clear]; _textIdentity=nil; _text.string=@"";
    sender.title=@"Cleared"; sender.enabled=NO;
}
- (void)reveal { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:history.directory]]; }
- (void)changeFolder:(NSString *)path {
    if (!path || [path isEqual:history.directory]) return;
    BOOL adopt=[NSFileManager.defaultManager fileExistsAtPath:[path stringByAppendingPathComponent:@"mnml.sqlite"]];
    NSAlert *alert=[NSAlert new];
    alert.messageText=adopt?@"Use existing history?":@"Copy history to this folder?";
    alert.informativeText=adopt?@"The current folder stays intact. mnml will use the history and settings in the selected folder.":
        @"The current folder stays intact. The new folder will contain your clipboard history and saved snippets.";
    [alert addButtonWithTitle:@"Continue"]; [alert addButtonWithTitle:@"Cancel"];
    alert.window.level=self.level+1;
    if ([alert runModal]!=NSAlertFirstButtonReturn) return;
    if (![history useFolder:path]) {
        NSAlert *error=[NSAlert new]; error.messageText=@"Could not open this storage folder.";
        error.window.level=self.level+1; [error runModal]; return;
    }
#ifndef MNML_TEST
    syncLogin(history.login);
#endif
    [_images clear]; [self build]; [self settings];
}
- (void)reset { [self changeFolder:history.profile]; }
- (void)pick {
    NSOpenPanel *picker=[NSOpenPanel openPanel];
    picker.canChooseFiles=NO; picker.canChooseDirectories=YES; picker.canCreateDirectories=YES;
    picker.level=self.level+1;
    if ([picker runModal]==NSModalResponseOK) [self changeFolder:picker.URL.path];
}
- (void)checkUpdates { if (stagedUpdate) installRelease(); else checkVersion(); }
