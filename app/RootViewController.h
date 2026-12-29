#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

@interface RootViewController : UIViewController <WKNavigationDelegate, UIAlertViewDelegate>
@property (strong, nonatomic) WKWebView *webView;
@end
