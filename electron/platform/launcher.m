// Only launch entries from installed application roots or the compiled catalog.
// Clipboard text and search strings are never passed to a command interpreter.
static void scanApps(NSMutableArray *entries, NSString *root, int depth) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *file in [fm contentsOfDirectoryAtPath:root error:nil]) {
        if ([file hasPrefix:@"."]) continue;
        NSString *path = [root stringByAppendingPathComponent:file];
        if ([file.pathExtension.lowercaseString isEqual:@"app"]) {
            [entries addObject:@{@"name":file.stringByDeletingPathExtension,@"command":path,@"kind":@"app"}];
        } else if (depth && [[[fm attributesOfItemAtPath:path error:nil] fileType] isEqual:NSFileTypeDirectory]) {
            scanApps(entries,path,depth-1);
        }
    }
}

static NSInteger scoreName(NSString *name,NSString *term) {
    if ([name isEqual:term]) return 100;
    if ([name hasPrefix:term]) return 85;
    if ([name containsString:term]) return 70;
    if (term.length < 2) return 0;
    NSCharacterSet *separator = NSCharacterSet.alphanumericCharacterSet.invertedSet;
    NSMutableString *simple = [NSMutableString string], *initials = [NSMutableString string];
    for (NSString *part in [name componentsSeparatedByCharactersInSet:separator]) if (part.length) {
        [simple appendString:part];
        [initials appendString:[part substringToIndex:1]];
    }
    if ([simple hasPrefix:term]) return 84;
    if ([initials hasPrefix:term]) return 42;
    if ([term containsString:@" "]) {
        for (NSString *word in [term componentsSeparatedByString:@" "]) if (word.length && ![name containsString:word]) return 0;
        return 55;
    }
    NSUInteger j=0;
    for (NSUInteger i=0;i<simple.length && j<term.length;i++)
        if ([term characterAtIndex:j]==[simple characterAtIndex:i]) j++;
    return j==term.length ? 28 : 0;
}

static NSArray<Clip *> *applications(NSString *term) {
    static NSArray *index;
    static NSTimeInterval built;
    if (!index || NSDate.timeIntervalSinceReferenceDate-built > 300) {
        NSMutableArray *items = [NSJSONSerialization JSONObjectWithData:[MNML_SHORTCUTS dataUsingEncoding:NSUTF8StringEncoding]
            options:NSJSONReadingMutableContainers error:nil];
        for (NSString *root in @[@"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"], @"/System/Applications"])
            scanApps(items,root,1);
        index = items;
        built = NSDate.timeIntervalSinceReferenceDate;
    }
    NSMutableArray *matches = [NSMutableArray array];
    term = term.lowercaseString;
    for (NSDictionary *app in index) {
        NSInteger score = scoreName([app[@"name"] lowercaseString],term);
        for (NSString *alias in app[@"aliases"]) {
            NSInteger match = scoreName(alias,term)-1;
            score = MAX(score,match);
        }
        if (score>0) [matches addObject:@[@(score),app]];
    }
    [matches sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        NSComparisonResult order = [b[0] compare:a[0]];
        if (!order) order = [b[1][@"kind"] compare:a[1][@"kind"]];
        return order ?: [a[1][@"name"] localizedCaseInsensitiveCompare:b[1][@"name"]];
    }];
    NSMutableArray *results = [NSMutableArray array];
    NSMutableSet *names = [NSMutableSet set];
    for (NSArray *match in matches) {
        NSDictionary *app = match[1];
        if ([names containsObject:app[@"name"]]) continue;
        [names addObject:app[@"name"]];
        Clip *clip = [Clip new];
        clip.title = app[@"name"]; clip.kind = app[@"kind"]; clip.target = app[@"command"];
        clip.detail = [clip.kind isEqual:@"setting"] ? @"System Settings" : @"Application";
        [results addObject:clip];
        if (results.count==12) break;
    }
    return results;
}

static NSURL *appURL(Clip *clip) {
    if ([clip.kind isEqual:@"setting"]) return [NSURL URLWithString:clip.target];
    if ([clip.kind isEqual:@"tool"]) return [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:clip.target];
    return [NSURL fileURLWithPath:clip.target];
}
