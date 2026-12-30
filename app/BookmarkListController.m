#import "BookmarkListController.h"
#import "Bookmark.h"
#import "BookmarkEditorController.h"
#import "RDPSessionViewController.h"
#import "RDPSessionManager.h"

@interface BookmarkListController ()
@property (nonatomic, strong) NSMutableArray *bookmarks;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation BookmarkListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"远程桌面";
    self.tableView.rowHeight = 60;
    self.tableView.tableFooterView = [[UIView alloc] init];

    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"编辑" style:UIBarButtonItemStylePlain target:self action:@selector(editTapped)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addTapped)];

    self.bookmarks = [NSMutableArray arrayWithArray:[Bookmark loadAll]];

    self.emptyLabel = [[UILabel alloc] initWithFrame:self.view.bounds];
    self.emptyLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.textColor = [UIColor grayColor];
    self.emptyLabel.font = [UIFont systemFontOfSize:18];
    self.emptyLabel.text = @"还没有电脑。\n点右上角的 + 添加电脑（IP 地址、用户名、密码、端口 3389）。";
    self.emptyLabel.hidden = self.bookmarks.count > 0;
    [self.view addSubview:self.emptyLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionsChanged) name:RDPSessionManagerDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)sessionsChanged {
    [self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.bookmarks = [NSMutableArray arrayWithArray:[Bookmark loadAll]];
    self.emptyLabel.hidden = self.bookmarks.count > 0;
    [self.tableView reloadData];
    // The session controller restores this on exit; keep enabled here.
    self.navigationController.interactivePopGestureRecognizer.enabled = YES;
}

- (void)editTapped {
    [self.tableView setEditing:!self.tableView.editing animated:YES];
    self.navigationItem.leftBarButtonItem.title = self.tableView.editing ? @"完成" : @"编辑";
}

- (void)addTapped {
    BookmarkEditorController *ed = [[BookmarkEditorController alloc] initWithBookmark:[[Bookmark alloc] init]];
    ed.onSave = ^(Bookmark *b) {
        NSMutableArray *all = [NSMutableArray arrayWithArray:[Bookmark loadAll]];
        [all addObject:b];
        [Bookmark saveAll:all];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ed];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)editBookmark:(Bookmark *)bookmark {
    BookmarkEditorController *ed = [[BookmarkEditorController alloc] initWithBookmark:bookmark];
    ed.onSave = ^(Bookmark *b) {
        NSMutableArray *all = [NSMutableArray arrayWithArray:[Bookmark loadAll]];
        NSUInteger idx = [self.bookmarks indexOfObject:bookmark];
        if (idx != NSNotFound && idx < all.count)
            [all replaceObjectAtIndex:idx withObject:b];
        else
            [all addObject:b];
        [Bookmark saveAll:all];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ed];
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.bookmarks.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *ident = @"bookmark";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ident];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:ident];
        cell.accessoryType = UITableViewCellAccessoryDetailDisclosureButton;
    }
    Bookmark *b = self.bookmarks[indexPath.row];
    if ([[RDPSessionManager shared] isBookmarkActive:b]) {
        // Blue dot = this computer has a live connection (connecting or connected).
        NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"\u25CF " attributes:@{NSForegroundColorAttributeName: [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0]}];
        [s appendAttributedString:[[NSAttributedString alloc] initWithString:[b displayName] attributes:@{NSForegroundColorAttributeName: [UIColor blackColor]}]];
        cell.textLabel.attributedText = s;
    } else {
        cell.textLabel.textColor = [UIColor blackColor];
        cell.textLabel.attributedText = nil;
        cell.textLabel.text = [b displayName];
    }
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@@%@:%ld", b.domain.length ? [b.domain stringByAppendingString:@"\\"] : @"",
                                                           b.username.length ? b.username : @"(无用户名)", b.host, (long)b.port];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (self.tableView.editing)
        return;
    Bookmark *b = self.bookmarks[indexPath.row];
    if (b.host.length == 0)
        return;
    RDPSessionEntry *entry = [[RDPSessionManager shared] entryForBookmark:b];
    if (!entry)
        return;
    RDPSessionViewController *vc = [[RDPSessionViewController alloc] initWithEntry:entry];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath {
    [self editBookmark:self.bookmarks[indexPath.row]];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        Bookmark *b = self.bookmarks[indexPath.row];
        NSMutableArray *all = [NSMutableArray arrayWithArray:[Bookmark loadAll]];
        [all removeObject:b];
        [Bookmark saveAll:all];
        [self.bookmarks removeObjectAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
        self.emptyLabel.hidden = self.bookmarks.count > 0;
    }
}

@end
