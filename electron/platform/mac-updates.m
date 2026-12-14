#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>

// The existing release feed lists a single arm64 zip and dmg. Accept only
// the fixed zip name. The feed never supplies a command or arbitrary URL.
static NSString *updateState=@"Check for updates";
static NSURL *stagedUpdate;
static BOOL checking;
static void updateUI(NSString *title);
static NSString *match(NSString *pattern,NSString *s) {
    NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionAnchorsMatchLines error:nil];
    NSTextCheckingResult *r=[regex firstMatchInString:s options:0 range:NSMakeRange(0,s.length)];
    return r ? [s substringWithRange:[r rangeAtIndex:1]] : nil;
}
static BOOL signedRelease(NSURL *candidate) {
    SecStaticCodeRef current=NULL,next=NULL;
    SecRequirementRef identity=NULL,developer=NULL;
    BOOL ok = SecStaticCodeCreateWithPath((__bridge CFURLRef)NSBundle.mainBundle.bundleURL,0,&current)==errSecSuccess &&
        SecCodeCopyDesignatedRequirement(current,0,&identity)==errSecSuccess &&
        SecRequirementCreateWithString(CFSTR("anchor apple generic and identifier \"dev.mnml.app\""),0,&developer)==errSecSuccess &&
        SecStaticCodeCreateWithPath((__bridge CFURLRef)candidate,0,&next)==errSecSuccess &&
        SecStaticCodeCheckValidity(next,kSecCSStrictValidate|kSecCSCheckAllArchitectures|kSecCSCheckNestedCode,identity)==errSecSuccess &&
        SecStaticCodeCheckValidity(next,0,developer)==errSecSuccess;
    if (developer) CFRelease(developer);
    if (identity) CFRelease(identity);
    if (current) CFRelease(current);
    if (next) CFRelease(next);
    return ok;
}
static void updateFinished(NSString *title,NSURL *url) {
    dispatch_async(dispatch_get_main_queue(), ^{
        stagedUpdate=url; checking=NO; updateUI(title);
    });
}
static void downloadRelease(NSString *version,NSString *hash) {
    NSURL *zip=[NSURL URLWithString:@"https://mnml.nxyz.art/mnml-mac.zip"];
    dispatch_async(dispatch_get_main_queue(),^{ updateUI(@"Downloading…"); });
    [[NSURLSession.sharedSession downloadTaskWithURL:zip completionHandler:^(NSURL *file,NSURLResponse *response,NSError *error) {
        NSData *data=file?[NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nil]:nil;
        unsigned char digest[CC_SHA512_DIGEST_LENGTH];
        if (error || !data.length || data.length>UINT32_MAX || !CC_SHA512(data.bytes,(CC_LONG)data.length,digest) ||
            ![[[NSData dataWithBytes:digest length:sizeof digest] base64EncodedStringWithOptions:0] isEqual:hash]) {
            updateFinished(@"Download failed · Retry",nil); return;
        }
        NSFileManager *fm=NSFileManager.defaultManager;
        NSURL *dir=[fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
            appropriateForURL:NSBundle.mainBundle.bundleURL create:YES error:nil];
        if (!dir) { updateFinished(@"Cannot stage update",nil); return; }
        NSTask *extract=[NSTask new]; extract.executableURL=[NSURL fileURLWithPath:@"/usr/bin/ditto"];
        extract.arguments=@[@"-x",@"-k",file.path,dir.path];
        NSURL *app=[dir URLByAppendingPathComponent:@"mnml.app"];
        if ([extract launchAndReturnError:nil]) {
            [extract waitUntilExit];
            if (!extract.terminationStatus && signedRelease(app) &&
                [[NSBundle bundleWithURL:app].infoDictionary[@"CFBundleShortVersionString"] isEqual:version]) {
                updateFinished([@"Restart · " stringByAppendingString:version],app); return;
            }
        }
        [fm removeItemAtURL:dir error:nil];
        updateFinished(@"Update verification failed",nil);
    }] resume];
}
static void checkVersion(void) {
#ifdef MNML_TEST
    return;
#endif
    if (checking || stagedUpdate) return;
    NSString *path=NSBundle.mainBundle.bundlePath;
    if (![path hasPrefix:@"/Applications/"] && ![path hasPrefix:[NSHomeDirectory() stringByAppendingString:@"/Applications/"]]) {
        updateUI(@"Move to Applications first"); return;
    }
    NSString *installed=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    checking=YES; updateUI(@"Checking…");
    NSURL *url=[NSURL URLWithString:@"https://mnml.nxyz.art/latest-mac.yml"];
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data,NSURLResponse *response,NSError *error) {
        NSString *feed=(!error && data.length<=65536) ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        NSString *version=match(@"^version: *([0-9]+\\.[0-9]+\\.[0-9]+)\\s*$",feed?:@"");
        NSString *hash=match(@"^ *- url: *mnml-mac\\.zip\\s+sha512: *([A-Za-z0-9+/=]+)",feed?:@"");
        if (!version || !hash) updateFinished(@"Check failed · Retry",nil);
        else if ([version compare:installed options:NSNumericSearch]!=NSOrderedDescending) updateFinished(@"Up to date",nil);
        else downloadRelease(version,hash);
    }] resume];
}
static void installRelease(void) {
    if (!stagedUpdate || !signedRelease(stagedUpdate)) { updateFinished(@"Update verification failed",nil); return; }
    NSURL *app=NSBundle.mainBundle.bundleURL;
    // Require a same-volume atomic swap. If launch fails, swap the old app back.
    if (renameatx_np(AT_FDCWD,app.fileSystemRepresentation,AT_FDCWD,stagedUpdate.fileSystemRepresentation,RENAME_SWAP)!=0) {
        updateUI(@"Install failed · Retry"); return;
    }
    NSWorkspaceOpenConfiguration *config=[NSWorkspaceOpenConfiguration configuration];
    config.createsNewApplicationInstance=YES;
    config.arguments=@[@"--mnml-relaunch"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:app configuration:config completionHandler:^(NSRunningApplication *running,NSError *error){
        if (!running) {
            renameatx_np(AT_FDCWD,app.fileSystemRepresentation,AT_FDCWD,stagedUpdate.fileSystemRepresentation,RENAME_SWAP);
            dispatch_async(dispatch_get_main_queue(),^{ updateUI(@"Install failed · Retry"); });
        } else dispatch_async(dispatch_get_main_queue(),^{ [NSApp terminate:nil]; });
    }];
}
