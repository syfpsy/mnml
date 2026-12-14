#import "history.h"
#import <CommonCrypto/CommonDigest.h>
#import <ImageIO/ImageIO.h>
#import <sqlite3.h>

// Only bind data. Errors do not include clipboard contents or SQL parameters.
static void require(BOOL ok) {
    if (!ok) @throw [NSException exceptionWithName:@"HistoryError" reason:@"Clipboard storage unavailable" userInfo:nil];
}

static NSArray *query(sqlite3 *db, const char *sql, NSArray *args) {
    sqlite3_stmt *q = NULL;
    NSMutableArray *rows = [NSMutableArray array];
    @try {
        require(sqlite3_prepare_v2(db, sql, -1, &q, NULL) == SQLITE_OK);
        int i = 0;
        for (id value in args) {
            i++;
            int rc;
            if (value == NSNull.null) rc = sqlite3_bind_null(q, i);
            else if ([value isKindOfClass:NSNumber.class]) rc = sqlite3_bind_int64(q, i, [value longLongValue]);
            else rc = sqlite3_bind_text(q, i, [value UTF8String], (int)[value lengthOfBytesUsingEncoding:NSUTF8StringEncoding], SQLITE_TRANSIENT);
            require(rc == SQLITE_OK);
        }
        int rc;
        while ((rc = sqlite3_step(q)) == SQLITE_ROW) {
            NSMutableArray *row = [NSMutableArray array];
            for (int c = 0; c < sqlite3_column_count(q); c++) {
                const void *p = sqlite3_column_text(q, c);
                NSString *s = p ? [[NSString alloc] initWithBytes:p length:sqlite3_column_bytes(q,c) encoding:NSUTF8StringEncoding] : nil;
                [row addObject:s ?: @""];
            }
            [rows addObject:row];
        }
        require(rc == SQLITE_DONE);
    } @finally { sqlite3_finalize(q); }
    return rows;
}

static NSString *digest(NSData *data) {
    unsigned char bytes[CC_SHA1_DIGEST_LENGTH];
    require(data.length <= UINT32_MAX);
    CC_SHA1(data.bytes, (CC_LONG)data.length, bytes);
    NSMutableString *hash = [NSMutableString string];
    for (int i=0; i<sizeof(bytes); i++) [hash appendFormat:@"%02x", bytes[i]];
    return hash;
}

static BOOL concealed(NSPasteboardItem *item) {
    NSArray *types = item.types;
    if (!types || [types containsObject:@"org.nspasteboard.ConcealedType"] ||
        [types containsObject:@"org.nspasteboard.TransientType"] ||
        [types containsObject:@"ExcludeClipboardContentFromMonitorProcessing"]) return YES;
    if (![types containsObject:@"CanIncludeInClipboardHistory"]) return NO;
    NSData *value = [item dataForType:@"CanIncludeInClipboardHistory"];
    uint32_t flag = 0;
    if (value.length != 1 && value.length != 4) return YES;
    [value getBytes:&flag length:value.length];
    return flag != 1;
}

static NSData *pngData(NSPasteboardItem *item) {
    if ([item.types containsObject:NSPasteboardTypePNG]) return [item dataForType:NSPasteboardTypePNG];
    NSPasteboardType type = [item availableTypeFromArray:@[NSPasteboardTypeTIFF, @"public.jpeg", @"public.heic"]];
    if (!type) return nil;
    NSData *source = [item dataForType:type];
    require(source.length > 0);
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)source, NULL);
    require(src != NULL);
    NSMutableData *png = [NSMutableData data];
    CGImageDestinationRef dst = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png, CFSTR("public.png"), 1, NULL);
    if (dst) CGImageDestinationAddImageFromSource(dst, src, 0, NULL);
    BOOL ok = dst && CGImageDestinationFinalize(dst);
    if (dst) CFRelease(dst);
    CFRelease(src);
    require(ok);
    return png;
}

@implementation Clip
@end

@implementation History {
    NSPasteboard *_board;
    NSString *_dir, *_path;
    NSInteger _change;
    BOOL _enabled;
}

- (instancetype)initWithProfile:(NSString *)profile board:(NSPasteboard *)board {
    if ((self = [super init])) {
        _profile = profile;
        _board = board;
        _change = board.changeCount; // Do not import the starting clipboard.
    }
    return self;
}

- (BOOL)database:(void (^)(sqlite3 *))work create:(BOOL)create {
    sqlite3 *db = NULL;
    @try {
        require(sqlite3_open_v2(_path.fileSystemRepresentation, &db,
            SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0), NULL) == SQLITE_OK);
        sqlite3_busy_timeout(db, 250);
        work(db);
        return YES;
    } @catch (NSException *error) {
        NSLog(@"mnml: history operation failed, SQLite %d", db ? sqlite3_errcode(db) : -1);
        return NO;
    } @finally {
        if (db) sqlite3_close(db); // Rolls back failed transactions and releases synced folders.
    }
}

- (NSString *)setting:(NSString *)key db:(sqlite3 *)db {
    return [query(db, "SELECT value FROM settings WHERE key=?", @[key]).firstObject firstObject];
}

- (BOOL)configure {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSData *data = [NSData dataWithContentsOfFile:[_profile stringByAppendingPathComponent:@"storage-location.json"]];
    id config = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *candidate = [config isKindOfClass:NSDictionary.class] ? config[@"dataDir"] : nil;
    return [self configureDirectory:[candidate isKindOfClass:NSString.class] && candidate.isAbsolutePath &&
        [fm isReadableFileAtPath:candidate] && [fm isWritableFileAtPath:candidate] ? candidate : _profile];
}

- (BOOL)configureDirectory:(NSString *)directory {
    NSFileManager *fm = NSFileManager.defaultManager;
    _dir = directory;
    _path = [_dir stringByAppendingPathComponent:@"mnml.sqlite"];
    if (![fm createDirectoryAtPath:[_dir stringByAppendingPathComponent:@"images"] withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    return [self database:^(sqlite3 *db) {
        query(db, [self->_dir isEqual:self->_profile] ? "PRAGMA journal_mode=WAL" : "PRAGMA journal_mode=DELETE", @[]);
        query(db, "BEGIN IMMEDIATE", @[]);
        require(sqlite3_exec(db, MNML_SCHEMA, NULL, NULL, NULL) == SQLITE_OK);
        if (sqlite3_table_column_metadata(db, NULL, "items", "pinned_at", NULL,NULL,NULL,NULL,NULL) != SQLITE_OK)
            query(db, "ALTER TABLE items ADD COLUMN pinned_at INTEGER", @[]);
        query(db, "CREATE INDEX IF NOT EXISTS idx_items_recent ON items(pinned_at DESC,updated_at DESC,id DESC)", @[]);
        query(db, "COMMIT", @[]);
        self->_login = ![[self setting:@"launchOnStartup" db:db] isEqual:@"false"];
        self->_enabled = ![[self setting:@"monitoring" db:db] isEqual:@"false"];
    } create:YES];
}

- (NSString *)imagePath:(NSString *)hash {
    require(hash.length == 40 && [hash rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location == NSNotFound);
    return [[_dir stringByAppendingPathComponent:@"images"] stringByAppendingPathComponent:[hash stringByAppendingString:@".png"]];
}

- (NSNumber *)store:(sqlite3 *)db text:(NSString *)text png:(NSData *)png {
    NSData *bytes = png ?: [text dataUsingEncoding:NSUTF8StringEncoding];
    NSString *hash = digest(bytes);
    NSString *path, *title, *url, *host;
    NSString *preview = text;
    if (png) {
        require(png.length >= 24 && !memcmp(png.bytes, "\x89PNG\r\n\x1a\n", 8));
        path = [self imagePath:hash];
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        if (attrs.fileSize != png.length || ![attrs.fileType isEqual:NSFileTypeRegular])
            require([png writeToFile:path options:NSDataWritingAtomic error:nil]);
        title = [NSString stringWithFormat:@"%u×%u", OSSwapBigToHostInt32(((const uint32_t *)png.bytes)[4]),
                                                    OSSwapBigToHostInt32(((const uint32_t *)png.bytes)[5])];
        preview = text = [@"Image · " stringByAppendingString:title];
    } else {
        if (text.length > 280) {
            NSUInteger n = CFStringIsSurrogateHighCharacter([text characterAtIndex:279]) ? 279 : 280;
            preview = [[text substringToIndex:n] stringByAppendingString:@"…"];
        }
        if (text.length <= 2048 && [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound) {
            NSString *lower = text.lowercaseString;
            NSURL *u = [NSURL URLWithString:[lower hasPrefix:@"www."] ? [@"https://" stringByAppendingString:text] : text];
            if (u.host.length && ( [u.scheme.lowercaseString isEqual:@"https"] || [u.scheme.lowercaseString isEqual:@"http"])) {
                url = u.absoluteString;
                host = u.host.lowercaseString;
                if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
            }
        }
    }
    NSNumber *now = @((long long)(NSDate.date.timeIntervalSince1970 * 1000));
    NSArray *result = query(db, "INSERT INTO items(type,content_text,content_url,image_path,title,hostname,preview,hash,byte_size,created_at,updated_at)"
        " VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(hash) DO UPDATE SET updated_at=excluded.updated_at RETURNING id",
        @[png ? @"image" : url ? @"link" : @"text", text, url ?: NSNull.null, path ?: NSNull.null, title ?: NSNull.null,
          host ?: NSNull.null, preview, hash, @(bytes.length), now, now]);
    return @([result[0][0] longLongValue]);
}

- (void)setEnabled:(BOOL)enabled {
    _change = _board.changeCount;
    _enabled = enabled;
}

- (void)poll {
    if (_paused) return;
    NSInteger count = _board.changeCount;
    if (count == _change) return;
    if (!_enabled) { _change = count; return; }
    @try {
        NSArray<NSPasteboardItem *> *items = _board.pasteboardItems;
        if (count != _board.changeCount) return;
        for (NSPasteboardItem *part in items) {
            if (concealed(part)) { _change = count; return; }
        }
        NSPasteboardItem *item = items.firstObject;
        if (!item || count != _board.changeCount) { _change = count; return; }
        NSString *raw = [item stringForType:NSPasteboardTypeString] ?: [item stringForType:NSPasteboardTypeURL];
        NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSData *png = pngData(item);
        if (count != _board.changeCount) return;
        if (!text.length && !png.length) { _change = count; return; }
        NSMutableArray *added = [NSMutableArray array];
        __block NSArray *removed;
        if (![self database:^(sqlite3 *db) {
            query(db, "BEGIN IMMEDIATE", @[]);
            if (![[self setting:@"monitoring" db:db] isEqual:@"false"]) {
                if (text.length) [added addObject:[self store:db text:text png:nil]];
                if (png.length) [added addObject:[self store:db text:nil png:png]];
                NSString *limit = [self setting:@"maxItems" db:db];
                NSInteger max = limit.integerValue > 0 ? MIN(1000, limit.integerValue) : 200;
                removed = query(db, "DELETE FROM items WHERE id IN (SELECT id FROM items WHERE pinned_at IS NULL "
                    "ORDER BY updated_at DESC,id DESC LIMIT -1 OFFSET ?) RETURNING id,hash,type", @[@(max)]);
            }
            query(db, "COMMIT", @[]);
        } create:NO]) return;
        _change = count;
        for (NSNumber *key in added) self.notify([@"added " stringByAppendingString:key.stringValue]);
        for (NSArray *row in removed) {
            self.notify([@"pruned " stringByAppendingString:row[0]]);
            if ([row[2] isEqual:@"image"]) [NSFileManager.defaultManager removeItemAtPath:[self imagePath:row[1]] error:nil];
        }
    } @catch (NSException *exception) { NSLog(@"mnml: clipboard read failed"); }
}

- (NSString *)directory { return _dir; }

- (NSDictionary *)preferences {
    NSMutableDictionary *values = [@{@"autoPaste":@YES, @"monitoring":@(_enabled), @"lightTheme":@NO,
        @"launchOnStartup":@(_login), @"maxItems":@200} mutableCopy];
    [self database:^(sqlite3 *db) {
        for (NSArray *row in query(db,"SELECT key,value FROM settings",@[])) {
            if (!values[row[0]]) continue;
            values[row[0]] = [row[0] isEqual:@"maxItems"] ? @(MAX(1, MIN(1000,[row[1] integerValue]))) : @([row[1] boolValue]);
        }
    } create:NO];
    return values;
}

- (void)discardImages:(NSArray *)deleted {
    for (NSArray *row in deleted) {
        if (![row[0] isEqual:@"image"]) continue;
        @try { [NSFileManager.defaultManager removeItemAtPath:[self imagePath:row[1]] error:nil]; }
        @catch (NSException *error) { NSLog(@"mnml: invalid image reference"); }
    }
}

- (BOOL)update:(NSString *)key value:(NSNumber *)value {
    BOOL limit = [key isEqual:@"maxItems"];
    if (limit && (value.integerValue < 1 || value.integerValue > 1000)) return NO;
    __block NSArray *deleted;
    if (![self database:^(sqlite3 *db) {
        query(db,"BEGIN IMMEDIATE",@[]);
        query(db,"INSERT OR REPLACE INTO settings(key,value) VALUES(?,?)",
            @[key,limit ? value.stringValue : value.boolValue ? @"true" : @"false"]);
        if (limit) deleted = query(db,"DELETE FROM items WHERE id IN (SELECT id FROM items WHERE pinned_at IS NULL "
            "ORDER BY updated_at DESC,id DESC LIMIT -1 OFFSET ?) RETURNING type,hash",@[value]);
        query(db,"COMMIT",@[]);
    } create:NO]) return NO;
    if ([key isEqual:@"monitoring"]) [self setEnabled:value.boolValue];
    if ([key isEqual:@"launchOnStartup"]) _login = value.boolValue;
    [self discardImages:deleted];
    return YES;
}

- (NSArray<Clip *> *)search:(NSString *)text category:(NSString *)category {
    NSString *term = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (term.length > 500) term = [term substringWithRange:[term rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,500)]];
    NSString *pattern = [NSString stringWithFormat:@"%%%@%%",[[[term stringByReplacingOccurrencesOfString:@"!" withString:@"!!"]
        stringByReplacingOccurrencesOfString:@"%" withString:@"!%"] stringByReplacingOccurrencesOfString:@"_" withString:@"!_"]];
    NSMutableArray *result = [NSMutableArray array];
    [self database:^(sqlite3 *db) {
        NSArray *rows = nil;
        if ([category isEqual:@"saved"]) {
            rows = query(db,"SELECT id,'saved',label,substr(content,1,280),'',updated_at,0,'','' FROM saved_snippets "
                "WHERE label LIKE ? ESCAPE '!' OR content LIKE ? ESCAPE '!' ORDER BY updated_at DESC,id DESC LIMIT 500",@[pattern,pattern]);
        } else {
            NSString *fields = @"SELECT i.id,i.type,i.title,i.preview,i.hostname,i.updated_at,i.byte_size,i.pinned_at,i.hash FROM items i ";
            NSString *filter = @" (?1='all' OR i.type=?1) ";
            NSString *order = @" ORDER BY i.pinned_at DESC,i.updated_at DESC,i.id DESC LIMIT 50";
            if (term.length) {
                NSArray *parts = [term componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet];
                NSMutableArray *tokens = [NSMutableArray array];
                for (NSString *part in parts) if (part.length) [tokens addObject:[NSString stringWithFormat:@"\"%@\"*",part]];
                if (tokens.count) {
                    NSString *fts = [NSString stringWithFormat:@"%@ JOIN items_fts ON items_fts.rowid=i.id WHERE %@ AND items_fts MATCH ?2 "
                        "ORDER BY i.pinned_at DESC,bm25(items_fts),i.updated_at DESC,i.id DESC LIMIT 50",fields,filter];
                    rows = query(db,fts.UTF8String,@[category,[tokens componentsJoinedByString:@" OR "]]);
                }
                if (!rows.count) {
                    NSString *like = [NSString stringWithFormat:@"%@ WHERE %@ AND (i.preview LIKE ?2 ESCAPE '!' OR i.content_text LIKE ?2 ESCAPE '!' "
                        "OR i.title LIKE ?2 ESCAPE '!' OR i.hostname LIKE ?2 ESCAPE '!')%@",fields,filter,order];
                    rows = query(db,like.UTF8String,@[category,pattern]);
                }
            } else rows = query(db, [NSString stringWithFormat:@"%@ WHERE %@%@",fields,filter,order].UTF8String,@[category]);
        }
        for (NSArray<NSString *> *r in rows) {
            Clip *clip = [Clip new];
            clip.key = r[0].longLongValue; clip.kind = r[1]; clip.title = r[3]; clip.detail = @"";
            clip.timestamp = r[5].longLongValue; clip.bytes = r[6].longLongValue; clip.pinned = r[7].length > 0; clip.hashKey = r[8];
            if ([clip.kind isEqual:@"image"]) {
                clip.title = @"Image"; clip.detail = r[2].length ? r[2] : r[3];
            } else if ([clip.kind isEqual:@"link"]) {
                clip.title = r[2].length ? r[2] : r[4].length ? r[4] : r[3];
                clip.detail = r[2].length ? r[4] : [[r[3] stringByReplacingOccurrencesOfString:@"https://" withString:@""] stringByReplacingOccurrencesOfString:@"http://" withString:@""];
                if ([clip.detail isEqual:clip.title]) clip.detail = @"";
            } else if ([clip.kind isEqual:@"saved"]) { clip.title = r[2]; clip.detail = r[3]; }
            [result addObject:clip];
        }
    } create:NO];
    return result;
}

- (NSString *)fileFor:(Clip *)clip {
    @try {
        NSString *path = [self imagePath:clip.hashKey];
        NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        return [a.fileType isEqual:NSFileTypeRegular] ? path : nil;
    } @catch (NSException *error) { return nil; }
}

- (NSString *)page:(NSInteger)page of:(Clip *)clip more:(BOOL *)more {
    __block NSString *body;
    BOOL saved = [clip.kind isEqual:@"saved"];
    NSUInteger limit = more ? 16384 : 65536;
    [self database:^(sqlite3 *db) {
        NSArray *args = @[@(limit*page+1),@(limit+1),@(clip.key)];
        body = [query(db,saved ? "SELECT substr(content,?,?) FROM saved_snippets WHERE id=?" :
            "SELECT substr(coalesce(content_text,content_url,preview),?,?) FROM items WHERE id=? AND hash=?",
            saved ? args : [args arrayByAddingObject:clip.hashKey]).firstObject firstObject];
    } create:NO];
    if (!more) return body.length <= limit ? body : nil;
    NSUInteger count = 0, end = 0;
    while (end < body.length && count++ < limit) {
        end += CFStringIsSurrogateHighCharacter([body characterAtIndex:end]) ? 2 : 1;
    }
    *more = end < body.length;
    return *more ? [body substringToIndex:end] : body;
}

- (BOOL)pin:(Clip *)clip {
    return [self database:^(sqlite3 *db) {
        query(db,"UPDATE items SET pinned_at=? WHERE id=? AND hash=?",@[clip.pinned ? NSNull.null :
            @((long long)(NSDate.date.timeIntervalSince1970*1000)),@(clip.key),clip.hashKey]);
    } create:NO];
}

- (BOOL)remove:(Clip *)clip {
    return [self database:^(sqlite3 *db) {
        if ([clip.kind isEqual:@"saved"]) query(db,"DELETE FROM saved_snippets WHERE id=?",@[@(clip.key)]);
        else [self discardImages:query(db,"DELETE FROM items WHERE id=? AND hash=? RETURNING type,hash",@[@(clip.key),clip.hashKey])];
    } create:NO];
}

- (BOOL)clearHistory {
    return [self database:^(sqlite3 *db) {
        [self discardImages:query(db,"DELETE FROM items RETURNING type,hash",@[])];
    } create:NO];
}

- (BOOL)save:(NSString *)content label:(NSString *)label {
    if (!content.length || content.length>65536 || label.length>200) return NO;
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSString *name = [label stringByTrimmingCharactersInSet:space];
    if (!name.length) {
        name = [[content stringByTrimmingCharactersInSet:space] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet].firstObject;
        if (!name.length) return NO;
        if (name.length>60) name = [[name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,57)]] stringByAppendingString:@"…"];
    }
    NSNumber *now = @((long long)(NSDate.date.timeIntervalSince1970*1000));
    return [self database:^(sqlite3 *db) {
        query(db,"INSERT INTO saved_snippets(label,content,created_at,updated_at) VALUES(?,?,?,?)",@[name,content,now,now]);
    } create:NO];
}

// Connections close after every operation. Publish the location only after
// a candidate DB opens successfully. Never replace files at the destination.
- (BOOL)useFolder:(NSString *)folder {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!folder.isAbsolutePath || ![fm isWritableFileAtPath:folder]) return NO;
    if ([_dir isEqual:folder]) return YES;
    NSString *location = [_profile stringByAppendingPathComponent:@"storage-location.json"];
    NSString *dest = [folder stringByAppendingPathComponent:@"mnml.sqlite"];
    NSMutableArray *created = [NSMutableArray array];
    BOOL done = NO;
    @try {
        if (![folder isEqual:_profile] && ![fm fileExistsAtPath:dest]) {
            NSString *images = [folder stringByAppendingPathComponent:@"images"];
            if (![fm createDirectoryAtPath:images withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
            NSString *source = [_dir stringByAppendingPathComponent:@"images"];
            for (NSString *file in [fm contentsOfDirectoryAtPath:source error:nil]) {
                if (![file.pathExtension isEqual:@"png"] || file.length!=44) continue;
                NSString *copy = [images stringByAppendingPathComponent:file];
                if ([fm fileExistsAtPath:copy]) continue;
                if (![fm copyItemAtPath:[source stringByAppendingPathComponent:file] toPath:copy error:nil]) return NO;
                [created addObject:copy];
            }
            if (![self database:^(sqlite3 *db) { query(db,"VACUUM INTO ?",@[dest]); } create:NO]) return NO;
            [created addObject:dest];
        }
        History *candidate = [[History alloc] initWithProfile:_profile board:_board];
        if (![candidate configureDirectory:folder]) return NO;
        NSData *config = [NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"dataDir":folder} options:0 error:nil];
        if (![config writeToFile:location options:NSDataWritingAtomic error:nil]) return NO;
        done = YES;
        _dir = candidate->_dir; _path = candidate->_path;
        _enabled = candidate->_enabled; _login = candidate->_login;
        return YES;
    } @finally {
        if (!done) for (NSString *file in created) [fm removeItemAtPath:file error:nil];
    }
}

- (BOOL)restore:(long long)row saved:(BOOL)saved {
#ifdef MNML_TEST
    if (getenv("MNML_TEST_LIVE")) return NO;
#endif
    __block NSString *text;
    __block NSData *png;
    if (![self database:^(sqlite3 *db) {
        NSArray *entry = query(db, saved ? "SELECT content,'text','' FROM saved_snippets WHERE id=?" :
          "SELECT coalesce(content_text,content_url,preview),type,hash FROM items WHERE id=?", @[@(row)]).firstObject;
        require(entry != nil);
        if ([entry[1] isEqual:@"image"]) {
            png = [NSData dataWithContentsOfFile:[self imagePath:entry[2]]];
            require(png.length && [digest(png) isEqual:entry[2]]);
        } else text = entry[0];
    } create:NO] || (!png && !text.length)) return NO;
    NSPasteboardItem *item = [NSPasteboardItem new];
    BOOL ok = png ? [item setData:png forType:NSPasteboardTypePNG] : [item setString:text forType:NSPasteboardTypeString];
    if (!ok) return NO;
    [_board clearContents];
    if (![_board writeObjects:@[item]]) return NO;
    _change = _board.changeCount;
    if (saved) [self database:^(sqlite3 *db) {
        query(db,"UPDATE saved_snippets SET updated_at=? WHERE id=?",@[@((long long)(NSDate.date.timeIntervalSince1970*1000)),@(row)]);
    } create:NO];
    return YES;
}
@end
