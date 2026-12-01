#import "AppLanguage.h"
#import "SettingsPage.h"
#import <WebKit/WebKit.h>

@interface SettingsPage () <WKNavigationDelegate,WKScriptMessageHandler>
@end

@implementation SettingsPage {
    WKWebView *_web;
    NSURL *_pageURL;
    void (^_action)(NSString *, id, NSString *);
    NSDictionary *_state;
    NSArray *_labelKeys;
    BOOL _ready;
}
- (instancetype)initWithAction:(void (^)(NSString *, id, NSString *))action {
    if ((self = [super init])) {
        _action = [action copy];
        _pageURL = [NSBundle.mainBundle URLForResource:@"index" withExtension:@"html" subdirectory:@"ui"];
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        [config.userContentController addScriptMessageHandler:self name:@"settings"];
        _web = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:config];
        _web.navigationDelegate = self;
        [_web loadFileURL:_pageURL allowingReadAccessToURL:NSBundle.mainBundle.resourceURL];
    }
    return self;
}
- (NSView *)view { return _web; }
- (void)invalidate {
    [_web.configuration.userContentController removeScriptMessageHandlerForName:@"settings"];
    _web.navigationDelegate = nil;
}
- (BOOL)isSettingsURL:(NSURL *)url {
    return url.isFileURL && [url.URLByStandardizingPath.path isEqualToString:_pageURL.URLByStandardizingPath.path];
}
- (void)displayState:(NSDictionary *)state {
    if ([_state isEqual:state]) return;
    _state = [state copy];
    if (_ready) [self sendState];
}
- (void)localize {
    if (!_ready) return;
    NSMutableDictionary *strings = [NSMutableDictionary dictionary];
    for (id key in _labelKeys) {
        if ([key isKindOfClass:NSString.class]) strings[key] = AppText(key);
    }
    [_web callAsyncJavaScript:@"localizeSettings(strings, language)"
        arguments:@{@"strings":strings, @"language":AppLanguageCode()} inFrame:nil
        inContentWorld:WKContentWorld.pageWorld completionHandler:nil];
}
- (void)sendState {
    if (_state) [_web callAsyncJavaScript:@"applySettings(state)" arguments:@{@"state":_state}
        inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:nil];
}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.mainFrame || ![self isSettingsURL:message.frameInfo.request.URL] ||
        ![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *body = message.body;
    NSString *action = body[@"action"];
    if (![action isKindOfClass:NSString.class]) return;
    if ([action isEqualToString:@"ready"]) {
        if (![body[@"value"] isKindOfClass:NSArray.class]) return;
        _labelKeys = [body[@"value"] copy];
        _ready = YES;
        [self localize];
        [self sendState];
    } else {
        _action(action,body[@"value"],body[@"key"]);
    }
}
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    BOOL local = action.targetFrame.isMainFrame && [self isSettingsURL:action.request.URL];
    decisionHandler(local ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    _ready = NO;
    [webView loadFileURL:_pageURL allowingReadAccessToURL:NSBundle.mainBundle.resourceURL];
}
@end
