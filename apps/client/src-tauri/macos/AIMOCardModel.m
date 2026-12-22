#import "AIMOCardModel.h"

// Never let a redirect or a Set-Cookie response change the identity of a request.
@interface AIMORequestPolicy : NSObject <NSURLSessionTaskDelegate>
@end
@implementation AIMORequestPolicy
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

static NSString *stringValue(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSString *fileKey(NSString *value) {
    NSString *key = [[value dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    return [key stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
}

static NSString *dayKey(void) {
    NSDateComponents *date = [NSCalendar.currentCalendar components:
        NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:NSDate.date];
    return [NSString stringWithFormat:@"%ld-%02ld-%02ld", (long)date.year, (long)date.month, (long)date.day];
}

@interface AIMOCardModel ()
@property (nonatomic, copy) NSURL *origin, *directory;
@property (nonatomic, strong) WKHTTPCookieStore *store;
@property (nonatomic, strong) NSHTTPCookie *cookie;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy) NSString *account, *status, *day;
@property (nonatomic, copy) NSArray<NSDictionary *> *items;
@property (nonatomic) BOOL active, loading, saving, checking, needsLogin;
@property (nonatomic) NSUInteger epoch, probe;
@end

@implementation AIMOCardModel

- (instancetype)initWithOrigin:(NSURL *)origin cookieStore:(WKHTTPCookieStore *)store directory:(NSURL *)directory {
    if ((self = [super init])) {
        _origin = origin;
        _directory = [directory URLByAppendingPathComponent:fileKey(origin.absoluteString) isDirectory:YES];
        _store = store;
        _items = @[];
        _status = @"";
    }
    return self;
}

- (void)start {
    if (_active) return;
    _active = YES;
    [_store addObserver:self];
    [self refresh:NO];
}

- (void)stop {
    if (!_active) return;
    _active = NO;
    [_store removeObserver:self];
    [self clearSession];
}

- (void)clearSession {
    ++_epoch;
    ++_probe;
    [_session invalidateAndCancel];
    _session = nil;
    _cookie = nil;
    _account = nil;
    _day = nil;
    _items = @[];
    _loading = _saving = _checking = _needsLogin = NO;
    _status = @"";
}

- (void)requireLogin {
    [self clearSession];
    _needsLogin = YES;
    _status = @"登录 Aimo 后，在桌面回顾和记录。";
    self.changed();
}

- (void)cookiesDidChangeInCookieStore:(WKHTTPCookieStore *)cookieStore {
    [self refresh:NO];
}

- (NSHTTPCookie *)sessionCookie:(NSArray<NSHTTPCookie *> *)cookies {
    for (NSHTTPCookie *cookie in cookies) {
        if ([cookie.name isEqual:@"aimo_token"] && cookie.HTTPOnly &&
            [cookie.domain.lowercaseString isEqual:_origin.host.lowercaseString] &&
            [cookie.path isEqual:@"/"] && cookie.value.length &&
            (!cookie.secure || [_origin.scheme isEqual:@"https"]) &&
            (!cookie.expiresDate || cookie.expiresDate.timeIntervalSinceNow > 0)) return cookie;
    }
    return nil;
}

- (void)refresh:(BOOL)force {
    if (!_active) return;
    NSUInteger probe = ++_probe;
    _checking = YES;
    self.changed();
    [_store getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
        if (probe != self.probe || !self.active) return;
        self.checking = NO;
        NSHTTPCookie *cookie = [self sessionCookie:cookies];
        if (!cookie) { [self requireLogin]; return; }
        if (![cookie.value isEqual:self.cookie.value]) {
            [self clearSession];
            self.cookie = cookie;
            NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
            config.HTTPCookieStorage = nil;
            config.HTTPShouldSetCookies = NO;
            config.URLCache = nil;
            config.URLCredentialStorage = nil;
            config.timeoutIntervalForRequest = 30;
            config.timeoutIntervalForResource = 45;
            self.session = [NSURLSession sessionWithConfiguration:config delegate:[AIMORequestPolicy new]
                                                    delegateQueue:NSOperationQueue.mainQueue];
        }
        if (self.loading || self.saving || (!force && [self.day isEqual:dayKey()])) {
            self.changed();
            return;
        }
        self.loading = YES;
        self.status = @"正在获取回顾…";
        self.changed();
        [self request:@"user/info" body:nil completion:^(NSDictionary *data) {
            NSString *uid = stringValue(data[@"uid"]);
            if (!uid.length) {
                self.loading = NO;
                self.status = @"暂时无法连接，请重试";
                self.changed();
                return;
            }
            if (self.account && ![uid isEqual:self.account]) { [self requireLogin]; return; }
            self.account = uid;
            [self loadReviews:force];
        }];
    }];
}

- (void)request:(NSString *)path body:(NSDictionary *)body completion:(void (^)(NSDictionary *))done {
    NSUInteger epoch = _epoch;
    NSURL *url = [_origin URLByAppendingPathComponent:[@"api/v1/" stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.allHTTPHeaderFields = [NSHTTPCookie requestHeaderFieldsWithCookies:@[_cookie]];
    if (body) {
        req.HTTPMethod = @"POST";
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    [[_session dataTaskWithRequest:req completionHandler:^(NSData *bytes, NSURLResponse *response, NSError *error) {
        if (epoch != self.epoch) return;
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        id json = (!error && bytes.length) ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil] : nil;
        NSDictionary *result = [json isKindOfClass:NSDictionary.class] ? json : nil;
        if (status == 401 || [result[@"code"] isEqual:@4]) { [self requireLogin]; return; }
        BOOL ok = status >= 200 && status < 300 && [result[@"code"] isEqual:@0];
        done(ok && [result[@"data"] isKindOfClass:NSDictionary.class] ? result[@"data"] : nil);
    }] resume];
}

- (NSURL *)file:(NSString *)name {
    if (!_account) return nil;
    NSURL *dir = [_directory URLByAppendingPathComponent:fileKey(_account) isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES
                                          attributes:@{NSFilePosixPermissions:@0700} error:nil];
    return [dir URLByAppendingPathComponent:name];
}

- (NSString *)draft {
    if (!_account) return @"";
    return [NSString stringWithContentsOfURL:[self file:@"draft.txt"] encoding:NSUTF8StringEncoding error:nil] ?: @"";
}

- (BOOL)storeDraft:(NSString *)text {
    if (!_account) return NO;
    return [text writeToURL:[self file:@"draft.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// Keep just the fields we render. Never persist the server payload, attachment URLs or credentials.
static NSArray *mergeItems(NSArray *existing, id list, NSString *source) {
    NSMutableArray *rows = [existing mutableCopy];
    if (rows.count >= 12) return rows;
    if (![list isKindOfClass:NSArray.class]) return rows;
    for (id item in list) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *mid = stringValue(item[@"memoId"]);
        NSString *text = [stringValue(item[@"content"]) stringByTrimmingCharactersInSet:
                          NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!mid.length || mid.length > 128 || !text.length ||
            [[rows valueForKey:@"memoId"] containsObject:mid]) continue;
        NSRange excerpt = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, MIN(text.length, 600))];
        NSNumber *created = [item[@"createdAt"] isKindOfClass:NSNumber.class] ? item[@"createdAt"] : @0;
        [rows addObject:@{@"memoId":mid, @"content":[text substringWithRange:excerpt],
                          @"createdAt":created, @"source":source}];
        if (rows.count >= 12) break;
    }
    return rows;
}

- (void)loadReviews:(BOOL)force {
    NSString *today = dayKey();
    NSURL *file = [self file:@"review.plist"];
    if (!force) {
        NSDictionary *cache = [NSDictionary dictionaryWithContentsOfURL:file error:nil];
        if ([cache[@"day"] isEqual:today] && [cache[@"items"] isKindOfClass:NSArray.class]) {
            _items = cache[@"items"];
            _day = today;
            _loading = NO;
            _status = @"";
            self.changed();
            return;
        }
    }
    if (![_day isEqual:today]) _items = @[];
    self.changed();
    __block NSArray *history = nil, *daily = nil;
    __block NSUInteger pending = 2;
    for (NSString *path in @[@"insights/on-this-day", @"insights/daily-recommendations"]) {
        [self request:path body:nil completion:^(NSDictionary *data) {
            NSArray *rows = [data[@"items"] isKindOfClass:NSArray.class] ? data[@"items"] : nil;
            if ([path hasSuffix:@"on-this-day"]) history = rows;
            else daily = rows;
            if (daily || history) {
                NSArray *first = mergeItems(@[], daily, @"今日推荐");
                self.items = mergeItems(first, history, @"历史上的今天");
            }
            if (--pending == 0) {
                self.loading = NO;
                if (daily && history) {
                    self.day = today;
                    [@{@"day":today, @"items":self.items} writeToURL:file error:nil];
                    if (!self.saving) self.status = @"";
                } else if (!self.saving) {
                    self.status = self.items.count ? @"部分回顾未更新" : @"获取回顾失败，请重试";
                }
            }
            self.changed();
        }];
    }
}

- (void)submit:(NSString *)text {
    NSString *body = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!_account || _saving || _checking || !body.length) return;
    [self storeDraft:text];
    _saving = YES;
    _status = @"保存中…";
    self.changed();
    NSUInteger epoch = _epoch;
    [_store getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
        if (self.epoch != epoch) return;
        NSHTTPCookie *current = [self sessionCookie:cookies];
        if (![current.value isEqual:self.cookie.value]) {
            [self clearSession];
            [self refresh:NO];
            return;
        }
        [self request:@"memos" body:@{@"type":@"text", @"content":body, @"isPublic":@NO}
            completion:^(NSDictionary *data) {
                self.saving = NO;
                NSDictionary *memo = [data[@"memo"] isKindOfClass:NSDictionary.class] ? data[@"memo"] : nil;
                if (!stringValue(memo[@"memoId"]).length || ![memo[@"uid"] isEqual:self.account]) {
                    self.status = @"未确认保存，请先核对笔记";
                    self.changed();
                    return;
                }
                BOOL cleared = [self storeDraft:@""];
                self.status = cleared ? @"已保存" : @"已保存，草稿未能删除";
                self.saved();
                self.changed();
            }];
    }];
}
@end
