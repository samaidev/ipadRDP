#import <UIKit/UIKit.h>
#import "Bookmark.h"

// Modal editor for one bookmark (name, host, port, user, password, domain,
// clipboard sync and certificate option).
@interface BookmarkEditorController : UITableViewController

@property (nonatomic, strong) Bookmark *bookmark;
@property (nonatomic, copy) void (^onSave)(Bookmark *bookmark);

- (instancetype)initWithBookmark:(Bookmark *)bookmark;

@end
