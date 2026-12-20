#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <SafariServices/SafariServices.h>
#import <objc/runtime.h>

static BOOL gCreatingBrowser = NO;
static IMP gOrigInitWithFrameConfig = NULL;

static UIViewController *topViewController(void) {
    UIWindow *win = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (s.activationState == UISceneActivationStateForegroundActive && [s isKindOfClass:[UIWindowScene class]]) {
            for (UIWindow *w in ((UIWindowScene *)s).windows) {
                if (w.isKeyWindow) { win = w; break; }
            }
        }
        if (win) break;
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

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
    if (self.browser) {
        [self.browser stopLoading];
        [self.browser loadHTMLString:@"" baseURL:nil];
        self.browser.navigationDelegate = nil;
        self.browser.UIDelegate = nil;
        [self.browser removeFromSuperview];
        self.browser = nil;
    }
    if (self.container) {
        [self.container removeFromSuperview];
        self.container = nil;
    }
    self.urlField = nil;
    if (notifyJS && self.hudWebView) {
        [self.hudWebView evaluateJavaScript:@"window.__rpBrowserClosed && window.__rpBrowserClosed();" completionHandler:nil];
    }
}

- (void)onClose { [self closeInternal:YES]; }

- (void)onSafariSheet {
    NSURL *u = self.browser.URL ?: [NSURL URLWithString:@"https://www.google.com"];
    UIViewController *vc = topViewController();
    if (vc && u) {
        SFSafariViewController *sf = [[SFSafariViewController alloc] initWithURL:u];
        [vc presentViewController:sf animated:YES completion:nil];
    }
}

- (UIButton *)mkBtn:(NSString *)title frame:(CGRect)f action:(SEL)sel bg:(UIColor *)bg {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = f;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:10];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 5;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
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

    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(rawX + ox, rawY + oy, w, h)];
    box.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.09 alpha:1.0];
    box.layer.cornerRadius = 12;
    box.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    box.clipsToBounds = YES;

    CGFloat barH = isBrowser ? 26.0 : 22.0;

    if (isBrowser) {
        UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(4, 2, w - 30, 22)];
        tf.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.13];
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
        [box addSubview:[self mkBtn:@"✕" frame:CGRectMake(w - 23, 2, 19, 22) action:@selector(onClose) bg:[UIColor colorWithRed:0.88 green:0.22 blue:0.22 alpha:0.95]]];
    } else {
        [box addSubview:[self mkBtn:@"Safari" frame:CGRectMake(4, 2, 42, 18) action:@selector(onSafariSheet) bg:[UIColor colorWithRed:0.15 green:0.45 blue:0.95 alpha:0.85]]];
        [box addSubview:[self mkBtn:@"✕" frame:CGRectMake(w - 23, 2, 19, 18) action:@selector(onClose) bg:[UIColor colorWithRed:0.88 green:0.22 blue:0.22 alpha:0.95]]];
    }

    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.websiteDataStore = [WKWebsiteDataStore defaultDataStore];
    cfg.allowsInlineMediaPlayback = YES;
    cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;

    CGFloat visH = MAX(h - barH, 100.0);
    CGFloat logicalW = 360.0;
    CGFloat scale = MIN(1.0, w / logicalW);
    CGFloat logicalH = visH / scale;

    gCreatingBrowser = YES;
    WKWebView *wv = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, logicalW, logicalH) configuration:cfg];
    gCreatingBrowser = NO;

    wv.customUserAgent = @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1";
    wv.backgroundColor = UIColor.blackColor;
    wv.opaque = YES;
    wv.scrollView.bounces = YES;
    wv.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    wv.allowsBackForwardNavigationGestures = YES;
    wv.navigationDelegate = self;
    wv.UIDelegate = self;

    wv.transform = CGAffineTransformMakeScale(scale, scale);
    wv.center = CGPointMake(w * 0.5, barH + visH * 0.5);

    [box addSubview:wv];
    [hudWV addSubview:box];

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
    if ([url.host.lowercaseString containsString:@"apps.apple.com"]) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    decisionHandler(WKNavigationActionPolicyAllow);
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    if (!navigationAction.targetFrame.isMainFrame && navigationAction.request.URL) {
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
