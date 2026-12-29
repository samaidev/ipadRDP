#import <UIKit/UIKit.h>
#import "Bookmark.h"

// Full-screen RDP session: shows the remote desktop, maps touch to mouse,
// provides a toolbar + hidden text field for keyboard input and clipboard.
@interface RDPSessionViewController : UIViewController
- (instancetype)initWithBookmark:(Bookmark *)bookmark;
@end
