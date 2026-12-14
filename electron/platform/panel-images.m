#import <ImageIO/ImageIO.h>

// A panel owns its queue and cache. Decode serially off the UI thread.
// The same 2x image supplies the list and Quick Look. No intermediate PNG.
@interface PanelImages : NSObject
@property NSOperationQueue *queue;
@property NSMutableDictionary<NSString *, NSImage *> *images;
@property NSMutableDictionary<NSString *, NSBlockOperation *> *pending;
@property NSMutableArray<NSString *> *lru;
@property NSUInteger cost;
@property (copy) void (^onFrame)(NSString *,NSImage *);
@property NSMutableDictionary *sizes;
@end

@implementation PanelImages
- (instancetype)init {
    if ((self = [super init])) {
        _queue = [NSOperationQueue new];
        _queue.maxConcurrentOperationCount = 1;
        _queue.qualityOfService = NSQualityOfServiceUserInitiated;
        _images = [NSMutableDictionary dictionary];
        _pending = [NSMutableDictionary dictionary];
        _lru = [NSMutableArray array];
        _sizes = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)clear {
    [_queue cancelAllOperations];
    [_pending removeAllObjects];
    [_images removeAllObjects];
    [_lru removeAllObjects];
    [_sizes removeAllObjects];
    _cost = 0;
}
- (NSImage *)image:(NSString *)path priority:(BOOL)high {
    if (!path) return nil;
    NSImage *image = _images[path];
    if (image) {
        [_lru removeObject:path]; [_lru addObject:path];
        return image;
    }
    NSBlockOperation *running = _pending[path];
    if (running) {
        if (high) running.queuePriority = NSOperationQueuePriorityVeryHigh;
        return nil;
    }
    __weak PanelImages *weak = self;
    NSBlockOperation *job = [NSBlockOperation new];
    __weak NSBlockOperation *ticket = job;
    job.queuePriority = high ? NSOperationQueuePriorityVeryHigh : NSOperationQueuePriorityNormal;
    _pending[path] = job;
    [job addExecutionBlock:^{
        @autoreleasepool {
            if (ticket.cancelled) return;
            NSDictionary *options = @{(id)kCGImageSourceShouldCache:@NO};
            CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],(__bridge CFDictionaryRef)options);
            CGImageRef cg = NULL;
            if (src) {
                NSDictionary *meta = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src,0,NULL));
                NSInteger w = [meta[(id)kCGImagePropertyPixelWidth] integerValue];
                NSInteger h = [meta[(id)kCGImagePropertyPixelHeight] integerValue];
                if (w>0 && h>0 && w<=32768 && h<=32768 && w*h<=100000000) {
                    NSDictionary *opts = @{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                        (id)kCGImageSourceShouldCacheImmediately:@YES,(id)kCGImageSourceThumbnailMaxPixelSize:@880,
                        (id)kCGImageSourceCreateThumbnailWithTransform:@YES};
                    cg = CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)opts);
                }
                CFRelease(src);
            }
            NSUInteger size = cg ? CGImageGetBytesPerRow(cg)*CGImageGetHeight(cg) : 0;
            dispatch_async(dispatch_get_main_queue(), ^{
                PanelImages *cache = weak;
                if (cache && ticket && cache.pending[path]==ticket) {
                    [cache.pending removeObjectForKey:path];
                    if (cg && size<=32*1024*1024) {
                        while (cache.lru.count && (cache.lru.count>=16 || cache.cost+size>32*1024*1024)) {
                            NSString *old = cache.lru.firstObject;
                            cache.cost -= [cache.sizes[old] unsignedIntegerValue];
                            [cache.sizes removeObjectForKey:old];
                            [cache.images removeObjectForKey:old]; [cache.lru removeObjectAtIndex:0];
                        }
                        NSImage *frame = [[NSImage alloc] initWithCGImage:cg size:NSZeroSize];
                        frame.cacheMode = NSImageCacheNever;
                        cache.images[path] = frame;
                        cache.sizes[path] = @(size);
                        [cache.lru addObject:path]; cache.cost += size;
                    }
                    if (cache.onFrame) cache.onFrame(path,cache.images[path]);
                }
                if (cg) CGImageRelease(cg);
            });
        }
    }];
    [_queue addOperation:job];
    return nil;
}
@end
