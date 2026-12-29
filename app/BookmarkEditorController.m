#import "BookmarkEditorController.h"

@interface BookmarkEditorController () <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *hostField;
@property (nonatomic, strong) UITextField *portField;
@property (nonatomic, strong) UITextField *userField;
@property (nonatomic, strong) UITextField *passField;
@property (nonatomic, strong) UITextField *domainField;
@property (nonatomic, strong) UISwitch *clipSwitch;
@property (nonatomic, strong) UISwitch *certSwitch;
@end

@implementation BookmarkEditorController

- (instancetype)initWithBookmark:(Bookmark *)bookmark {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _bookmark = bookmark;
    }
    return self;
}

- (UITextField *)makeFieldWithText:(NSString *)text placeholder:(NSString *)placeholder {
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(110, 7, self.view.bounds.size.width - 130, 30)];
    tf.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    tf.text = text;
    tf.placeholder = placeholder;
    tf.font = [UIFont systemFontOfSize:16];
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.returnKeyType = UIReturnKeyDone;
    tf.delegate = self;
    return tf;
}

- (UILabel *)makeLabelWithText:(NSString *)text {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(15, 7, 90, 30)];
    l.text = text;
    l.font = [UIFont systemFontOfSize:16];
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"电脑";
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                      target:self
                                                      action:@selector(cancelTapped)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave
                                                      target:self
                                                      action:@selector(saveTapped)];

    Bookmark *b = self.bookmark;
    self.nameField = [self makeFieldWithText:b.name placeholder:@"例如 办公室电脑"];
    self.hostField = [self makeFieldWithText:b.host placeholder:@"IP 地址或主机名，例如 192.168.3.20"];
    self.hostField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    self.portField = [self makeFieldWithText:[NSString stringWithFormat:@"%ld", (long)(b.port > 0 ? b.port : 3389)] placeholder:@"3389"];
    self.portField.keyboardType = UIKeyboardTypeNumberPad;
    self.userField = [self makeFieldWithText:b.username placeholder:@"用户名"];
    self.passField = [self makeFieldWithText:b.password placeholder:@"密码"];
    self.passField.secureTextEntry = YES;
    self.domainField = [self makeFieldWithText:b.domain placeholder:@"域（可留空）"];

    self.clipSwitch = [[UISwitch alloc] init];
    self.clipSwitch.on = b.clipboardEnabled;
    self.certSwitch = [[UISwitch alloc] init];
    self.certSwitch.on = b.acceptCertificate;
}

- (void)cancelTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)saveTapped {
    [self.view endEditing:YES];

    NSString *host = [self.hostField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (host.length == 0) {
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"缺少地址"
                                                     message:@"请输入电脑的 IP 地址或主机名。"
                                                    delegate:nil
                                           cancelButtonTitle:@"好"
                                           otherButtonTitles:nil];
        [av show];
        return;
    }

    // Allow "host:port" typed in the host field.
    NSInteger port = 3389;
    NSRange colon = [host rangeOfString:@":"];
    if (colon.location != NSNotFound) {
        NSString *p = [host substringFromIndex:colon.location + 1];
        NSInteger parsed = p.integerValue;
        if (parsed > 0 && parsed <= 65535) {
            port = parsed;
            host = [host substringToIndex:colon.location];
        }
    }
    NSString *portText = [self.portField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (portText.length > 0) {
        NSInteger parsed = portText.integerValue;
        if (parsed < 1 || parsed > 65535) {
            UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"端口无效"
                                                         message:@"端口必须在 1 到 65535 之间，RDP 默认是 3389。"
                                                        delegate:nil
                                               cancelButtonTitle:@"好"
                                               otherButtonTitles:nil];
            [av show];
            return;
        }
        port = parsed;
    }

    Bookmark *b = self.bookmark ?: [[Bookmark alloc] init];
    b.host = host;
    b.port = port;
    b.name = [self.nameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    b.username = self.userField.text ?: @"";
    b.password = self.passField.text ?: @"";
    b.domain = self.domainField.text ?: @"";
    b.clipboardEnabled = self.clipSwitch.on;
    b.acceptCertificate = self.certSwitch.on;

    if (self.onSave)
        self.onSave(b);
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 2; // name, host
        case 1: return 4; // port, user, password, domain
        default: return 2; // clipboard, certificate
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"电脑";
        case 1: return @"登录与端口";
        default: return @"选项";
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2)
        return @"剪贴板同步：允许远程复制文本与 iPad 互相粘贴（仅文本）。接受自签名证书：允许连接使用自签名证书的 Windows。";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *ident = @"cell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ident];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:ident];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            [cell.contentView addSubview:[self makeLabelWithText:@"名称"]];
            [cell.contentView addSubview:self.nameField];
        } else {
            [cell.contentView addSubview:[self makeLabelWithText:@"主机"]];
            [cell.contentView addSubview:self.hostField];
        }
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            [cell.contentView addSubview:[self makeLabelWithText:@"端口"]];
            [cell.contentView addSubview:self.portField];
        } else if (indexPath.row == 1) {
            [cell.contentView addSubview:[self makeLabelWithText:@"用户名"]];
            [cell.contentView addSubview:self.userField];
        } else if (indexPath.row == 2) {
            [cell.contentView addSubview:[self makeLabelWithText:@"密码"]];
            [cell.contentView addSubview:self.passField];
        } else {
            [cell.contentView addSubview:[self makeLabelWithText:@"域"]];
            [cell.contentView addSubview:self.domainField];
        }
    } else {
        UILabel *l = [self makeLabelWithText:(indexPath.row == 0 ? @"剪贴板同步" : @"忽略证书检查")];
        l.frame = CGRectMake(15, 7, 190, 30);
        [cell.contentView addSubview:l];
        UISwitch *sw = (indexPath.row == 0) ? self.clipSwitch : self.certSwitch;
        CGSize size = cell.contentView.bounds.size;
        sw.center = CGPointMake(size.width - sw.bounds.size.width / 2 - 10, cell.contentView.bounds.size.height / 2);
        sw.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [cell.contentView addSubview:sw];
    }
    return cell;
}

@end
