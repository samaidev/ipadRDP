#import "RDPSessionManager.h"
#import <UIKit/UIKit.h>

NSString * const RDPSessionManagerDidChangeNotification = @"RDPSessionManagerDidChangeNotification";

@interface RDPSessionEntry ()
@property (nonatomic, strong, readwrite) RDPSession *session;
@end

@implementation RDPSessionEntry

- (void)setFrameImage:(CGImageRef)img {
    if (img)
        CGImageRetain(img);
    if (_image)
        CGImageRelease(_image);
    _image = img;
}

- (void)dealloc {
    if (_image)
        CGImageRelease(_image);
}

@end

@interface RDPSessionManager () <RDPSessionDelegate>
@property (nonatomic, strong) NSMutableDictionary *entries; // key -> RDPSessionEntry
@end

@implementation RDPSessionManager

+ (instancetype)shared {
    static RDPSessionManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[RDPSessionManager alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _entries = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSString *)keyForBookmark:(Bookmark *)b {
    NSString *host = [(b.host ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    return [NSString stringWithFormat:@"%@@%@:%ld/%@/%@", b.username ?: @"", host, (long)(b.port > 0 ? b.port : 3389),
                                      b.domain ?: @"", b.password ?: @""];
}

- (RDPSessionEntry *)entryForBookmark:(Bookmark *)bookmark {
    NSString *key = [self keyForBookmark:bookmark];
    RDPSessionEntry *entry = self.entries[key];
    if (entry && !entry.ended) {
        entry.bookmark = bookmark;
        return entry;
    }
    if (entry)
        [self.entries removeObjectForKey:key];

    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGSize desktop = CGSizeMake(MAX(screen.width, screen.height), MIN(screen.width, screen.height));
    RDPSession *session = [[RDPSession alloc] initWithBookmark:bookmark screenSize:desktop];
    if (!session)
        return nil;

    entry = [[RDPSessionEntry alloc] init];
    entry.bookmark = bookmark;
    entry.session = session;
    entry.remoteW = (int)desktop.width;
    entry.remoteH = (int)desktop.height;
    self.entries[key] = entry;
    session.delegate = self;
    [session start];
    [[NSNotificationCenter defaultCenter] postNotificationName:RDPSessionManagerDidChangeNotification object:nil];
    return entry;
}

- (BOOL)isBookmarkActive:(Bookmark *)bookmark {
    if (!bookmark)
        return NO;
    RDPSessionEntry *entry = self.entries[[self keyForBookmark:bookmark]];
    return entry != nil && !entry.ended;
}

- (NSArray *)activeEntries {
    NSMutableArray *list = [NSMutableArray array];
    for (RDPSessionEntry *e in self.entries.allValues) {
        if (!e.ended)
            [list addObject:e];
    }
    return list;
}

- (void)forgetEntry:(RDPSessionEntry *)entry {
    NSString *found = nil;
    for (NSString *k in self.entries) {
        if (self.entries[k] == entry) {
            found = k;
            break;
        }
    }
    if (found)
        [self.entries removeObjectForKey:found];
}

- (void)closeEntry:(RDPSessionEntry *)entry {
    if (!entry)
        return;
    entry.observer = nil;
    entry.ended = YES;
    [self forgetEntry:entry];
    entry.session.delegate = nil;
    [entry.session disconnect];
    [[NSNotificationCenter defaultCenter] postNotificationName:RDPSessionManagerDidChangeNotification object:nil];
}

#pragma mark - RDPSessionDelegate

- (void)sessionDidConnect:(RDPSession *)session {
    RDPSessionEntry *entry = [self entryForSession:session];
    if (!entry)
        return;
    entry.connected = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:RDPSessionManagerDidChangeNotification object:nil];
    [entry.observer sessionDidConnect:session];
}

- (void)session:(RDPSession *)session didFailWithMessage:(NSString *)message {
    RDPSessionEntry *entry = [self entryForSession:session];
    if (!entry)
        return;
    entry.ended = YES;
    entry.errorMessage = message;
    [self forgetEntry:entry];
    [[NSNotificationCenter defaultCenter] postNotificationName:RDPSessionManagerDidChangeNotification object:nil];
    [entry.observer session:session didFailWithMessage:message];
}

- (void)sessionDidDisconnect:(RDPSession *)session message:(NSString *)message {
    RDPSessionEntry *entry = [self entryForSession:session];
    if (!entry)
        return;
    entry.ended = YES;
    entry.errorMessage = message;
    entry.connected = NO;
    [self forgetEntry:entry];
    [[NSNotificationCenter defaultCenter] postNotificationName:RDPSessionManagerDidChangeNotification object:nil];
    [entry.observer sessionDidDisconnect:session message:message];
}

- (void)session:(RDPSession *)session didResizeToWidth:(int)width height:(int)height image:(CGImageRef)image {
    RDPSessionEntry *entry = [self entryForSession:session];
    if (!entry)
        return;
    entry.remoteW = width;
    entry.remoteH = height;
    [entry setFrameImage:image];
    [entry.observer session:session didResizeToWidth:width height:height image:image];
}

- (void)session:(RDPSession *)session didRenderImage:(CGImageRef)image {
    RDPSessionEntry *entry = [self entryForSession:session];
    if (!entry)
        return;
    [entry setFrameImage:image];
    [entry.observer session:session didRenderImage:image];
}

- (void)session:(RDPSession *)session didReceiveClipboardText:(NSString *)text {
    RDPSessionEntry *entry = [self entryForSession:session];
    if (!entry || !entry.bookmark.clipboardEnabled || text.length == 0) {
        IPadRDPDebugLog([NSString stringWithFormat:@"clip: manager drop remote text (entry=%d enabled=%d len=%lu)",
                                                   entry != nil, entry ? (int)entry.bookmark.clipboardEnabled : 0,
                                                   (unsigned long)text.length]);
        return;
    }
    // Shared iPad pasteboard: copy on computer A, switch to computer B and the
    // text is pushed to B when its screen opens (or via 发送剪贴板).
    [UIPasteboard generalPasteboard].string = text;
    IPadRDPDebugLog([NSString stringWithFormat:@"clip: remote text set on iPad pasteboard len=%lu",
                                               (unsigned long)text.length]);
    [entry.observer session:session didReceiveClipboardText:text];
}

- (RDPSessionEntry *)entryForSession:(RDPSession *)session {
    for (RDPSessionEntry *e in self.entries.allValues) {
        if (e.session == session)
            return e;
    }
    return nil;
}

@end
