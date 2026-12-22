#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>
#import "AIMOCardModel.h"

typedef void (*AIMOOpen)(const char *action, const char *memo);
static const CGFloat Width = 328, Height = 292;

@interface AIMOCardPanel : NSPanel
@end
@implementation AIMOCardPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface AIMOEditor : NSTextView
@property (nonatomic, copy) void (^commit)(void);
@property (nonatomic, copy) void (^dismiss)(void);
@end
@implementation AIMOEditor
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.keyCode == 36 || event.keyCode == 76) &&
        (event.modifierFlags & NSEventModifierFlagCommand) && !self.hasMarkedText) {
        self.commit();
        return YES;
    }
    return [super performKeyEquivalent:event];
}
- (void)cancelOperation:(id)sender {
    if (self.hasMarkedText) [super cancelOperation:sender];
    else self.dismiss();
}
@end

static BOOL dark(void) {
    return [[NSAppearance.currentDrawingAppearance bestMatchFromAppearancesWithNames:
             @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
}

static NSColor *green(void) {
    return dark() ? [NSColor colorWithSRGBRed:.58 green:.88 blue:.71 alpha:1] :
                    [NSColor colorWithSRGBRed:.06 green:.40 blue:.24 alpha:1];
}

@interface AIMOCardSurface : NSView
@end
@implementation AIMOCardSurface
- (BOOL)mouseDownCanMoveWindow { return YES; }
- (void)mouseDown:(NSEvent *)event { [self.window performWindowDragWithEvent:event]; }
- (void)drawRect:(NSRect)dirty {
    NSBezierPath *background = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:22 yRadius:22];
    [background addClip];
    [(dark() ? [NSColor colorWithSRGBRed:.09 green:.13 blue:.12 alpha:1] :
               [NSColor colorWithSRGBRed:.985 green:.995 blue:.985 alpha:1]) setFill];
    NSRectFill(self.bounds);
    NSColor *start = dark() ? [NSColor colorWithSRGBRed:.13 green:.28 blue:.21 alpha:1] :
                              [NSColor colorWithSRGBRed:.78 green:.93 blue:.73 alpha:1];
    NSColor *end = dark() ? [NSColor colorWithSRGBRed:.12 green:.22 blue:.20 alpha:1] :
                            [NSColor colorWithSRGBRed:.84 green:.96 blue:.89 alpha:1];
    [[[NSGradient alloc] initWithStartingColor:start endingColor:end]
        drawInRect:NSMakeRect(0, Height - 52, Width, 52) angle:0];
    [[NSColor.labelColor colorWithAlphaComponent:.08] setStroke];
    [background stroke];
}
@end

@interface AIMOActionButton : NSButton
@end
@implementation AIMOActionButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)drawRect:(NSRect)dirty {
    [[green() colorWithAlphaComponent:self.highlighted ? .22 : .12] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:12 yRadius:12] fill];
    NSDictionary *attributes = @{NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
                                 NSForegroundColorAttributeName:self.enabled ? green() : NSColor.disabledControlTextColor};
    NSSize size = [self.title sizeWithAttributes:attributes];
    [self.title drawAtPoint:NSMakePoint(round((self.bounds.size.width - size.width)/2),
                                       round((self.bounds.size.height - size.height)/2)) withAttributes:attributes];
}
@end

@interface AIMOCard : NSObject <NSWindowDelegate, NSTextViewDelegate, WKScriptMessageHandlerWithReply>
@property (nonatomic) AIMOOpen open;
@property (nonatomic, strong) NSURL *origin;
@property (nonatomic, strong) AIMOCardPanel *panel;
@property (nonatomic, strong) AIMOCardModel *model;
@property (nonatomic, weak) WKWebView *mainView;
@property (nonatomic, strong) NSTextField *titleLabel, *meta, *date, *excerpt, *position, *hint;
@property (nonatomic, strong) NSButton *previous, *next, *openNote, *action, *cancel;
@property (nonatomic, strong) NSScrollView *scroll;
@property (nonatomic, strong) AIMOEditor *editor;
@property (nonatomic, copy) NSString *selectedID, *account;
@property (nonatomic) BOOL composeAfterLogin, draftError;
@end

static char MainViewObservation;

@implementation AIMOCard

- (NSTextField *)label:(NSRect)frame size:(CGFloat)size weight:(NSFontWeight)weight {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.frame = frame;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [_panel.contentView addSubview:label];
    return label;
}

- (NSButton *)button:(NSString *)symbol label:(NSString *)label x:(CGFloat)x y:(CGFloat)y action:(SEL)action {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    NSButton *b = [NSButton buttonWithImage:image target:self action:action];
    b.frame = NSMakeRect(x,y,32,30);
    b.bordered = NO;
    b.toolTip = label;
    b.accessibilityLabel = label;
    [_panel.contentView addSubview:b];
    return b;
}

- (void)makePanel {
    NSRect rect = NSMakeRect(0,0,Width,Height);
    _panel = [[AIMOCardPanel alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    _panel.title = @"Aimo 桌面小组件";
    _panel.releasedWhenClosed = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.floatingPanel = NO;
    _panel.opaque = NO;
    _panel.hasShadow = YES;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.level = CGWindowLevelForKey(kCGDesktopIconWindowLevelKey) + 1;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle |
        NSWindowCollectionBehaviorFullScreenNone;
    _panel.contentView = [[AIMOCardSurface alloc] initWithFrame:rect];
    NSImageView *logo = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    logo.frame = NSMakeRect(15,251,30,30);
    [_panel.contentView addSubview:logo];
    _titleLabel = [self label:NSMakeRect(52,255,162,22) size:15 weight:NSFontWeightSemibold];
    [self button:@"ellipsis.circle" label:@"小组件设置" x:283 y:251 action:@selector(menu:)];
    _cancel = [self button:@"xmark" label:@"返回回顾，保留草稿" x:248 y:251 action:@selector(cancel:)];
    _meta = [self label:NSMakeRect(20,203,139,20) size:12 weight:NSFontWeightMedium];
    _date = [self label:NSMakeRect(158,203,150,20) size:12 weight:NSFontWeightRegular];
    _date.alignment = NSTextAlignmentRight;
    _date.textColor = _meta.textColor = NSColor.secondaryLabelColor;
    _excerpt = [self label:NSMakeRect(20,96,288,98) size:17 weight:NSFontWeightRegular];
    _excerpt.cell.wraps = YES;
    _excerpt.cell.truncatesLastVisibleLine = YES;
    _excerpt.maximumNumberOfLines = 4;
    _excerpt.lineBreakMode = NSLineBreakByWordWrapping;
    _openNote = [NSButton buttonWithTitle:@"打开原文" target:self action:@selector(openNote:)];
    _openNote.transparent = YES;
    _openNote.frame = _excerpt.frame;
    _openNote.toolTip = @"在 Aimo 中打开原文";
    [_panel.contentView addSubview:_openNote];
    _previous = [self button:@"chevron.left" label:@"上一条" x:195 y:63 action:@selector(page:)];
    _next = [self button:@"chevron.right" label:@"下一条" x:282 y:63 action:@selector(page:)];
    _position = [self label:NSMakeRect(225,69,59,18) size:12 weight:NSFontWeightMedium];
    _position.alignment = NSTextAlignmentCenter;
    _position.textColor = NSColor.secondaryLabelColor;
    _hint = [self label:NSMakeRect(20,68,172,20) size:12 weight:NSFontWeightRegular];
    _hint.textColor = NSColor.secondaryLabelColor;
    _action = [[AIMOActionButton alloc] initWithFrame:NSMakeRect(16,15,296,40)];
    _action.bordered = NO;
    _action.target = self;
    _action.action = @selector(perform:);
    [_panel.contentView addSubview:_action];
    NSString *pos = [NSUserDefaults.standardUserDefaults stringForKey:@"AIMOCardPosition"];
    if (pos) [_panel setFrameOrigin:NSPointFromString(pos)];
    else [self center:nil];
    _panel.delegate = self;
    [self constrain:nil];
}

- (void)center:(id)sender {
    NSRect screen = NSScreen.screens.firstObject.visibleFrame;
    [_panel setFrameTopLeftPoint:NSMakePoint(NSMinX(screen) + 24,NSMaxY(screen) - 24)];
}

- (void)constrain:(NSNotification *)notification {
    if (!_panel) return;
    NSRect bounds = (_panel.screen ?: NSScreen.screens.firstObject).visibleFrame;
    NSPoint p = _panel.frame.origin;
    p.x = MAX(NSMinX(bounds),MIN(p.x,NSMaxX(bounds)-Width));
    p.y = MAX(NSMinY(bounds),MIN(p.y,NSMaxY(bounds)-Height));
    [_panel setFrameOrigin:p];
}

- (void)windowDidMove:(NSNotification *)notification {
    [NSUserDefaults.standardUserDefaults setObject:NSStringFromPoint(_panel.frame.origin) forKey:@"AIMOCardPosition"];
}

- (void)show {
    if (_panel) { [_panel orderFrontRegardless]; return; }
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"AIMOCardEnabled"];
    [self makePanel];
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [support URLByAppendingPathComponent:@"com.aimo.app/DesktopCard" isDirectory:YES];
    _model = [[AIMOCardModel alloc] initWithOrigin:_origin cookieStore:WKWebsiteDataStore.defaultDataStore.httpCookieStore
                                         directory:directory];
    __weak AIMOCard *weakSelf = self;
    _model.changed = ^{ [weakSelf render]; };
    _model.saved = ^{
        AIMOCard *card = weakSelf;
        [card endEditing];
        if (card) card.open("saved", NULL);
    };
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(constrain:)
        name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dayChanged:)
        name:NSCalendarDayChangedNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(dayChanged:)
        name:NSWorkspaceDidWakeNotification object:nil];
    [_model start];
    [_panel orderFrontRegardless];
    [self notifySettings];
}

// Keep the hosted page's capability limited to this switch. No Tauri IPC or session
// data is exposed to JavaScript, including during an OIDC round trip.
static NSString *const CardHandler = @"aimoDesktopCard";

- (BOOL)matchesScheme:(NSString *)scheme host:(NSString *)host port:(NSInteger)port {
    NSInteger standard = [scheme isEqual:@"https"] ? 443 : 80;
    return [scheme isEqual:_origin.scheme] && [host.lowercaseString isEqual:_origin.host.lowercaseString] &&
           (port ?: standard) == (_origin.port.integerValue ?: standard);
}

- (void)notifySettings {
    NSURL *url = _mainView.URL;
    if (![self matchesScheme:url.scheme host:url.host port:url.port.integerValue]) return;
    [_mainView evaluateJavaScript:@"window.dispatchEvent(new Event('aimo:desktop-card-changed'))"
                completionHandler:nil];
}

- (void)userContentController:(WKUserContentController *)controller
      didReceiveScriptMessage:(WKScriptMessage *)message
                 replyHandler:(void (^)(id, NSString *))reply {
    WKSecurityOrigin *sender = message.frameInfo.securityOrigin;
    NSURL *url = _mainView.URL;
    if (!message.frameInfo.isMainFrame || !_mainView || message.webView != _mainView ||
        ![self matchesScheme:sender.protocol host:sender.host port:sender.port] ||
        ![self matchesScheme:url.scheme host:url.host port:url.port.integerValue]) {
        reply(nil, @"Unsupported page");
        return;
    }
    if ([message.body isEqual:@"status"]) {
        reply(_panel ? @YES : @NO, nil);
        return;
    }
    BOOL enabled = [message.body isEqual:@"enable"];
    if (![url.path isEqual:@"/settings/desktop"] || (!enabled && ![message.body isEqual:@"disable"])) {
        reply(nil, @"Unsupported action");
        return;
    }
    if (enabled && !_panel) [self show];
    if (!enabled && _panel) [self hide:nil];
    // hide: can refuse while a note is saving or if its draft could not be written.
    reply(_panel ? @YES : @NO, nil);
}


// HttpOnly changes do not always trigger a WKHTTPCookieStoreObserver notification.
// Login and logout also navigate the main view, including SPA history changes.
- (void)watch:(WKWebView *)view {
    if (_mainView == view) return;
    [_mainView removeObserver:self forKeyPath:@"URL" context:&MainViewObservation];
    [_mainView removeObserver:self forKeyPath:@"loading" context:&MainViewObservation];
    [_mainView.configuration.userContentController removeScriptMessageHandlerForName:CardHandler
                                                                      contentWorld:WKContentWorld.pageWorld];
    _mainView = view;
    [view.configuration.userContentController addScriptMessageHandlerWithReply:self
                                                                  contentWorld:WKContentWorld.pageWorld
                                                                          name:CardHandler];
    [view addObserver:self forKeyPath:@"URL" options:0 context:&MainViewObservation];
    [view addObserver:self forKeyPath:@"loading" options:0 context:&MainViewObservation];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (context == &MainViewObservation) {
        if (!_mainView.loading) [_model refresh:NO];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)dayChanged:(NSNotification *)notification { [_model refresh:NO]; }

- (void)hide:(id)sender {
    if (_model.saving || (_editor && ![_model storeDraft:_editor.string])) { NSBeep(); return; }
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"AIMOCardEnabled"];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [_model stop];
    _model = nil;
    [self endEditing];
    _excerpt.stringValue = @"";
    _panel.delegate = nil;
    [_panel orderOut:nil];
    [_panel close];
    _panel = nil;
    _selectedID = _account = nil;
    _composeAfterLogin = NO;
    [self notifySettings];
}

- (BOOL)windowShouldClose:(NSWindow *)sender { [self hide:nil]; return NO; }

- (NSUInteger)currentIndex {
    NSUInteger i = [[_model.items valueForKey:@"memoId"] indexOfObject:_selectedID ?: @""];
    return i == NSNotFound ? 0 : i;
}

- (void)page:(id)sender {
    NSInteger count = _model.items.count;
    if (!count) return;
    NSInteger index = ((NSInteger)[self currentIndex] + count + (sender == _next ? 1 : -1)) % count;
    _selectedID = _model.items[index][@"memoId"];
    [self render];
}

- (void)openNote:(id)sender {
    if (_selectedID && !_model.checking) _open("open",_selectedID.UTF8String);
}

- (void)render {
    if (!_panel || !_model) return;
    BOOL changed = _account && ![_account isEqual:_model.account];
    if (changed) {
        [self endEditing];
        _selectedID = nil;
        _composeAfterLogin = NO;
    }
    _account = _model.account;
    BOOL shield = _model.checking && _account != nil;
    if (shield) {
        _panel.contentView.hidden = YES;
        return;
    }
    _panel.contentView.hidden = NO;
    BOOL editing = _editor != nil;
    NSUInteger count = _model.items.count, index = [self currentIndex];
    NSDictionary *item = count ? _model.items[index] : nil;
    _selectedID = item[@"memoId"];
    _titleLabel.stringValue = editing ? @"快速记录" : @"每日回顾";
    _meta.hidden = _date.hidden = _excerpt.hidden = editing;
    _openNote.hidden = editing || !item;
    _previous.hidden = _next.hidden = _position.hidden = editing || count < 2;
    _cancel.hidden = !editing;
    _cancel.enabled = !_model.saving;
    _position.stringValue = [NSString stringWithFormat:@"%lu / %lu",(unsigned long)index+1,(unsigned long)count];
    _meta.stringValue = item ? item[@"source"] : @"Aimo";
    NSTimeInterval time = [item[@"createdAt"] doubleValue]/1000.0;
    _date.stringValue = time > 0 ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:time]
        dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle] : @"";
    _excerpt.stringValue = item ? item[@"content"] : (_model.status.length ? _model.status :
        (_account ? @"今天还没有回顾内容，先记下新的想法吧。" : @"正在检查登录状态…"));
    _hint.frame = NSMakeRect(20,68,editing || count < 2 ? 288 : 172,20);
    _hint.stringValue = editing ? (_draftError ? @"无法保存本地草稿" : @"仅自己可见  ·  ⌘↩ 保存") :
                        (item ? _model.status : @"");
    if (editing) {
        if (_model.saving || [_model.status hasPrefix:@"未确认"]) _hint.stringValue = _model.status;
        _editor.editable = !_model.saving;
        _action.title = _model.saving ? @"正在保存…" : @"保存";
        _action.enabled = !_model.saving && [_editor.string stringByTrimmingCharactersInSet:
                                           NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    } else if (_account) {
        _action.title = _model.draft.length ? @"继续草稿" : @"＋  快速记录";
        _action.enabled = YES;
    } else {
        _action.enabled = !_model.loading && !_model.checking;
        _action.title = _model.needsLogin ? @"打开 Aimo 登录" : (_action.enabled ? @"重新连接" : @"连接中…");
    }
    _action.accessibilityLabel = _action.title;
    if (_composeAfterLogin && _account && !editing) [self compose];
}

- (void)compose {
    [self show];
    if (!_account || _model.checking) {
        _composeAfterLogin = YES;
        if (_model.needsLogin) _open("login",NULL);
        return;
    }
    _composeAfterLogin = NO;
    if (!_editor) {
        _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(16,98,296,126)];
        _scroll.drawsBackground = NO;
        _scroll.hasVerticalScroller = YES;
        _scroll.autohidesScrollers = YES;
        _editor = [[AIMOEditor alloc] initWithFrame:(NSRect){NSZeroPoint, _scroll.contentSize}];
        _editor.verticallyResizable = YES;
        _editor.horizontallyResizable = NO;
        _editor.autoresizingMask = NSViewWidthSizable;
        _editor.textContainer.widthTracksTextView = YES;
        _editor.richText = NO;
        _editor.allowsUndo = YES;
        _editor.drawsBackground = NO;
        _editor.textColor = NSColor.labelColor;
        _editor.font = [NSFont systemFontOfSize:16];
        _editor.accessibilityLabel = @"速记内容";
        _editor.string = _model.draft;
        _editor.delegate = self;
        __weak AIMOCard *weakSelf = self;
        _editor.commit = ^{ [weakSelf perform:nil]; };
        _editor.dismiss = ^{ [weakSelf cancel:nil]; };
        _scroll.documentView = _editor;
        [_panel.contentView addSubview:_scroll];
        [self render];
    }
    [self focusEditor];
}

- (void)focusEditor {
    // Make a shortcut invoked over the main window usable, then return to the desktop.
    _panel.level = NSNormalWindowLevel;
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_editor];
    [_editor setSelectedRange:NSMakeRange(_editor.string.length,0)];
}

- (void)endEditing {
    _panel.level = CGWindowLevelForKey(kCGDesktopIconWindowLevelKey) + 1;
    _editor.delegate = nil;
    [_panel makeFirstResponder:nil];
    [_scroll removeFromSuperview];
    _editor = nil;
    _scroll = nil;
    _draftError = NO;
}

- (void)cancel:(id)sender {
    if (_model.saving) return;
    if (![_model storeDraft:_editor.string]) { NSBeep(); return; }
    [self endEditing];
    [self render];
}

- (void)textDidChange:(NSNotification *)notification {
    _draftError = ![_model storeDraft:_editor.string];
    [self render];
}

- (void)perform:(id)sender {
    if (_model.checking || _model.saving) return;
    if (_editor) [_model submit:_editor.string];
    else if (_account) [self compose];
    else if (_model.needsLogin) _open("login",NULL);
    else [_model refresh:YES];
}

- (void)refresh:(id)sender { [_model refresh:YES]; }
- (void)showHome:(id)sender { _open("home",NULL); }

- (void)loginItem:(id)sender {
    if (@available(macOS 13.0,*)) {
        SMAppService *service = SMAppService.mainAppService;
        NSError *error = nil;
        if (service.status == SMAppServiceStatusEnabled) [service unregisterAndReturnError:&error];
        else if (service.status != SMAppServiceStatusRequiresApproval) [service registerAndReturnError:&error];
        if (service.status == SMAppServiceStatusRequiresApproval) [SMAppService openSystemSettingsLoginItems];
        else if (error) [[NSAlert alertWithError:error] runModal];
    }
}

- (void)menu:(NSButton *)button {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"打开 Aimo" action:@selector(showHome:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"刷新回顾" action:@selector(refresh:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"移回主屏" action:@selector(center:) keyEquivalent:@""].target = self;
    if (@available(macOS 13.0,*)) {
        NSMenuItem *login = [menu addItemWithTitle:@"登录时启动" action:@selector(loginItem:) keyEquivalent:@""];
        login.target = self;
        login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled ?
                      NSControlStateValueOn : NSControlStateValueOff;
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"隐藏桌面小组件" action:@selector(hide:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"退出 Aimo" action:@selector(terminate:) keyEquivalent:@""].target = NSApp;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,0) inView:button];
}
@end

// The Tauri event loop owns the application. Only the main thread calls these functions.
static AIMOCard *card;

bool aimo_card_setup(const char *origin, AIMOOpen callback) {
    card = [AIMOCard new];
    card.origin = [NSURL URLWithString:[NSString stringWithUTF8String:origin]];
    card.open = callback;
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"AIMOCardEnabled"]) [card show];
    return card.panel != nil;
}

void aimo_card_watch(void *view) { [card watch:(__bridge WKWebView *)view]; }

bool aimo_card_visible(void) { return card.panel != nil; }

void aimo_card_toggle(void) {
    if (card.panel) [card hide:nil];
    else [card show];
}

void aimo_card_compose(void) { [card compose]; }
