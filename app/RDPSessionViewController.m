#import "RDPSessionViewController.h"
#import "RDPSession.h"
#import <unistd.h>

#define PTR_FLAGS_MOVE 0x0800
#define PTR_FLAGS_DOWN 0x8000
#define PTR_FLAGS_BUTTON1 0x1000
#define PTR_FLAGS_BUTTON2 0x2000
#define PTR_FLAGS_WHEEL 0x0200
#define PTR_FLAGS_WHEEL_NEGATIVE 0x0100

// RDP pointer flags (buttons) as used by FreeRDP input events.
static const uint16_t kLeftDown = PTR_FLAGS_BUTTON1 | PTR_FLAGS_DOWN;
static const uint16_t kLeftUp = PTR_FLAGS_BUTTON1;
static const uint16_t kRightDown = PTR_FLAGS_BUTTON2 | PTR_FLAGS_DOWN;
static const uint16_t kRightUp = PTR_FLAGS_BUTTON2;
static const uint16_t kWheelUp = PTR_FLAGS_WHEEL | 0x0078;
static const uint16_t kWheelDown = PTR_FLAGS_WHEEL | PTR_FLAGS_WHEEL_NEGATIVE | 0x0088;

@interface RDPSessionViewController () <RDPSessionDelegate, UIGestureRecognizerDelegate, UITextFieldDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) Bookmark *bookmark;
@property (nonatomic, strong) RDPSessionEntry *entry;
@property (nonatomic, strong) RDPSession *session; // entry.session, weak-ish convenience
@property (nonatomic, strong) UIView *screenView;        // shows the remote framebuffer
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIScrollView *toolbar;
@property (nonatomic, strong) UITextField *keyField;     // hidden first responder for typing
@property (nonatomic, strong) UIButton *rightButton;
@property (nonatomic, strong) UIButton *ctrlButton;
@property (nonatomic, strong) UIButton *altButton;
@property (nonatomic, strong) UIButton *winButton;
@property (nonatomic, assign) int remoteW;
@property (nonatomic, assign) int remoteH;
@property (nonatomic, assign) CGFloat keyboardHeight;
@property (nonatomic, assign) BOOL rightClickMode;
@property (nonatomic, assign) BOOL modCtrl;
@property (nonatomic, assign) BOOL modAlt;
@property (nonatomic, assign) BOOL modWin;
@property (nonatomic, strong) dispatch_queue_t mouseQueue; // serializes click sequences
@property (nonatomic, copy) NSString *lastKeyText;
@property (nonatomic, assign) BOOL finished;             // alert already shown / leaving
@property (nonatomic, strong) UIPanGestureRecognizer *dragGesture;
@property (nonatomic, strong) UIPanGestureRecognizer *wheelGesture;
@property (nonatomic, strong) UILongPressGestureRecognizer *longPressGesture;
@property (nonatomic, assign) CGPoint longPressStart;
@property (nonatomic, assign) CGPoint wheelLast;
@property (nonatomic, assign) CGFloat wheelRemainder; // points not yet sent as a wheel notch
@property (nonatomic, strong) UIButton *toolsButton;     // landscape: show/hide the bottom toolbar
@property (nonatomic, assign) BOOL landscapeTools;       // toolbar shown in landscape
@property (nonatomic, assign) int requestedW;            // last desktop size requested from the server
@property (nonatomic, assign) int requestedH;
@property (nonatomic, strong) UIBarButtonItem *kbItem;
@property (nonatomic, strong) UIBarButtonItem *minItem;
@property (nonatomic, strong) UIBarButtonItem *closeItem;
@property (nonatomic, copy) NSArray *switchEntries;       // other live connections shown in the nav bar
@property (nonatomic, copy) NSArray *switchItems;
@end

@implementation RDPSessionViewController

- (instancetype)initWithBookmark:(Bookmark *)bookmark {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _bookmark = bookmark;
        _remoteW = 1024;
        _remoteH = 768;
        _requestedW = 1024;
        _requestedH = 768;
        _mouseQueue = dispatch_queue_create("com.samaidev.ipadrdp.mouse", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (instancetype)initWithEntry:(RDPSessionEntry *)entry {
    self = [self initWithBookmark:entry.bookmark];
    if (self) {
        _entry = entry;
    }
    return self;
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

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.hidesBottomBarWhenPushed = YES;
    self.title = [self.bookmark displayName];

    self.navigationItem.hidesBackButton = YES;
    // Right side, left to right: 键盘 | 最小化 | 关闭 | other live connections.
    self.kbItem =
        [[UIBarButtonItem alloc] initWithTitle:@"键盘" style:UIBarButtonItemStylePlain target:self action:@selector(toggleKeyboard)];
    self.minItem =
        [[UIBarButtonItem alloc] initWithTitle:@"最小化" style:UIBarButtonItemStylePlain target:self action:@selector(minimizeTapped)];
    self.closeItem =
        [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStylePlain target:self action:@selector(closeSessionTapped)];
    [self rebuildNavButtons];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sessionsChanged)
                                                 name:RDPSessionManagerDidChangeNotification
                                               object:nil];

    self.screenView = [[UIView alloc] initWithFrame:self.view.bounds];
    self.screenView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.screenView.backgroundColor = [UIColor blackColor];
    self.screenView.layer.contentsGravity = kCAGravityResizeAspect;
    self.screenView.layer.backgroundColor = [UIColor blackColor].CGColor;
    self.screenView.multipleTouchEnabled = YES;
    [self.view addSubview:self.screenView];

    self.statusLabel = [[UILabel alloc] initWithFrame:self.view.bounds];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.statusLabel.backgroundColor = [UIColor blackColor];
    self.statusLabel.textColor = [UIColor whiteColor];
    self.statusLabel.font = [UIFont systemFontOfSize:20];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @"正在连接...";
    [self.view addSubview:self.statusLabel];

    [self buildToolbar];
    [self buildGestures];

    // Landscape shows the remote desktop edge to edge (the iPad 4 screen is
    // 1024x768, the same 4:3 as the remote session). This small tab brings the
    // bottom toolbar back when it is hidden.
    self.toolsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.toolsButton setTitle:@"工具" forState:UIControlStateNormal];
    self.toolsButton.titleLabel.font = [UIFont systemFontOfSize:14];
    [self.toolsButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.toolsButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    self.toolsButton.layer.cornerRadius = 6;
    self.toolsButton.hidden = YES;
    [self.toolsButton addTarget:self action:@selector(toggleLandscapeTools) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.toolsButton];

    // Invisible text field: becomes first responder so the iPad keyboard shows up.
    self.keyField = [[UITextField alloc] initWithFrame:CGRectMake(self.view.bounds.size.width / 2, 80, 2, 2)];
    self.keyField.alpha = 0.02;
    self.keyField.enablesReturnKeyAutomatically = NO;
    self.keyField.delegate = self;
    self.keyField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.keyField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.keyField.spellCheckingType = UITextSpellCheckingTypeNo;
    self.keyField.returnKeyType = UIReturnKeyDefault;
    [self.keyField addTarget:self action:@selector(keyFieldChanged:) forControlEvents:UIControlEventEditingChanged];
    [self.view addSubview:self.keyField];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillChange:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillChange:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];

    [UIApplication sharedApplication].idleTimerDisabled = YES;

    self.session = self.entry.session;
    if (!self.session) {
        [self showFinishedAlertWithTitle:@"无法启动连接" message:@"连接参数无效，请检查地址和端口。"];
        return;
    }
    self.remoteW = self.entry.remoteW > 0 ? self.entry.remoteW : 1024;
    self.remoteH = self.entry.remoteH > 0 ? self.entry.remoteH : 768;
    if (self.entry.image) {
        self.screenView.layer.contents = (__bridge id)self.entry.image;
        self.statusLabel.hidden = YES;
    } else if (self.entry.ended && self.entry.errorMessage.length > 0) {
        self.statusLabel.text = self.entry.errorMessage;
    }
    self.entry.observer = self;
    self.finished = self.entry.ended;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pasteboardChanged:)
                                                 name:UIPasteboardChangedNotification
                                               object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuildNavButtons];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Avoid an accidental swipe-pop that would drop the session screen.
    self.navigationController.interactivePopGestureRecognizer.enabled = NO;
    [self syncClipboardToSession];
}

- (void)sessionsChanged {
    if ([NSThread isMainThread]) {
        [self rebuildNavButtons];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self rebuildNavButtons];
        });
    }
}

// Nav bar buttons: after 关闭, one button per other live connection. Tapping a
// button switches to that remote desktop.
- (void)rebuildNavButtons {
    NSMutableArray *others = [NSMutableArray array];
    for (RDPSessionEntry *e in [[RDPSessionManager shared] activeEntries]) {
        if (e == self.entry || e.ended)
            continue;
        [others addObject:e];
    }
    [others sortUsingComparator:^NSComparisonResult(RDPSessionEntry *a, RDPSessionEntry *b) {
        return [[a.bookmark displayName] localizedCompare:[b.bookmark displayName]];
    }];
    NSMutableArray *items = [NSMutableArray array];
    for (RDPSessionEntry *e in others) {
        UIBarButtonItem *it = [[UIBarButtonItem alloc] initWithTitle:[e.bookmark displayName]
                                                              style:UIBarButtonItemStylePlain
                                                             target:self
                                                             action:@selector(switchEntryTapped:)];
        [items addObject:it];
    }
    self.switchEntries = others;
    self.switchItems = items;
    // rightBarButtonItems is right to left, so reverse the other computers:
    // visually 键盘 | 最小化 | 关闭 | 电脑A | 电脑B ...
    NSMutableArray *right = [NSMutableArray array];
    for (NSUInteger i = items.count; i > 0; i--)
        [right addObject:items[i - 1]];
    [right addObject:self.closeItem];
    [right addObject:self.minItem];
    [right addObject:self.kbItem];
    self.navigationItem.rightBarButtonItems = right;
}

- (void)switchEntryTapped:(UIBarButtonItem *)sender {
    NSUInteger idx = [self.switchItems indexOfObjectIdenticalTo:sender];
    if (idx == NSNotFound || idx >= self.switchEntries.count)
        return;
    RDPSessionEntry *entry = self.switchEntries[idx];
    if (!entry || entry.ended) {
        [self rebuildNavButtons];
        return;
    }
    RDPSessionViewController *vc = [[RDPSessionViewController alloc] initWithEntry:entry];
    UINavigationController *nav = self.navigationController;
    if (!nav) {
        [self presentViewController:vc animated:YES completion:nil];
        return;
    }
    UIViewController *root = nav.viewControllers.firstObject;
    if (root && root != self)
        [nav setViewControllers:@[root, vc] animated:YES];
    else
        [nav setViewControllers:@[vc] animated:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.navigationController.navigationBarHidden)
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    [self.keyField resignFirstResponder];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    if (self.entry.observer == self)
        self.entry.observer = nil;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    // The connection stays alive (minimize); only closeSessionTapped or an
    // explicit disconnect ends it.
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutToolbar];
}

#pragma mark - Toolbar

- (void)layoutToolbar {
    CGRect b = self.view.bounds;
    BOOL landscape = b.size.width > b.size.height;
    if (!landscape)
        self.landscapeTools = NO;

    BOOL keyboardUp = self.keyboardHeight > 0;

    // Landscape: keep the navigation bar (键盘/最小化/关闭) and hide the bottom
    // toolbar by default so the remote desktop gets almost the whole screen.
    // The 工具 tab brings the bottom toolbar back. While the keyboard is up,
    // hide both bars so the remote desktop gets all the space above the
    // keyboard; the navigation bar returns when the keyboard hides.
    BOOL hideNav = landscape && keyboardUp;
    if (self.navigationController && self.navigationController.navigationBarHidden != hideNav)
        [self.navigationController setNavigationBarHidden:hideNav animated:NO];

    BOOL showToolbar = landscape ? (!keyboardUp && self.landscapeTools) : YES;
    CGFloat h = 44;
    CGFloat top = hideNav ? 0 : self.topLayoutGuide.length;
    CGFloat toolY = b.size.height - self.keyboardHeight - h;
    if (showToolbar) {
        self.toolbar.hidden = NO;
        self.toolbar.frame = CGRectMake(0, toolY, b.size.width, h);
    } else {
        self.toolbar.hidden = YES;
        toolY = b.size.height - (hideNav ? self.keyboardHeight : 0);
    }
    // Keep the remote desktop below the navigation bar (portrait) and above
    // the toolbar (and the keyboard), so bars never cover the remote window
    // title bar.
    self.screenView.frame = CGRectMake(0, top, b.size.width, MAX(0, toolY - top));
    self.statusLabel.frame = self.screenView.frame;

    self.toolsButton.hidden = !landscape || keyboardUp;
    self.toolsButton.frame = CGRectMake(4, top + (toolY - top - 36) / 2, 44, 36);
    self.toolsButton.alpha = self.landscapeTools ? 0.9 : 0.45;

    // Landscape + keyboard: resize the remote desktop to the visible area so
    // it fills it without empty bands. Restore the full size afterwards.
    CGSize screen = [UIScreen mainScreen].bounds.size;
    int wantW = (int)MAX(screen.width, screen.height);
    int wantH = (int)MIN(screen.width, screen.height);
    if (hideNav) {
        wantW = MAX(200, (int)b.size.width / 2 * 2);
        wantH = MAX(200, ((int)(b.size.height - self.keyboardHeight)) / 2 * 2);
    }
    if (wantW != self.requestedW || wantH != self.requestedH) {
        self.requestedW = wantW;
        self.requestedH = wantH;
        [self.session requestDesktopSizeWidth:(uint16_t)wantW height:(uint16_t)wantH];
    }
}

- (void)toggleLandscapeTools {
    self.landscapeTools = !self.landscapeTools;
    [self layoutToolbar];
}

- (UIButton *)addButtonTitle:(NSString *)title action:(SEL)action toX:(CGFloat)x {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    CGFloat w = MAX(46, title.length * 16 + 18);
    b.frame = CGRectMake(x, 4, w, 36);
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor colorWithRed:1 green:0.85 blue:0.2 alpha:1] forState:UIControlStateSelected];
    b.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1];
    b.layer.cornerRadius = 5;
    b.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.toolbar addSubview:b];
    return b;
}

- (void)addKeyTitle:(NSString *)title code:(uint16_t)code extended:(BOOL)extended atX:(CGFloat *)x {
    UIButton *b = [self addButtonTitle:title action:@selector(keyTapped:) toX:*x];
    b.tag = (NSInteger)(code | (extended ? 0x10000 : 0));
    *x = CGRectGetMaxX(b.frame) + 4;
}

- (void)buildToolbar {
    self.toolbar = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.toolbar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
    self.toolbar.showsHorizontalScrollIndicator = NO;
    self.toolbar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [self.view addSubview:self.toolbar];

    CGFloat x = 4;

    UIButton *kb = [self addButtonTitle:@"键盘" action:@selector(toggleKeyboard) toX:x];
    x = CGRectGetMaxX(kb.frame) + 4;

    UIButton *closeBtn = [self addButtonTitle:@"关闭" action:@selector(closeSessionTapped) toX:x];
    x = CGRectGetMaxX(closeBtn.frame) + 4;
    UIButton *minBtn = [self addButtonTitle:@"最小化" action:@selector(minimizeTapped) toX:x];
    x = CGRectGetMaxX(minBtn.frame) + 4;

    self.ctrlButton = [self addButtonTitle:@"Ctrl" action:@selector(toggleCtrl) toX:x];
    x = CGRectGetMaxX(self.ctrlButton.frame) + 4;
    self.altButton = [self addButtonTitle:@"Alt" action:@selector(toggleAlt) toX:x];
    x = CGRectGetMaxX(self.altButton.frame) + 4;
    self.winButton = [self addButtonTitle:@"Win" action:@selector(toggleWin) toX:x];
    x = CGRectGetMaxX(self.winButton.frame) + 4;

    [self addKeyTitle:@"Esc" code:0x01 extended:NO atX:&x];
    [self addKeyTitle:@"Tab" code:0x0F extended:NO atX:&x];
    [self addKeyTitle:@"Enter" code:0x1C extended:NO atX:&x];
    [self addKeyTitle:@"⌫" code:0x0E extended:NO atX:&x];
    [self addKeyTitle:@"Del" code:0x53 extended:YES atX:&x];
    [self addKeyTitle:@"←" code:0x4B extended:YES atX:&x];
    [self addKeyTitle:@"↑" code:0x48 extended:YES atX:&x];
    [self addKeyTitle:@"↓" code:0x50 extended:YES atX:&x];
    [self addKeyTitle:@"→" code:0x4D extended:YES atX:&x];
    [self addKeyTitle:@"F4" code:0x3E extended:NO atX:&x];
    [self addKeyTitle:@"F5" code:0x3F extended:NO atX:&x];

    self.rightButton = [self addButtonTitle:@"右键" action:@selector(toggleRightClick) toX:x];
    x = CGRectGetMaxX(self.rightButton.frame) + 4;

    UIButton *paste = [self addButtonTitle:@"发送剪贴板" action:@selector(sendClipboardTapped) toX:x];
    x = CGRectGetMaxX(paste.frame) + 4;

    self.toolbar.contentSize = CGSizeMake(x, 44);
    [self layoutToolbar];
}

- (void)keyboardWillChange:(NSNotification *)note {
    CGFloat kbHeight = 0;
    if ([note.name isEqualToString:UIKeyboardWillHideNotification]) {
        kbHeight = 0;
    } else {
        CGRect kb = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        CGRect kbInView = [self.view convertRect:kb fromView:nil];
        kbHeight = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(kbInView));
    }
    self.keyboardHeight = kbHeight;
    NSTimeInterval dur = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    if (dur <= 0)
        dur = 0.25;
    [UIView animateWithDuration:dur animations:^{
        [self layoutToolbar];
    }];
}

- (void)toggleKeyboard {
    if (self.keyField.isFirstResponder)
        [self.keyField resignFirstResponder];
    else
        [self.keyField becomeFirstResponder];
}

- (void)closeSessionTapped {
    [self closeSession];
}

- (void)minimizeTapped {
    // Keep the connection, go back to the computer list.
    if (self.entry.observer == self)
        self.entry.observer = nil;
    [self.navigationController popToRootViewControllerAnimated:YES];
}

- (void)closeSession {
    RDPSessionEntry *entry = self.entry;
    if (self.entry.observer == self)
        self.entry.observer = nil;
    self.session = nil;
    [[RDPSessionManager shared] closeEntry:entry];
    if (self.navigationController) {
        if (self.navigationController.topViewController == self)
            [self.navigationController popViewControllerAnimated:YES];
        else
            [self.navigationController popToRootViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - Clipboard sync

- (void)syncClipboardToSession {
    if (!self.bookmark.clipboardEnabled || !self.session)
        return;
    NSString *text = [UIPasteboard generalPasteboard].string;
    IPadRDPDebugLog([NSString stringWithFormat:@"clip: sync iPad pasteboard to session len=%lu visible=%d",
                                               (unsigned long)text.length, self.view.window != nil]);
    if (text.length > 0)
        [self.session sendClipboardText:text];
}

- (void)pasteboardChanged:(NSNotification *)note {
    if (self.view.window == nil)
        return;
    [self syncClipboardToSession];
}

#pragma mark - Modifier buttons

- (void)toggleCtrl {
    self.modCtrl = !self.modCtrl;
    self.ctrlButton.selected = self.modCtrl;
}
- (void)toggleAlt {
    self.modAlt = !self.modAlt;
    self.altButton.selected = self.modAlt;
}
- (void)toggleWin {
    self.modWin = !self.modWin;
    self.winButton.selected = self.modWin;
}
- (void)toggleRightClick {
    self.rightClickMode = !self.rightClickMode;
    self.rightButton.selected = self.rightClickMode;
}

- (void)clearModifiers {
    self.modCtrl = NO;
    self.modAlt = NO;
    self.modWin = NO;
    self.ctrlButton.selected = NO;
    self.altButton.selected = NO;
    self.winButton.selected = NO;
}

#pragma mark - Keyboard

// US layout scancodes for ASCII letters and digits.
static uint16_t scancodeForChar(unichar ch) {
    if (ch >= 'a' && ch <= 'z') {
        static const uint8_t map[26] = {0x1E, 0x30, 0x2E, 0x20, 0x12, 0x21, 0x22, 0x23, 0x17, 0x24, 0x25, 0x26, 0x32,
                                        0x31, 0x18, 0x19, 0x10, 0x13, 0x1F, 0x14, 0x16, 0x2F, 0x11, 0x2D, 0x15, 0x2C};
        return map[ch - 'a'];
    }
    if (ch >= 'A' && ch <= 'Z')
        return scancodeForChar(ch - 'A' + 'a');
    if (ch >= '1' && ch <= '9')
        return 0x02 + (uint16_t)(ch - '1');
    if (ch == '0')
        return 0x0B;
    return 0;
}

- (void)tapKey:(uint16_t)code extended:(BOOL)extended {
    [self.session sendScancode:code extended:extended down:YES];
    [self.session sendScancode:code extended:extended down:NO];
}

- (void)sendKeyCode:(uint16_t)code extended:(BOOL)extended {
    BOOL hadMods = self.modCtrl || self.modAlt || self.modWin;
    if (self.modCtrl)
        [self.session sendScancode:0x1D extended:NO down:YES];
    if (self.modAlt)
        [self.session sendScancode:0x38 extended:NO down:YES];
    if (self.modWin)
        [self.session sendScancode:0x5B extended:YES down:YES];

    [self tapKey:code extended:extended];

    if (self.modWin)
        [self.session sendScancode:0x5B extended:YES down:NO];
    if (self.modAlt)
        [self.session sendScancode:0x38 extended:NO down:NO];
    if (self.modCtrl)
        [self.session sendScancode:0x1D extended:NO down:NO];
    if (hadMods)
        [self clearModifiers];
}

- (void)keyTapped:(UIButton *)sender {
    NSInteger tag = sender.tag;
    uint16_t code = (uint16_t)(tag & 0xFFFF);
    BOOL extended = (tag & 0x10000) != 0;
    [self sendKeyCode:code extended:extended];
}

- (BOOL)textField:(UITextField *)tf shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    if (tf.markedTextRange != nil)
        return YES; // IME composition: let UIKit commit first
    // Backspace / delete. Send one Backspace scancode per removed character,
    // and still send one when the hidden field is already empty so the user
    // can delete text that exists only on the remote side.
    if (string.length == 0 && tf.text.length >= range.length) {
        NSUInteger n = range.length > 0 ? range.length : 1;
        for (NSUInteger i = 0; i < n; i++)
            [self tapKey:0x0E extended:NO];
        if (range.length > 0)
            self.lastKeyText = [tf.text stringByReplacingCharactersInRange:range withString:@""];
    }
    return YES;
}

- (void)keyFieldChanged:(UITextField *)tf {
    if (tf.markedTextRange != nil)
        return; // wait for IME commit
    NSString *text = tf.text ?: @"";
    NSString *prev = self.lastKeyText ?: @"";

    if (text.length > prev.length) {
        NSString *added = [text substringFromIndex:prev.length];
        for (NSUInteger i = 0; i < added.length; i++) {
            unichar ch = [added characterAtIndex:i];
            if ((self.modCtrl || self.modAlt || self.modWin) && ch < 128) {
                uint16_t sc = scancodeForChar(ch);
                if (sc != 0) {
                    [self sendKeyCode:sc extended:NO];
                    continue;
                }
            }
            [self.session sendUnicode:ch down:YES];
            [self.session sendUnicode:ch down:NO];
        }
    } else if (text.length < prev.length) {
        NSUInteger n = prev.length - text.length;
        for (NSUInteger i = 0; i < n; i++)
            [self tapKey:0x0E extended:NO];
    }
    self.lastKeyText = text;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self tapKey:0x1C extended:NO];
    textField.text = @"";
    self.lastKeyText = @"";
    return NO;
}

#pragma mark - Clipboard send

- (void)sendClipboardTapped {
    if (!self.bookmark.clipboardEnabled) {
        [self alertWithTitle:@"剪贴板同步已关闭" message:@"这个电脑的“剪贴板同步”选项是关闭的。请回到列表点 (i) 打开该选项后再连接。"];
        return;
    }
    NSString *text = [UIPasteboard generalPasteboard].string;
    if (text.length == 0) {
        [self alertWithTitle:@"本机剪贴板为空" message:@"先在 iPad 上复制一段文字，再点“发送剪贴板”。"];
        return;
    }
    [self.session sendClipboardText:text];
}

#pragma mark - Gestures / mouse

- (void)buildGestures {
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    [self.screenView addGestureRecognizer:doubleTap];

    UITapGestureRecognizer *single = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSingleTap:)];
    single.numberOfTapsRequired = 1;
    [single requireGestureRecognizerToFail:doubleTap];
    [self.screenView addGestureRecognizer:single];

    // Press and hold: right click (context menu) at that point.
    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.45;
    longPress.allowableMovement = 12;
    longPress.numberOfTouchesRequired = 1;
    longPress.delegate = self;
    [self.screenView addGestureRecognizer:longPress];
    self.longPressGesture = longPress;

    // Two-finger drag: mouse wheel scroll.
    UIPanGestureRecognizer *wheel = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleWheelPan:)];
    wheel.minimumNumberOfTouches = 2;
    wheel.maximumNumberOfTouches = 2;
    wheel.delegate = self;
    [self.screenView addGestureRecognizer:wheel];
    self.wheelGesture = wheel;

    // A hold without much movement is a right click, not a left-button drag.
    // Make tap and one-finger drag wait until the long press fails (finger
    // moves more than allowableMovement) so the two never mix.
    [single requireGestureRecognizerToFail:longPress];

    // One-finger drag: left-button drag (select text, move windows).
    // Do NOT make this wait for the two-finger wheel to fail: while one finger
    // is down the wheel recognizer stays possible (it is waiting for a second
    // finger) and never fails, which blocked the drag completely.
    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDragPan:)];
    drag.minimumNumberOfTouches = 1;
    drag.maximumNumberOfTouches = 1;
    drag.delegate = self;
    [drag requireGestureRecognizerToFail:longPress];
    [self.screenView addGestureRecognizer:drag];
    self.dragGesture = drag;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g1 shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)g2 {
    return NO;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    // Two fingers on the screen: scroll, never drag.
    if (g == self.dragGesture)
        return self.wheelGesture.numberOfTouches < 2;
    return YES;
}

- (void)handleDragPan:(UIPanGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.screenView];
    if (g.state == UIGestureRecognizerStateBegan) {
        // The pan only starts after the finger moved past the long-press
        // allowance. Start the left-button press where the finger touched.
        CGPoint t = [g translationInView:self.screenView];
        CGPoint start = CGPointMake(p.x - t.x, p.y - t.y);
        [self sendMouseFlags:PTR_FLAGS_MOVE atPoint:start];
        [self sendMouseFlags:kLeftDown atPoint:start];
        [self sendMouseFlags:PTR_FLAGS_MOVE atPoint:p];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [self sendMouseFlags:PTR_FLAGS_MOVE atPoint:p];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        [self sendMouseFlags:PTR_FLAGS_MOVE atPoint:p];
        [self sendMouseFlags:kLeftUp atPoint:p];
    }
}

- (void)handleSingleTap:(UITapGestureRecognizer *)g {
    [self sendMouseClickAtPoint:[g locationInView:self.screenView] right:self.rightClickMode];
    if (self.rightClickMode) {
        self.rightClickMode = NO;
        self.rightButton.selected = NO;
    }
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.screenView];
    [self sendMouseClickAtPoint:p right:NO];
    [self sendMouseClickAtPoint:p right:NO];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)g {
    // Long press = right click at the finger position. Fire on release, and
    // only if the finger stayed still; a hold-and-drag sends no right click.
    if (g.state == UIGestureRecognizerStateBegan) {
        self.longPressStart = [g locationInView:self.screenView];
    } else if (g.state == UIGestureRecognizerStateEnded) {
        CGPoint p = [g locationInView:self.screenView];
        CGFloat dx = p.x - self.longPressStart.x;
        CGFloat dy = p.y - self.longPressStart.y;
        if (dx * dx + dy * dy <= 12.0 * 12.0)
            [self sendMouseClickAtPoint:self.longPressStart right:YES];
    }
}

- (void)handleWheelPan:(UIPanGestureRecognizer *)g {
    // One wheel notch per kScrollStep points of finger travel. A larger step
    // makes slower scrolling; the remainder carries over so slow moves count.
    static const CGFloat kScrollStep = 36.0;
    CGPoint p = [g locationInView:self.screenView];
    if (g.state == UIGestureRecognizerStateBegan) {
        self.wheelLast = p;
        self.wheelRemainder = 0;
        // Click where the fingers land first, so the pane or window under
        // them gets focus and accepts the wheel right away.
        [self sendMouseClickAtPoint:p right:NO];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        CGFloat dy = p.y - self.wheelLast.y; // fingers moving down => dy > 0
        self.wheelLast = p;
        if (dy == 0)
            return;
        self.wheelRemainder += dy;
        while (self.wheelRemainder >= kScrollStep) {
            [self sendWheelFlags:kWheelUp atPoint:p];
            self.wheelRemainder -= kScrollStep;
        }
        while (self.wheelRemainder <= -kScrollStep) {
            [self sendWheelFlags:kWheelDown atPoint:p];
            self.wheelRemainder += kScrollStep;
        }
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        self.wheelRemainder = 0;
    }
}

- (void)sendMouseClickAtPoint:(CGPoint)p right:(BOOL)right {
    // Button events must NOT carry PTR_FLAGS_MOVE. Windows handles the
    // title bar min/max/close buttons in the non-client area and treats a
    // button event with the MOVE bit as a hover move only. Send a separate
    // MOVE first, then DOWN and UP with a small gap so Windows can hit-test.
    uint16_t rx = 0, ry = 0;
    if (![self remoteX:&rx y:&ry forPoint:p])
        return;
    RDPSession *session = self.session;
    dispatch_async(self.mouseQueue, ^{
        [session sendMouseFlags:PTR_FLAGS_MOVE x:rx y:ry];
        usleep(20000);
        [session sendMouseFlags:(right ? kRightDown : kLeftDown) x:rx y:ry];
        usleep(30000);
        [session sendMouseFlags:(right ? kRightUp : kLeftUp) x:rx y:ry];
    });
}

// Convert a point in screenView coordinates to remote desktop coordinates
// (the image is aspect-fit into screenView, matching kCAGravityResizeAspect).
- (BOOL)remoteX:(uint16_t *)outX y:(uint16_t *)outY forPoint:(CGPoint)point {
    CGRect b = self.screenView.bounds;
    int rw = self.remoteW > 0 ? self.remoteW : 1024;
    int rh = self.remoteH > 0 ? self.remoteH : 768;
    CGFloat scale = MIN(b.size.width / rw, b.size.height / rh);
    if (scale <= 0)
        return NO;
    CGFloat dw = rw * scale;
    CGFloat dh = rh * scale;
    CGFloat ox = (b.size.width - dw) / 2.0;
    CGFloat oy = (b.size.height - dh) / 2.0;
    CGFloat x = (point.x - ox) / scale;
    CGFloat y = (point.y - oy) / scale;
    x = MAX(0, MIN(rw - 1, x));
    y = MAX(0, MIN(rh - 1, y));
    *outX = (uint16_t)lrintf((float)x);
    *outY = (uint16_t)lrintf((float)y);
    return YES;
}

- (void)sendMouseFlags:(uint16_t)flags atPoint:(CGPoint)point {
    uint16_t x = 0, y = 0;
    if (![self remoteX:&x y:&y forPoint:point])
        return;
    [self.session sendMouseFlags:flags x:x y:y];
}

// Wheel events go through the mouse queue so they arrive after the focus
// click that starts a two-finger scroll.
- (void)sendWheelFlags:(uint16_t)flags atPoint:(CGPoint)point {
    uint16_t x = 0, y = 0;
    if (![self remoteX:&x y:&y forPoint:point])
        return;
    RDPSession *session = self.session;
    dispatch_async(self.mouseQueue, ^{
        [session sendMouseFlags:flags x:x y:y];
    });
}

#pragma mark - Alerts

- (void)alertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title message:message delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [av show];
}

- (void)showFinishedAlertWithTitle:(NSString *)title message:(NSString *)message {
    if (self.finished)
        return;
    self.finished = YES;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = message;
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title
                                                 message:message
                                                delegate:self
                                       cancelButtonTitle:@"返回"
                                       otherButtonTitles:nil];
    av.tag = 1;
    [av show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (alertView.tag == 1)
        [self leave];
}

- (void)leave {
    if (self.entry.observer == self)
        self.entry.observer = nil;
    RDPSessionEntry *entry = self.entry;
    if (entry.ended)
        [[RDPSessionManager shared] closeEntry:entry];
    if (self.navigationController) {
        if (self.navigationController.topViewController == self)
            [self.navigationController popViewControllerAnimated:YES];
        else
            [self.navigationController popToRootViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - RDPSessionDelegate

- (void)sessionDidConnect:(RDPSession *)session {
    self.statusLabel.hidden = YES;
    [self syncClipboardToSession];
}

- (void)session:(RDPSession *)session didFailWithMessage:(NSString *)message {
    [self showFinishedAlertWithTitle:@"连接失败" message:message];
}

- (void)sessionDidDisconnect:(RDPSession *)session message:(NSString *)message {
    if (self.finished)
        return;
    [self showFinishedAlertWithTitle:@"连接已断开" message:message];
}

- (void)session:(RDPSession *)session didResizeToWidth:(int)width height:(int)height image:(CGImageRef)image {
    self.remoteW = width;
    self.remoteH = height;
    self.screenView.layer.contents = (__bridge id)image;
    self.statusLabel.hidden = YES;
    self.finished = NO;
}

- (void)session:(RDPSession *)session didRenderImage:(CGImageRef)image {
    self.screenView.layer.contents = (__bridge id)image;
    if (!self.statusLabel.hidden)
        self.statusLabel.hidden = YES;
}

- (void)session:(RDPSession *)session didReceiveClipboardText:(NSString *)text {
    // Handled by RDPSessionManager (writes the shared iPad pasteboard).
}

@end
