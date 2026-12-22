#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

// All state transitions, including URLSession completions, run on the main queue.
@interface AIMOCardModel : NSObject <WKHTTPCookieStoreObserver>
- (instancetype)initWithOrigin:(NSURL *)origin
                   cookieStore:(WKHTTPCookieStore *)store
                     directory:(NSURL *)directory;
@property (nonatomic, copy) void (^changed)(void);
@property (nonatomic, copy) void (^saved)(void);
@property (nonatomic, readonly, nullable) NSString *account;
@property (nonatomic, readonly) NSArray<NSDictionary *> *items;
@property (nonatomic, readonly) NSString *status;
@property (nonatomic, readonly) BOOL loading;
@property (nonatomic, readonly) BOOL saving;
@property (nonatomic, readonly) BOOL checking;
@property (nonatomic, readonly) BOOL needsLogin;
@property (nonatomic, readonly) NSString *draft;
- (BOOL)storeDraft:(NSString *)text;
- (void)start;
- (void)stop;
- (void)refresh:(BOOL)force;
- (void)submit:(NSString *)text;
@end

NS_ASSUME_NONNULL_END
