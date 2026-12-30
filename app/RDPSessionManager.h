#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "RDPSession.h"
#import "Bookmark.h"

// One live RDP connection kept by the manager. A connection stays alive when
// the session screen is "minimized" (popped back to the computer list), so
// the user can switch between computers.
@interface RDPSessionEntry : NSObject

@property (nonatomic, strong) Bookmark *bookmark;
@property (nonatomic, readonly) RDPSession *session;
@property (nonatomic, weak) id<RDPSessionDelegate> observer; // visible screen, if any
@property (nonatomic, assign) int remoteW;
@property (nonatomic, assign) int remoteH;
@property (nonatomic, assign) BOOL connected;
@property (nonatomic, assign) BOOL ended;
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, assign) CGImageRef image; // latest frame, owned (retained)

- (void)setFrameImage:(CGImageRef)img;

@end

// Keeps RDP sessions per bookmark and routes clipboard text through the iPad
// pasteboard, so text can be copied on one computer and pasted on another.
@interface RDPSessionManager : NSObject

+ (instancetype)shared;

// Returns the live entry for this computer, or creates and starts one.
- (RDPSessionEntry *)entryForBookmark:(Bookmark *)bookmark;

// Closes the connection completely and forgets the entry.
- (void)closeEntry:(RDPSessionEntry *)entry;

// YES while this computer has a live connection (connecting or connected).
- (BOOL)isBookmarkActive:(Bookmark *)bookmark;

// All live connections (connecting or connected), including the visible one.
- (NSArray *)activeEntries;

// Posted when a connection starts, connects, fails or ends.
extern NSString * const RDPSessionManagerDidChangeNotification;

@end
