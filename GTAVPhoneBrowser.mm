#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static BOOL gCreatingBrowser = NO;
static IMP gOrigInitWithFrameConfig = NULL;

@interface PhoneBrowserManager : NSObject <WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, UITextFieldDelegate>
@property (nonatomic, weak) WKWebView *hudWebView;
@property (nonatomic, strong) UIView *container;
@property (nonatomic, strong) WKWebView *browser;
@property (nonatomic, strong) UITextField *urlField;
+ (instancetype)shared;
@end

@implementation PhoneBrowserManager

+ (instancetype)shared {
    static PhoneBrowserManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [PhoneBrowserManager new]; });
    return inst;
}

- (void)closeInternal:(BOOL)notifyJS {
    WKWebView *wv = self.browser;
    UIView *box = self.container;
    self.browser = nil;
    self.container = nil;
    self.urlField = nil;

    if (box) {
        box.hidden = YES;
        [box endEditing:YES];
        [box removeFromSuperview];
    }
    if (wv) {
        wv.hidden = YES;
        wv.navigationDelegate = nil;
        wv.UIDelegate = nil;
        [wv stopLoading];
        [wv.configuration.userContentController removeAllUserScripts];
        [wv evaluateJavaScript:@"document.querySelectorAll('video,audio').forEach(function(v){try{v.pause();v.muted=true;v.removeAttribute('src');v.srcObject=null;v.load();v.remove();}catch(e){}});" completionHandler:nil];
        if (@available(iOS 15.0, *)) {
            [wv pauseAllMediaPlaybackWithCompletionHandler:nil];
            [wv setAllMediaPlaybackSuspended:YES completionHandler:nil];
        }
        if (@available(iOS 14.5, *)) {
            [wv closeAllMediaPresentationsWithCompletionHandler:nil];
        }
        [wv loadHTMLString:@"" baseURL:nil];
        [wv removeFromSuperview];
    }
    if (self.hudWebView.window) {
        [self.hudWebView.window endEditing:YES];
    }
    if (notifyJS && self.hudWebView) {
        [self.hudWebView evaluateJavaScript:@"window.__rpBrowserClosed && window.__rpBrowserClosed();" completionHandler:nil];
    }
}

- (void)openWithDict:(NSDictionary *)d fromWebView:(WKWebView *)hudWV {
    self.hudWebView = hudWV;
    [self closeInternal:NO];

    NSString *urlStr = d[@"url"] ?: @"https://www.google.com";
    NSString *app = d[@"app"] ?: @"safari";
    BOOL isBrowser = [app isEqualToString:@"safari"] || [app isEqualToString:@"chrome"];

    CGFloat rawX = [d[@"x"] doubleValue];
    CGFloat rawY = [d[@"y"] doubleValue];
    CGFloat w = MAX([d[@"w"] doubleValue], 140.0);
    CGFloat h = MAX([d[@"h"] doubleValue], 220.0);
    CGFloat vw = [d[@"vw"] doubleValue];
    CGFloat vh = [d[@"vh"] doubleValue];

    UIEdgeInsets ins = hudWV.scrollView.adjustedContentInset;
    UIEdgeInsets safe = hudWV.safeAreaInsets;
    CGFloat ox = ins.left;
    if (ox < 1.0) {
        if (vw > 0 && (hudWV.bounds.size.width - vw) > 2.0) {
            ox = (safe.left > 0) ? safe.left : (hudWV.bounds.size.width - vw) * 0.5;
        } else if (vw <= 0) {
            ox = safe.left;
        }
    }
    CGFloat oy = ins.top;
    if (oy < 1.0 && vh > 0 && (hudWV.bounds.size.height - vh) > 2.0) {
        oy = safe.top;
    }

    UIView *host = hudWV.superview ?: hudWV;
    CGRect rInHud = CGRectMake(rawX + ox, rawY + oy, w, h);
    CGRect rInHost = (host == hudWV) ? rInHud : [hudWV convertRect:rInHud toView:host];

    UIView *box = [[UIView alloc] initWithFrame:rInHost];
    box.backgroundColor = UIColor.blackColor;
    box.clipsToBounds = YES;

    CGFloat barH = isBrowser ? 26.0 : 0.0;

    if (isBrowser) {
        UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(4, 2, w - 8, 22)];
        tf.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        tf.textColor = UIColor.whiteColor;
        tf.font = [UIFont systemFontOfSize:10.5];
        tf.layer.cornerRadius = 6;
        tf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 22)];
        tf.leftViewMode = UITextFieldViewModeAlways;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        tf.returnKeyType = UIReturnKeyGo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Tìm Google hoặc web..." attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.45]}];
        tf.text = urlStr;
        tf.delegate = self;
        [box addSubview:tf];
        self.urlField = tf;
    }

    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.websiteDataStore = [WKWebsiteDataStore defaultDataStore];
    cfg.allowsInlineMediaPlayback = YES;
    cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;

    CGFloat targetW = 360.0;
    CGFloat scale = MIN(1.0, w / targetW);
    NSString *vpContent = [NSString stringWithFormat:@"width=%.0f, initial-scale=%.4f, minimum-scale=%.4f, maximum-scale=%.4f, user-scalable=no, viewport-fit=cover", targetW, scale, scale, scale];
    NSString *vpJS = [NSString stringWithFormat:
        @"(function(){"
         "var c='%@';"
         "function fix(){var h=document.head||document.documentElement;if(!h)return;"
         "var ms=h.querySelectorAll('meta[name=\"viewport\"]');"
         "if(ms.length===1&&ms[0].getAttribute('content')===c)return;"
         "for(var i=1;i<ms.length;i++)ms[i].remove();"
         "var m=ms[0]||document.createElement('meta');"
         "m.setAttribute('name','viewport');m.setAttribute('content',c);"
         "if(!m.parentNode)h.appendChild(m);}"
         "fix();"
         "document.addEventListener('DOMContentLoaded',fix,{once:true});"
         "window.addEventListener('load',fix,{once:true});})();", vpContent];
    [cfg.userContentController addUserScript:[[WKUserScript alloc] initWithSource:vpJS injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];

    NSString *cssJS =
        @"(function(){"
         "if(!/tiktok\\.com$/i.test(location.hostname))return;"
         "var st=document.createElement('style');"
         "st.textContent='[class*=\"OpenApp\"],[class*=\"AppBanner\"],[class*=\"DownloadBanner\"],[data-e2e=\"open-app\"]{display:none!important}';"
         "(document.head||document.documentElement).appendChild(st);})();";
    [cfg.userContentController addUserScript:[[WKUserScript alloc] initWithSource:cssJS injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];

    CGFloat visH = MAX(h - barH, 100.0);
    gCreatingBrowser = YES;
    WKWebView *wv = [[WKWebView alloc] initWithFrame:CGRectMake(0, barH, w, visH) configuration:cfg];
    gCreatingBrowser = NO;

    wv.customUserAgent = @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1";
    wv.backgroundColor = UIColor.blackColor;
    wv.opaque = YES;
    wv.scrollView.bounces = YES;
    wv.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    wv.allowsBackForwardNavigationGestures = YES;
    wv.navigationDelegate = self;
    wv.UIDelegate = self;

    [box addSubview:wv];
    if (host == hudWV) {
        [hudWV addSubview:box];
    } else {
        [host insertSubview:box aboveSubview:hudWV];
    }

    self.container = box;
    self.browser = wv;

    NSURL *u = [NSURL URLWithString:urlStr];
    if (u) [wv loadRequest:[NSURLRequest requestWithURL:u]];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    NSString *raw = [textField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (raw.length == 0) return YES;
    NSString *target = nil;
    if ([raw hasPrefix:@"http://"] || [raw hasPrefix:@"https://"]) {
        target = raw;
    } else if (![raw containsString:@" "] && [raw containsString:@"."]) {
        target = [@"https://" stringByAppendingString:raw];
    } else {
        NSString *q = [raw stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        target = [@"https://www.google.com/search?q=" stringByAppendingString:(q ?: @"")];
    }
    NSURL *u = [NSURL URLWithString:target];
    if (u && self.browser) [self.browser loadRequest:[NSURLRequest requestWithURL:u]];
    return YES;
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"about"] && ![scheme isEqualToString:@"blob"] && ![scheme isEqualToString:@"data"]) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    NSString *host = url.host.lowercaseString ?: @"";
    if ([host containsString:@"apps.apple.com"] || [host containsString:@"itunes.apple.com"] || [host containsString:@"onelink.me"] || [host containsString:@"app.link"] || [host containsString:@"play.google.com"] || [host containsString:@"link.tiktok.com"]) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    decisionHandler((WKNavigationActionPolicy)(WKNavigationActionPolicyAllow + 2));
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    NSURL *url = navigationAction.request.URL;
    NSString *scheme = url.scheme.lowercaseString;
    NSString *host = url.host.lowercaseString ?: @"";
    if (!navigationAction.targetFrame.isMainFrame && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) && ![host containsString:@"onelink"] && ![host containsString:@"apps.apple.com"]) {
        [webView loadRequest:navigationAction.request];
    }
    return nil;
}

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
    if (self.urlField && webView.URL.absoluteString) {
        self.urlField.text = webView.URL.absoluteString;
    }
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:@"phoneBrowser"]) return;
    NSDictionary *dict = nil;
    if ([message.body isKindOfClass:[NSString class]]) {
        NSData *data = [(NSString *)message.body dataUsingEncoding:NSUTF8StringEncoding];
        dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    } else if ([message.body isKindOfClass:[NSDictionary class]]) {
        dict = (NSDictionary *)message.body;
    }
    if (![dict isKindOfClass:[NSDictionary class]]) return;
    NSString *act = dict[@"act"];
    WKWebView *wv = message.webView;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([act isEqualToString:@"open"] && wv) {
            [self openWithDict:dict fromWebView:wv];
        } else if ([act isEqualToString:@"close"]) {
            [self closeInternal:NO];
        }
    });
}

@end

static id hooked_initWithFrameConfig(id self, SEL _cmd, CGRect frame, WKWebViewConfiguration *config) {
    if (!gCreatingBrowser) {
        if (!config) config = [WKWebViewConfiguration new];
        if (!config.userContentController) config.userContentController = [WKUserContentController new];
        @try {
            [config.userContentController removeScriptMessageHandlerForName:@"phoneBrowser"];
            [config.userContentController addScriptMessageHandler:[PhoneBrowserManager shared] name:@"phoneBrowser"];
        } @catch (NSException *e) {}
    }
    typedef id (*InitFn)(id, SEL, CGRect, WKWebViewConfiguration *);
    return ((InitFn)gOrigInitWithFrameConfig)(self, _cmd, frame, config);
}

__attribute__((constructor))
static void initPhoneBrowserHook(void) {
    Method m = class_getInstanceMethod([WKWebView class], @selector(initWithFrame:configuration:));
    if (m) gOrigInitWithFrameConfig = method_setImplementation(m, (IMP)hooked_initWithFrameConfig);
}
