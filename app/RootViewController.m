#import "RootViewController.h"

static NSString *const kDefaultsURLKey = @"url";

@interface RootViewController ()
@property (nonatomic, assign) NSInteger failCount;
@property (nonatomic, strong) NSTimer *retryTimer;
@end

@implementation RootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
    cfg.allowsInlineMediaPlayback = YES;
    cfg.mediaPlaybackRequiresUserAction = NO;

    WKWebView *wv = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:cfg];
    wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    wv.navigationDelegate = self;
    wv.backgroundColor = [UIColor blackColor];
    wv.opaque = NO;
    wv.scrollView.scrollEnabled = NO;
    wv.scrollView.bounces = NO;
    wv.scrollView.contentInset = UIEdgeInsetsZero;
    wv.allowsBackForwardNavigationGestures = NO;
    self.webView = wv;
    [self.view addSubview:wv];

    // Keep the screen on while the remote desktop is open.
    [UIApplication sharedApplication].idleTimerDisabled = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(willEnterForeground:)
                                                 name:UIApplicationWillEnterForegroundNotification
                                               object:nil];

    NSString *url = [self configuredURL];
    if (url.length > 0) {
        [self loadURLString:url];
    } else {
        [self promptForURLWithMessage:@"Enter the myrdp URL, for example https://ipad4.aitun.cc/?t=TOKEN"];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.retryTimer invalidate];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (void)willEnterForeground:(NSNotification *)note {
    if (self.webView.URL == nil) {
        NSString *url = [self configuredURL];
        if (url.length > 0) {
            [self loadURLString:url];
        }
    }
}

#pragma mark - Config

// URL lookup order:
//   1. NSUserDefaults ("url"), set from the in-app prompt
//   2. /var/mobile/Media/ipadrdp.txt  (first non-empty, non-# line)
//   3. config.txt inside the app bundle
- (NSString *)configuredURL {
    NSString *s = [[NSUserDefaults standardUserDefaults] stringForKey:kDefaultsURLKey];
    if (s.length > 0) {
        return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    NSArray *paths = @[@"/var/mobile/Media/ipadrdp.txt",
                       [[NSBundle mainBundle] pathForResource:@"config" ofType:@"txt"] ?: @""];
    for (NSString *path in paths) {
        if (path.length == 0) continue;
        NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (text == nil) continue;
        NSArray *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSString *line in lines) {
            NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (t.length > 0 && ![t hasPrefix:@"#"]) {
                return t;
            }
        }
    }
    return nil;
}

#pragma mark - Loading

- (void)loadURLString:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) {
        [self promptForURLWithMessage:@"That URL is not valid. Enter it again."];
        return;
    }
    self.failCount = 0;
    [self.retryTimer invalidate];
    self.retryTimer = nil;
    NSURLRequest *req = [NSURLRequest requestWithURL:url
                                         cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                     timeoutInterval:30];
    [self.webView loadRequest:req];
}

- (void)scheduleRetryOrPrompt {
    if (self.failCount < 6) {
        self.failCount += 1;
        [self.retryTimer invalidate];
        self.retryTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                           target:self
                                                         selector:@selector(retryFire:)
                                                         userInfo:nil
                                                          repeats:NO];
    } else {
        [self promptForURLWithMessage:@"Cannot reach the server. Check that the PC is on and myrdp is running, then retry or change the URL."];
    }
}

- (void)retryFire:(NSTimer *)timer {
    self.retryTimer = nil;
    NSString *url = [self configuredURL];
    if (url.length > 0) {
        NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:url]
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:30];
        [self.webView loadRequest:req];
    }
}

- (void)promptForURLWithMessage:(NSString *)message {
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"iPadRDP"
                                                    message:message
                                                   delegate:self
                                          cancelButtonTitle:nil
                                          otherButtonTitles:@"Connect", nil];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *tf = [alert textFieldAtIndex:0];
    tf.keyboardType = UIKeyboardTypeURL;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.placeholder = @"https://ipad4.aitun.cc/?t=TOKEN";
    NSString *cur = [self configuredURL];
    tf.text = cur ?: @"";
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    NSString *text = [[alertView textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setObject:text forKey:kDefaultsURLKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self loadURLString:text];
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    self.failCount = 0;
    [self.retryTimer invalidate];
    self.retryTimer = nil;
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self scheduleRetryOrPrompt];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self scheduleRetryOrPrompt];
}

@end
