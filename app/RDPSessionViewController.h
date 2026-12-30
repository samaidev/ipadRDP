#import <UIKit/UIKit.h>
#import "RDPSessionManager.h"

// Full-screen RDP session screen: shows the remote desktop, maps touch to
// mouse, provides a toolbar + hidden text field for keyboard input and
// clipboard. Close disconnects; minimize keeps the connection alive.
@interface RDPSessionViewController : UIViewController
- (instancetype)initWithEntry:(RDPSessionEntry *)entry;
@end
