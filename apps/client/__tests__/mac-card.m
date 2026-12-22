// AppKit runs on the main thread, with a private store and no on-screen windows.
#import "../src-tauri/macos/AIMOCard.m"

@interface OffscreenCard : AIMOCard
@end
@implementation OffscreenCard
- (void)show {
    if (!self.panel) {
        [self makePanel];
        [self notifySettings];
    }
}
- (void)focusEditor {}
@end

static void expect(BOOL ok, NSString *name) {
    if (!ok) { NSLog(@"FAILED: %@", name); exit(1); }
}

static void waitFor(BOOL (^condition)(void), NSString *name) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!condition() && until.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    expect(condition(), name);
}

static void login(WKWebView *view, NSURL *origin, NSString *account) {
    NSURL *url = [[origin URLByAppendingPathComponent:@"login"] URLByAppendingPathComponent:account];
    [view loadRequest:[NSURLRequest requestWithURL:url]];
    waitFor(^BOOL{ return [view.URL isEqual:url] && !view.loading; }, @"login page");
}

static void snapshot(NSView *view, NSString *name) {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    expect(rep.pixelsWide >= 328, @"native render");
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[name stringByAppendingString:@".png"] atomically:YES];
}

static id evaluate(WKWebView *view, NSString *script) {
    __block BOOL done = NO;
    __block id value = nil;
    [view callAsyncJavaScript:script arguments:@{} inFrame:nil inContentWorld:WKContentWorld.pageWorld
        completionHandler:^(id result, NSError *error) {
            value = error ? nil : result;
            done = YES;
        }];
    waitFor(^BOOL{ return done; }, @"settings reply");
    return value;
}

static void openAction(const char *action, const char *mid) {
    expect(strcmp(action, "open") == 0 && strcmp(mid,"m2") == 0, @"private link");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setApplicationIconImage:[[NSImage alloc] initWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]]];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSURL *origin = [NSURL URLWithString:[NSString stringWithUTF8String:argv[1]]];
        NSURL *dir = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath];
        WKWebsiteDataStore *storage = WKWebsiteDataStore.nonPersistentDataStore;
        WKHTTPCookieStore *store = storage.httpCookieStore;
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = storage;
        WKWebView *view = [[WKWebView alloc] initWithFrame:NSMakeRect(0,0,400,400) configuration:config];
        AIMOCard *c = [OffscreenCard new];
        c.open = openAction;
        c.origin = origin;
        [c makePanel];
        c.panel.delegate = nil;
        expect(!c.panel.visible && !c.panel.hidesOnDeactivate &&
               c.panel.level == CGWindowLevelForKey(kCGDesktopIconWindowLevelKey) + 1, @"desktop layer");
        AIMOCardModel *model = [[AIMOCardModel alloc] initWithOrigin:origin cookieStore:store directory:dir];
        c.model = model;
        __weak AIMOCard *weak = c;
        model.changed = ^{ [weak render]; };
        __block int saves = 0;
        model.saved = ^{ ++saves; [weak endEditing]; };
        [c watch:view];
        [model start];
        waitFor(^BOOL{ return model.needsLogin; }, @"no session");
        [model submit:@"unauthenticated"];
        expect(!model.saving, @"signed out");
        login(view,origin,@"first");
        waitFor(^BOOL{ return [model.account isEqual:@"first"] && !model.loading; }, @"login navigation");
        expect(model.items.count == 2 && [c.selectedID isEqual:@"m1"], @"merged and deduplicated");
        snapshot(c.panel.contentView,@"review");
        [c page:c.next];
        [c openNote:nil];
        [c page:c.next];
        expect([c.selectedID isEqual:@"m1"], @"wrap");
        [model refresh:NO];
        waitFor(^BOOL{ return !model.checking; }, @"same-day cache");
        expect(!model.loading, @"no repeated fetch");
        [c perform:nil];
        c.editor.string = @"保留第一位用户的草稿";
        [c textDidChange:nil];
        snapshot(c.panel.contentView,@"compose");
        [c cancel:nil];
        [c perform:nil];
        expect([c.editor.string isEqual:@"保留第一位用户的草稿"], @"draft restored");
        // The Web app also changes account via fetch and client-side routing.
        [view evaluateJavaScript:@"fetch('/login/second').then(() => history.pushState({}, '', '/home')); void 0"
               completionHandler:nil];
        waitFor(^BOOL{ return [model.account isEqual:@"second"] && !model.loading; }, @"switch");
        expect(!c.editor && !model.draft.length && model.items.count == 1, @"account isolation and partial result");
        [model submit:@"  "];
        expect(!model.saving, @"whitespace");
        [model submit:@"网络中断"];
        waitFor(^BOOL{ return !model.saving; }, @"disconnected");
        expect(!saves && [model.draft isEqual:@"网络中断"], @"offline draft");
        [model submit:@"未成功的速记"];
        waitFor(^BOOL{ return !model.saving; }, @"business failure");
        expect(!saves && [model.draft isEqual:@"未成功的速记"], @"failure retained");
        [model submit:@"重定向"];
        waitFor(^BOOL{ return !model.saving; }, @"redirect");
        expect(!saves && [model.draft isEqual:@"重定向"], @"redirect rejected");
        [model submit:@"  速记一条\n第二行  "];
        [model submit:@"不要重复发送"];
        waitFor(^BOOL{ return !model.saving; }, @"create");
        expect(saves==1 && !model.draft.length, @"save once");
        login(view,origin,@"logout");
        waitFor(^BOOL{ return model.needsLogin && !model.items.count; }, @"logout clears reviews");
        login(view,origin,@"first");
        waitFor(^BOOL{ return [model.account isEqual:@"first"] && !model.loading; }, @"restore first");
        expect([model.draft isEqual:@"保留第一位用户的草稿"] && model.items.count==2, @"draft and daily cache isolated");
        [model refresh:YES];
        waitFor(^BOOL{ return model.needsLogin; }, @"expired session");
        expect(!model.items.count && !model.account && !c.editor, @"cleared on unauthorized");
        [model stop];
        c.model = nil;
        // Check the JavaScript type before bridging back. NSNumber's isEqual:
        // treats 1 and true as equal, but the settings page requires booleans.
        NSString *command = @"const value = await webkit.messageHandlers.aimoDesktopCard.postMessage('%@');"
            "if (typeof value !== 'boolean') throw new TypeError('Expected boolean'); return value;";
        NSString *status = [NSString stringWithFormat:command, @"status"];
        NSString *disable = [NSString stringWithFormat:command, @"disable"];
        NSString *enable = [NSString stringWithFormat:command, @"enable"];
        expect([evaluate(view,status) isEqual:@YES], @"read desktop state");
        expect(!evaluate(view,disable) && c.panel, @"reject writes outside settings");
        c.origin = [NSURL URLWithString:@"https://other.invalid"];
        expect(!evaluate(view,status), @"reject other origins");
        c.origin = origin;
        evaluate(view, @"history.pushState({}, '', '/settings/desktop'); window.changes=0;"
            "addEventListener('aimo:desktop-card-changed',()=>window.changes++)");
        waitFor(^BOOL{ return [view.URL.path isEqual:@"/settings/desktop"]; }, @"settings route");
        expect([evaluate(view,disable) isEqual:@NO] && !c.panel, @"settings disable");
        expect([evaluate(view,enable) isEqual:@YES] && c.panel, @"settings enable");
        expect([evaluate(view,enable) isEqual:@YES], @"idempotent set");
        [c hide:nil];
        expect([evaluate(view,status) isEqual:@NO], @"native hide");
        expect([evaluate(view,@"return window.changes") isEqual:@3], @"menu and settings notifications");
        [c watch:nil];
        puts("PASS desktop card");
    }
    return 0;
}
