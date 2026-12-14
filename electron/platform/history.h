#import <AppKit/AppKit.h>

@interface Clip : NSObject
@property long long key, timestamp, bytes;
@property NSString *kind, *title, *detail, *hashKey, *target;
@property BOOL pinned;
@end

@interface History : NSObject
@property (readonly) NSString *profile;
@property (readonly) NSPasteboard *board;
@property (readonly) NSInteger change;
@property (readonly) BOOL login;
@property (nonatomic) BOOL paused;
@property (nonatomic, copy) void (^notify)(NSString *);
- (instancetype)initWithProfile:(NSString *)profile board:(NSPasteboard *)board;
- (BOOL)configure;
- (void)setEnabled:(BOOL)enabled;
- (void)poll;
@property (readonly) NSString *directory;
- (NSDictionary *)preferences;
- (BOOL)update:(NSString *)key value:(NSNumber *)value;
- (BOOL)useFolder:(NSString *)folder;
- (NSArray<Clip *> *)search:(NSString *)text category:(NSString *)category;
- (NSString *)page:(NSInteger)page of:(Clip *)clip more:(BOOL *)more;
- (NSString *)fileFor:(Clip *)clip;
- (BOOL)pin:(Clip *)clip;
- (BOOL)remove:(Clip *)clip;
- (BOOL)clearHistory;
- (BOOL)save:(NSString *)content label:(NSString *)label;
- (BOOL)restore:(long long)row saved:(BOOL)saved;
@end
