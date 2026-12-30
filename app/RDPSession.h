#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "Bookmark.h"

@class RDPSession;

@protocol RDPSessionDelegate <NSObject>
// All delegate methods are called on the main thread.
- (void)sessionDidConnect:(RDPSession *)session;
- (void)session:(RDPSession *)session didFailWithMessage:(NSString *)message;
- (void)sessionDidDisconnect:(RDPSession *)session message:(NSString *)message;
// image is released after this call returns; retain it if needed.
- (void)session:(RDPSession *)session didResizeToWidth:(int)width height:(int)height image:(CGImageRef)image;
- (void)session:(RDPSession *)session didRenderImage:(CGImageRef)image;
- (void)session:(RDPSession *)session didReceiveClipboardText:(NSString *)text;
@end

// Native FreeRDP client session (standard RDP protocol, port 3389 by default).
@interface RDPSession : NSObject

@property (nonatomic, weak) id<RDPSessionDelegate> delegate;

- (instancetype)initWithBookmark:(Bookmark *)bookmark screenSize:(CGSize)size;
- (void)start;
- (void)disconnect;

// Input. Safe to call from the main thread.
- (void)sendMouseFlags:(uint16_t)flags x:(uint16_t)x y:(uint16_t)y;
- (void)sendScancode:(uint16_t)code extended:(BOOL)extended down:(BOOL)down;
- (void)sendUnicode:(uint16_t)ch down:(BOOL)down;
// Sends local text to the remote clipboard (text only).
- (void)sendClipboardText:(NSString *)text;
// Asks the remote desktop to change its resolution (dynamic resize, DisplayControl).
- (void)requestDesktopSizeWidth:(uint16_t)width height:(uint16_t)height;

@end

// Writes one line to the debug log in the app's temp directory.
void IPadRDPDebugLog(NSString *message);
